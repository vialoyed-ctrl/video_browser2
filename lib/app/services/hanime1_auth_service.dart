/// Hanime1 登录与用户会话服务。
///
/// 极简纯 Dart 原生实现（使用已有 Dio + SharedPreferences，零冗余组件）：
/// 1. 自动提取 CSRF Token；
/// 2. 模拟 POST 登录，持久化已鉴权 Session Cookies；
/// 3. 管理登录态 (isLoggedIn)、用户名 (username)、用户 UID (userId)；
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_logger.dart';
import 'hanime1_web_session.dart';
import 'smart_preload_service.dart';

class Hanime1AuthService extends GetxService {
  Hanime1AuthService({Dio? dio}) : _dioInstance = dio;

  static Hanime1AuthService get to => Get.find<Hanime1AuthService>();
  static Hanime1AuthService? get maybeTo =>
      Get.isRegistered<Hanime1AuthService>()
      ? Get.find<Hanime1AuthService>()
      : null;

  static const String _prefCookieKey = 'hanime1_cookies';
  static const String _prefUsernameKey = 'hanime1_username';
  static const String _prefUserIdKey = 'hanime1_user_id';
  static const String _prefEmailKey = 'hanime1_email';
  static const String _prefLoggedInKey = 'hanime1_logged_in';
  static const String _prefBrowserSessionKey = 'hanime1_browser_session';

  static const String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  final RxBool isLoggedIn = false.obs;
  final RxString username = ''.obs;
  final RxString userId = ''.obs;
  final RxString userEmail = ''.obs;
  final RxBool isLoggingIn = false.obs;

  final Map<String, String> _cookies = <String, String>{};
  Future<String>? _uidRecoveryFuture;
  int _sessionVersion = 0;
  Hanime1WebSession? _browserSession;
  bool get usesBrowserSession => _browserSession != null;

  String get cookieHeader => _encodeCookies(_cookies);

