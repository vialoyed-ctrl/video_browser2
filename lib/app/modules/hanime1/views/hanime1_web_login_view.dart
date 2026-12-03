import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/app_theme.dart';
import '../../../services/hanime1_web_session.dart';
import '../../../core/app_logger.dart';

class Hanime1WebLoginView extends StatefulWidget {
  const Hanime1WebLoginView({
    super.key,
    required this.verifyPage,
    this.initialEmail = '',
    this.initialPassword = '',
  });

  final String initialEmail;
  final String initialPassword;
  final Future<bool> Function(String html) verifyPage;

  @override
  State<Hanime1WebLoginView> createState() => _Hanime1WebLoginViewState();
}

class _Hanime1WebLoginViewState extends State<Hanime1WebLoginView> {
  static const String _loginUrl = 'https://hanime1.me/login';
  static const MethodChannel _cookieChannel = MethodChannel(
    'com.example.video_browser/webview_cookies',
  );

  late final WebViewController _controller;

  int _progress = 0;
  String _currentUrl = _loginUrl;
  bool _credentialsInjected = false;
  bool _isCapturing = false;
  bool _completed = false;
  bool _retriedMissingHome = false;
  Timer? _captureTimer;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (request.isMainFrame &&
                ((_isHanimeHost(uri) && uri!.path == '/auth/google') ||
                    uri?.host == 'accounts.google.com')) {
              _offerBrowserLogin();
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onProgress: (int progress) {
            if (!mounted) return;
            setState(() => _progress = progress.clamp(0, 100));
          },
          onPageStarted: (String url) {
            if (!mounted) return;
            _captureTimer?.cancel();
            setState(() => _currentUrl = url);
          },
          onUrlChange: (change) {
            if (!mounted) return;
            _captureTimer?.cancel();
            final url = change.url;
            if (url == null) return;
            _captureTimer = Timer(const Duration(seconds: 1), () {
              unawaited(_handlePageFinished(url));
            });
          },
          onPageFinished: (String url) {
            if (!mounted) return;
            _captureTimer?.cancel();
            setState(() {
              _currentUrl = url;
              _progress = 100;
            });
            unawaited(_handlePageFinished(url));
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));
  }

  @override
  void dispose() {
    _captureTimer?.cancel();
    super.dispose();
  }

  bool _isHanimeHost(Uri? uri) {
    return uri?.scheme == 'https' &&
        uri?.host == 'hanime1.me' &&
        uri?.port == 443;
  }

  bool _isLoginPath(String path) {
    final normalized = path.toLowerCase();
    return normalized == '/login' || normalized.startsWith('/login/');
  }

  bool _isExcludedAuthOrChallengePath(String path) {
    final normalized = path.toLowerCase();
    return normalized == '/login' ||
        normalized.startsWith('/login/') ||
        normalized == '/register' ||
        normalized.startsWith('/register/') ||
        normalized == '/password' ||
        normalized.startsWith('/password/') ||
        normalized == '/auth' ||
        normalized.startsWith('/auth/') ||
        normalized.contains('/cdn-cgi/');
  }

  Future<void> _handlePageFinished(String url) async {
    if (!mounted || _completed) return;
    if (await _controller.currentUrl() != url || !mounted) return;
    final uri = Uri.tryParse(url);
    if (!_isHanimeHost(uri)) return;

    final path = uri!.path;
    if (path == '/home' && !_retriedMissingHome) {
      try {
        final page = await Hanime1WebSession.readCurrent(_controller);
        if (mounted &&
            !_retriedMissingHome &&
            page.path == '/home' &&
            page.status == 404) {
          _retriedMissingHome = true;
          await _controller.loadRequest(Uri.parse('https://hanime1.me/'));
          return;
        }
      } on PlatformException {
        return;
      }
    }
    if (_isLoginPath(path)) {
      await _injectInitialCredentialsIfNeeded();
      return;
    }

    if (!_isExcludedAuthOrChallengePath(path)) {
      await _tryCaptureCookies();
    }
  }

  Future<void> _injectInitialCredentialsIfNeeded() async {
    if (_credentialsInjected) return;
    final email = widget.initialEmail.trim();
    final password = widget.initialPassword;
    if (email.isEmpty && password.isEmpty) return;

    _credentialsInjected = true;
    final js =
        '''
      (function() {
        if (location.origin !== 'https://hanime1.me' || !/^\\/login(?:\\/|\$)/.test(location.pathname)) return;
        function setVal(selector, value) {
          if (!value) return;
          var el = document.querySelector(selector);
          if (!el) return;
          el.focus();
          el.value = value;
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        setVal('#email', ${jsonEncode(email)});
        setVal('#password', ${jsonEncode(password)});
      })();
    ''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {
      // Ignore injection errors when page DOM is not ready or navigating.
    }
  }

  Future<bool> _isPageAuthenticatedAndNotChallenge() async {
    const js = r'''
      (function() {
        var title = (document.title || '').toLowerCase();
        var isCf = title.indexOf('just a moment') !== -1 ||
            Boolean(document.querySelector('#challenge-running, #cf-wrapper, .cf-browser-verification'));
        if (isCf) return false;
        return Boolean(
          [...document.querySelectorAll('a[href], form[action]')].some(function(el) {
            var target = new URL(el.href || el.action, window.location.href);
            return target.origin === location.origin && /^\/logout\/?$/.test(target.pathname);
          })
        );
      })();
    ''';
    try {
      final result = await _controller.runJavaScriptReturningResult(js);
      if (result is bool) return result;
      return result.toString().trim().toLowerCase() == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> _tryCaptureCookies({bool manual = false}) async {
    if (!mounted || _completed || _isCapturing) return;
    setState(() => _isCapturing = true);
    try {
      final url = Uri.tryParse(await _controller.currentUrl() ?? '');
      if (!mounted) return;
      if (!_isHanimeHost(url) || _isExcludedAuthOrChallengePath(url!.path)) {
        if (manual) _showSnackBar('請先在官網完成登入，再點擊完成');
        return;
      }
      if (!manual && !await _isPageAuthenticatedAndNotChallenge()) return;
      final page = await Hanime1WebSession.readCurrent(_controller);
      if (!mounted || _completed || page.path != url.path) return;
      final isAuthenticated =
          (page.status == null || page.status == 0 || page.status == 200) &&
          await widget.verifyPage(page.html);
      if (!mounted || _completed) return;

      if (!isAuthenticated) {
        _showSnackBar('無法驗證官網會話，請確認登入成功與網路連線後再點擊完成');
        return;
      }

      _completed = true;
      Navigator.of(context).pop(true);
    } on PlatformException {
      AppLogger.w('Hanime1Auth', 'WebView 讀取官網登入頁失敗');
      if (manual && mounted) {
        _showSnackBar('讀取官網登入頁失敗，請稍後重試');
      }
    } catch (_) {
      if (manual && mounted) {
        _showSnackBar('無法確認登入狀態，請稍後重試');
      }
    } finally {
      if (mounted && !_completed) setState(() => _isCapturing = false);
    }
  }

  void _offerBrowserLogin() {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Google 登入需在系統瀏覽器完成。返回後可手動匯入 Cookie。'),
          action: SnackBarAction(
            label: '開啟瀏覽器',
            onPressed: () async {
              try {
                await _cookieChannel.invokeMethod<void>('openGoogleLogin');
              } on PlatformException {
                _showSnackBar('無法開啟系統瀏覽器');
              }
            },
          ),
        ),
      );
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = _progress < 100;

    return Scaffold(
      backgroundColor: context.cBg,
      appBar: AppBar(
        backgroundColor: context.cSurface,
        foregroundColor: context.cTextMain,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '網頁登入 Hanime1',
              style: TextStyle(
                color: context.cTextMain,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              Uri.tryParse(_currentUrl)?.host ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.cTextSub,
                fontSize: 11,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '重新整理',
            icon: Icon(Icons.refresh_rounded, color: context.cTextMain),
            onPressed: () => unawaited(_controller.reload()),
          ),
          TextButton(
            onPressed: _isCapturing
                ? null
                : () => unawaited(_tryCaptureCookies(manual: true)),
            style: TextButton.styleFrom(foregroundColor: context.cAccent),
            child: Text(
              _isCapturing ? '驗證中…' : '完成',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: isLoading
              ? LinearProgressIndicator(
                  value: _progress > 0 ? _progress / 100.0 : null,
                  minHeight: 2,
                  backgroundColor: context.cSurface,
                  valueColor: AlwaysStoppedAnimation<Color>(context.cAccent),
                )
              : const SizedBox(height: 2),
        ),
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