  static String _encodeCookies(Map<String, String> cookies) =>
      cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  Dio? _dioInstance;
  Dio get _dio => _dioInstance ??= Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': _mobileUserAgent,
        'Referer': 'https://hanime1.me/',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
      validateStatus: (status) => status != null && status < 500,
    ),
  );

  Future<Hanime1AuthService> init() async {
    _dio;
    await _restoreSession();
    return this;
  }

  static void _readCookies(
    Map<String, String> cookies,
    Iterable<String> pairs,
  ) {
    for (final pair in pairs) {
      final separator = pair.indexOf('=');
      if (separator <= 0) continue;
      final name = pair.substring(0, separator).trim();
      final value = pair.substring(separator + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty) {
        cookies.remove(name);
      } else {
        cookies[name] = value;
      }
    }
  }

  static Map<String, String> _parseCookieHeader(String header) {
    final cookies = <String, String>{};
    final raw = header.trim().replaceFirst(
      RegExp(r'^cookie:\s*', caseSensitive: false),
      '',
    );
    _readCookies(cookies, raw.split(';'));
    return cookies;
  }

  static void _mergeSetCookies(
    Map<String, String> cookies,
    List<String>? values,
  ) {
    _readCookies(
      cookies,
      (values ?? const <String>[]).map((value) => value.split(';').first),
    );
  }

  static bool _hasSessionCookie(Map<String, String> cookies) =>
      cookies.containsKey('hanime1_session') || _hasRememberCookie(cookies);

  static bool _hasRememberCookie(Map<String, String> cookies) => cookies.keys
      .any((key) => key == 'remember_web' || key.startsWith('remember_web_'));

  /// Keep the persisted login session in sync with cookies refreshed by the site.
  void updateSessionCookies(List<String>? setCookies, {String? requestCookie}) {
    if (!isLoggedIn.value || setCookies == null || setCookies.isEmpty) return;
    final previous = cookieHeader;
    if (requestCookie != null && requestCookie != previous) return;
    _mergeSetCookies(_cookies, setCookies);
    if (previous != cookieHeader) unawaited(_saveSession());
  }

  /// Avoid silently wiping saved credentials on transient Cloudflare/302 redirects.
  /// Users only lose credentials when explicitly tapping logout.
  Future<void> rejectSession(String requestCookie) async {
    if (isLoggedIn.value &&
        requestCookie.isNotEmpty &&
        requestCookie == cookieHeader) {
      AppLogger.w('Hanime1Auth', '检测到会话校验重定向，保留本地凭据不自动登出');
    }
  }

  /// Extract the logged-in user's numeric UID from any Hanime1 HTML page.
  static String extractUidFromHtml(String html) {
    if (html.isEmpty) return '';
    final doc = html_parser.parse(html);

    // 1. Prioritize own-account menu links (/user/{uid}/histories|saves|likes|playlists|edit)
    final ownLinkRe = RegExp(
      r'/user/(\d+)/(?:histories|saves|likes|playlists|uploaded|uploading|edit)\b',
    );
    for (final a in doc.querySelectorAll('a[href*="/user/"]')) {
      final href = a.attributes['href'] ?? '';
      final m = ownLinkRe.firstMatch(href);
      if (m != null) return m.group(1)!;
    }

    // 2. Hidden input / meta tag
    final userIdInput = doc
        .querySelector('input[name="user_id"]')
        ?.attributes['value']
        ?.trim();
    if (userIdInput != null && RegExp(r'^\d+$').hasMatch(userIdInput)) {
      return userIdInput;
    }

    // 3. Profile page explicit UID label
    final statsId =
        doc.querySelector('.profile-sub-stats-id')?.text.trim() ?? '';
    final statsMatch = RegExp(r'(\d+)').firstMatch(statsId);
    if (statsMatch != null) return statsMatch.group(1)!;

    // 4. Fallback: nav/header or first /user/{digits} link
    final genericRe = RegExp(r'/user/(\d+)(?:[/?#]|$)');
    for (final selector in const [
      'nav a[href*="/user/"]',
      'header a[href*="/user/"]',
      '.dropdown-menu a[href*="/user/"]',
      'a[href*="/user/"]',
    ]) {
      for (final a in doc.querySelectorAll(selector)) {
        final href = a.attributes['href'] ?? '';
        final m = genericRe.firstMatch(href);
        if (m != null) return m.group(1)!;
      }
    }
    return '';
  }

  static final RegExp _logoutMarkerRe = RegExp(
    r'''(?:action|href)\s*=\s*["'](?:https?://hanime1\.me)?/logout/?["']''',
    caseSensitive: false,
  );
  static final RegExp _privateUidRe = RegExp(
    r'''href\s*=\s*["'](?:https?://hanime1\.me)?/user/(\d+)/(?:histories|saves|edit|uploading)/?["']''',
    caseSensitive: false,
  );
  static final RegExp _accountUidRe = RegExp(
    r'''href\s*=\s*["'](?:https?://hanime1\.me)?/user/(\d+)(?:/(?:likes|playlists|uploaded))?/?["']''',
    caseSensitive: false,
  );
  static final RegExp _profileNameRe = RegExp(
    r'''class\s*=\s*["'][^"']*\bprofile-display-name\b[^"']*["'][^>]*>(.*?)</''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _h1NameRe = RegExp(
    r'<h1\b[^>]*>(.*?)</h1>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _htmlTagRe = RegExp(r'<[^>]*>');

  static bool hasAuthenticatedMarkers(String html) {
    return _logoutMarkerRe.hasMatch(html);
  }

  static String? _sitePath(String? target) {
    final uri = Uri.tryParse(target ?? '');
    if (uri == null || (uri.hasAuthority && uri.host != 'hanime1.me')) {
      return null;
    }
    return uri.path;
  }

  static String _extractAccountUid(String html) {
    if (!hasAuthenticatedMarkers(html)) return '';
    final privateUids = <String>{};
    for (final m in _privateUidRe.allMatches(html)) {
      final uid = m.group(1);
      if (uid != null && uid.isNotEmpty) privateUids.add(uid);
    }
    if (privateUids.length == 1) return privateUids.single;
    if (!_accountUidRe.hasMatch(html)) return '';
    final doc = html_parser.parse(html);
    final accountPath = RegExp(
      r'^/user/(\d+)(?:/(?:likes|playlists|uploaded))?/?$',
    );
    final menuUids = doc
        .querySelectorAll('nav a[href], header a[href], .dropdown-menu a[href]')
        .map((link) {
          return accountPath
              .firstMatch(_sitePath(link.attributes['href']) ?? '')
              ?.group(1);
        })
        .whereType<String>()
        .toSet();
    return menuUids.length == 1 ? menuUids.single : '';
  }

  /// The browser has already received this authenticated first-party page.
  Future<bool> loginFromBrowser(String html, {String email = ''}) async {
    final uid = _extractAccountUid(html);
    if (uid.isEmpty) return false;
    _acceptSession({}, uid: uid, email: email.trim(), browser: true);
    await _saveSession();
    AppLogger.i('Hanime1Auth', '已從官網 WebView 確認帳戶');
    return true;
  }

  Future<Hanime1AccountPage> fetchBrowserAccountPage(Uri uri) async {
    final browser = _browserSession;
    final version = _sessionVersion;
    final uid = userId.value;
    if (browser == null ||
        !isLoggedIn.value ||
        uid.isEmpty ||
        !(uri.path == '/subscriptions' ||
            uri.path == '/playlist' ||
            uri.path == '/user/$uid' ||
            uri.path.startsWith('/user/$uid/'))) {
      throw StateError('No matching browser account');
    }
    final page = await browser.get(uri);
    if (version != _sessionVersion) return (status: null, path: '', html: '');
    if (page.path == '/login' || page.path == '/login/') {
      await logout();
    } else if (_extractAccountUid(page.html) != uid) {
      return (status: page.status, path: page.path, html: '');
    } else if (page.status == null || page.status == 0) {
      return (status: 200, path: page.path, html: page.html);
    }
    return page;
  }

  Future<Hanime1AccountPage> fetchBrowserWatchPage(Uri uri) async {
    final browser = _browserSession;
    final uid = userId.value;
    final version = _sessionVersion;
    if (browser == null || !isLoggedIn.value || uid.isEmpty ||
        !Hanime1WebSession.isSite(uri) || uri.path != '/watch') {
      throw StateError('No matching browser account');
    }
    final page = await browser.getWatch(uri,
        accountPage: Uri.parse('https://hanime1.me/user/${Uri.encodeComponent(uid)}'));
    if (version != _sessionVersion) throw StateError('Account changed');
    if (page.path != '/watch' || (page.status != null && page.status != 200)) {
      throw StateError('Watch request rejected');
    }
    return page;
  }

  static String extractDisplayNameFromHtml(String html) {
    if (html.isEmpty) return '';
    final profileMatch = _profileNameRe.firstMatch(html);
    if (profileMatch != null) {
      final text = profileMatch.group(1)!.replaceAll(_htmlTagRe, '').trim();
      if (text.isNotEmpty) return text;
    }
    final h1Match = _h1NameRe.firstMatch(html);
    return h1Match == null
        ? ''
        : h1Match.group(1)!.replaceAll(_htmlTagRe, '').trim();
  }

  /// Passively backfill missing UID from any authenticated HTML already fetched by Hanime1Source.
  bool tryBackfillUidFromHtml(String html) {
    if (!isLoggedIn.value || html.isEmpty) return false;
    if (userId.value.isNotEmpty) return true;
    final uid = _extractAccountUid(html);
    if (uid.isEmpty) return false;
    userId.value = uid;
    final name = extractDisplayNameFromHtml(html);
    if (name.isNotEmpty &&
        (username.value.isEmpty || username.value == 'Hanime1 用户')) {
      username.value = name;
    }
    unawaited(_saveSession());
    AppLogger.i('Hanime1Auth', '已自动补全 Hanime1 UID: $uid');
    return true;
  }

  /// Sync profile metadata (UID / displayName) discovered from `/user/{uid}`.
  void syncProfileIdentity({String? uid, String? displayName}) {
    if (!isLoggedIn.value) return;
    var changed = false;
    final cleanUid = uid?.trim() ?? '';
    if (cleanUid.isNotEmpty && userId.value != cleanUid) {
      userId.value = cleanUid;
      changed = true;
    }
    final cleanName = displayName?.trim() ?? '';
    if (cleanName.isNotEmpty && username.value != cleanName) {
      username.value = cleanName;
      changed = true;
    }
    if (changed) unawaited(_saveSession());
  }

  /// Recover missing UID from an already-authenticated cookie or browser session (deduplicated).
  Future<String> ensureUserId({bool force = false}) {
    if (!isLoggedIn.value) return Future<String>.value('');
    if (!force && userId.value.isNotEmpty) {
      return Future<String>.value(userId.value);
    }
    if (_cookies.isEmpty && _browserSession == null) {
      return Future<String>.value('');
    }
    return _uidRecoveryFuture ??= _recoverUserIdInternal().whenComplete(() {
      _uidRecoveryFuture = null;
    });
  }

  Future<String> _recoverUserIdInternal() async {
    final version = _sessionVersion;
    if (_cookies.isEmpty && _browserSession != null) {
      try {
        final page = await _browserSession!.get(
          Uri.parse('https://hanime1.me/subscriptions'),
        );
        if (version != _sessionVersion) return userId.value;
        if (page.path == '/login' || page.path == '/login/') {
          AppLogger.w('Hanime1Auth', 'WebView 会话检查跳回登录页，保留本地凭据不自动登出');
          return userId.value;
        }
        final uid = _extractAccountUid(page.html);
        if (uid.isNotEmpty) {
          userId.value = uid;
          await _saveSession();
        }
      } catch (e) {
        AppLogger.w('Hanime1Auth', 'WebView 會話 UID 恢復失敗: $e');
      }
      return userId.value;
    }
    final requestCookie = cookieHeader;
    final candidate = Map<String, String>.of(_cookies);
    final result = await _probeSession(candidate);
    if (version != _sessionVersion || requestCookie != cookieHeader) {
      return userId.value;
    }
    if (result.expired) {
      await rejectSession(requestCookie);
    } else if (result.uid.isNotEmpty) {
      _cookies
        ..clear()
        ..addAll(candidate);
      userId.value = result.uid;
      await _saveSession();
    }
    return userId.value;
  }

  Future<({String uid, bool expired})> _probeSession(
    Map<String, String> candidate,
  ) async {
    for (final path in const ['/subscriptions', '/']) {
      try {
        final response = await _dio.get<String>(
          'https://hanime1.me$path',
          options: Options(headers: {'Cookie': _encodeCookies(candidate)}),
        );
        final responsePath = _sitePath(response.realUri.toString());
        if (responsePath == '/login' || responsePath == '/login/') {
          AppLogger.w('Hanime1Auth', '會話驗證：$path 轉回登入頁');
          return (uid: '', expired: true);
        }
        if (response.statusCode != 200 || responsePath == null) {
          AppLogger.w('Hanime1Auth', '會話驗證：$path HTTP ${response.statusCode}');
          continue;
        }
        _mergeSetCookies(candidate, response.headers['set-cookie']);
        final uid = _extractAccountUid(response.data ?? '');
        if (uid.isNotEmpty && _hasSessionCookie(candidate)) {
          return (uid: uid, expired: false);
        }
      } on DioException catch (error) {
        AppLogger.w(
          'Hanime1Auth',
          '會話驗證：$path ${error.type.name} ${error.response?.statusCode ?? ''}',
        );
      }
    }
    AppLogger.w('Hanime1Auth', '會話驗證：未取得已登入帳戶的 UID');
    return (uid: '', expired: false);
  }

  Future<void> _restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUid = (prefs.getString(_prefUserIdKey) ?? '').trim();
    final savedEmail = prefs.getString(_prefEmailKey) ?? '';
    final candidate = _parseCookieHeader(prefs.getString(_prefCookieKey) ?? '');
    final hasUid = RegExp(r'^\d+$').hasMatch(savedUid);
    final isBrowserSession = prefs.getBool(_prefBrowserSessionKey) ?? false;
    if (isBrowserSession && (hasUid || (prefs.getBool(_prefLoggedInKey) ?? false))) {
      _acceptSession(
        candidate,
        uid: savedUid,
        email: savedEmail,
        displayName: prefs.getString(_prefUsernameKey) ?? '',
        browser: true,
      );
      return;
    }
    final hasProof =
        hasUid ||
        (prefs.getBool(_prefLoggedInKey) ?? false) ||
        _hasRememberCookie(candidate);

    if (!_hasSessionCookie(candidate) || !hasProof) {
      // 不在冷启动阶段主动清空已保存的 Cookie，避免因临时状态丢失登录。
      return;
    }

    if (hasUid) {
      _acceptSession(
        candidate,
        uid: savedUid,
        email: savedEmail,
        displayName: prefs.getString(_prefUsernameKey) ?? '',
      );
    } else {
      // Earlier versions could save a session without a confirmed account.
      unawaited(
        _loginWithCookies(candidate, email: savedEmail, restoring: true),
      );
    }
  }

  void _acceptSession(
    Map<String, String> candidate, {
    required String uid,
    required String email,
    String displayName = '',
    bool browser = false,
  }) {
    _sessionVersion++;
    _browserSession = browser ? Hanime1WebSession() : null;
    if (browser) {
      SmartPreloadService.instance.onAppBackgrounded = () =>
          unawaited(_browserSession?.park());
    }
    _cookies
      ..clear()
      ..addAll(candidate);
    userEmail.value = email;
    userId.value = uid;
    username.value = displayName.isEmpty ? 'Hanime1 用户' : displayName;
    isLoggedIn.value = true;
  }

  Future<void> _saveSession() async {
    final version = _sessionVersion;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (version != _sessionVersion || !isLoggedIn.value) return;
      await Future.wait([
        prefs.setString(_prefCookieKey, cookieHeader),
        prefs.setString(_prefUsernameKey, username.value),
        prefs.setString(_prefUserIdKey, userId.value),
        prefs.setString(_prefEmailKey, userEmail.value),
        prefs.setBool(_prefLoggedInKey, true),
        prefs.setBool(_prefBrowserSessionKey, usesBrowserSession),
      ]);
    } catch (e) {
      AppLogger.w('Hanime1Auth', '保存本地登录凭据异常: $e');
    }
  }

  /// Verify WebView or imported cookies before publishing the account.
  Future<bool> loginWithCookies(String rawCookie, {String email = ''}) =>
      _loginWithCookies(_parseCookieHeader(rawCookie), email: email.trim());

  Future<bool> _loginWithCookies(
    Map<String, String> candidate, {
    required String email,
    bool restoring = false,
  }) async {
    if (isLoggingIn.value || !_hasSessionCookie(candidate)) return false;
    final version = _sessionVersion;
    isLoggingIn.value = true;
    try {
      final result = await _probeSession(candidate);
      if (version != _sessionVersion) return false;
      if (result.uid.isEmpty) {
        if (restoring && result.expired) {
          AppLogger.w('Hanime1Auth', '启动恢复探测返回过期，保留本地凭据不自动登出');
        }
        return false;
      }
      _acceptSession(candidate, uid: result.uid, email: email);
      await _saveSession();
      AppLogger.i('Hanime1Auth', '會話驗證成功');
      return true;
    } finally {
      isLoggingIn.value = false;
    }
  }

  /// Legacy direct sign-in, used by callers that do not open the WebView.
  Future<bool> login(String email, String password) async {
    if (isLoggingIn.value) return false;
    final version = _sessionVersion;
    isLoggingIn.value = true;
    final candidate = <String, String>{};
    try {
      const url = 'https://hanime1.me/login';
      final loginPage = await _dio.get<String>(url);
      _mergeSetCookies(candidate, loginPage.headers['set-cookie']);
      final csrfToken =
          html_parser
              .parse(loginPage.data ?? '')
              .querySelector('input[name="_token"]')
              ?.attributes['value'] ??
          '';
      if (csrfToken.isEmpty || version != _sessionVersion) return false;

      final response = await _dio.post<String>(
        url,
        data: {
          '_token': csrfToken,
          'email': email.trim(),
          'password': password,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {'Cookie': _encodeCookies(candidate), 'Referer': url},
          followRedirects: false,
        ),
      );
      final target = Uri.tryParse(response.headers.value('location') ?? '');
      if (response.statusCode != 302 ||
          target == null ||
          target.path.isEmpty ||
          target.path == '/login' ||
          version != _sessionVersion) {
        return false;
      }
      _mergeSetCookies(candidate, response.headers['set-cookie']);
      if (!_hasSessionCookie(candidate)) return false;
      final result = await _probeSession(candidate);
      if (result.uid.isEmpty || version != _sessionVersion) return false;
      _acceptSession(candidate, uid: result.uid, email: email.trim());
      await _saveSession();
      return true;
    } on DioException catch (error) {
      AppLogger.w('Hanime1Auth', '原生登入失敗：${error.type.name}');
      return false;
    } finally {
      isLoggingIn.value = false;
    }
  }

  Future<void> logout() async {
    final version = ++_sessionVersion;
    _browserSession = null;
    _cookies.clear();
    isLoggedIn.value = false;
    username.value = '';
    userId.value = '';
    userEmail.value = '';

    final prefs = await SharedPreferences.getInstance();
    if (version != _sessionVersion) return;
    await Future.wait([
      prefs.remove(_prefCookieKey),
      prefs.remove(_prefUsernameKey),
      prefs.remove(_prefUserIdKey),
      prefs.remove(_prefEmailKey),
      prefs.remove(_prefLoggedInKey),
      prefs.remove(_prefBrowserSessionKey),
    ]);
    AppLogger.i('Hanime1Auth', '已退出登录');
  }
}
