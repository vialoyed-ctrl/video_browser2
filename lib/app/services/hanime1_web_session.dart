import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

typedef Hanime1AccountPage = ({int? status, String path, String html});

/// Loads account pages through Android WebView's own first-party session.
class Hanime1WebSession {
  Future<void> _pending = Future<void>.value();
  WebViewController? _webView;
  Future<Hanime1AccountPage>? _activeLoad;
  Completer<Hanime1AccountPage>? _pageCompleter;
  bool _pageDone = true;
  final Map<String, Future<Hanime1AccountPage>> _inFlight =
      <String, Future<Hanime1AccountPage>>{};
  final Map<int, Completer<Hanime1AccountPage?>> _fetchCompleters =
      <int, Completer<Hanime1AccountPage?>>{};
  int _fetchSeq = 0;
  bool _sessionPrimed = false;
  Timer? _idleParkTimer;

  void _resetIdleParkTimer() {
    _idleParkTimer?.cancel();
    _idleParkTimer = Timer(const Duration(minutes: 2), () {
      unawaited(park());
    });
  }

  /// Releases the background WebView renderer/JS timers when idle or backgrounded.
  Future<void> park() async {
    _idleParkTimer?.cancel();
    _idleParkTimer = null;
    final webView = _webView;
    _webView = null;
    _sessionPrimed = false;
    _pageDone = true;
    final pageCompleter = _pageCompleter;
    _pageCompleter = null;
    if (pageCompleter != null && !pageCompleter.isCompleted) {
      pageCompleter.complete((status: null, path: '', html: ''));
    }
    for (final completer in _fetchCompleters.values.toList()) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _fetchCompleters.clear();
    if (webView != null) {
      try {
        await webView.loadRequest(Uri.parse('about:blank'));
      } catch (_) {}
    }
  }

  static bool isSite(Uri? uri) =>
      uri?.scheme == 'https' && uri?.host == 'hanime1.me' && uri?.port == 443;

  static Future<Hanime1AccountPage> readCurrent(
    WebViewController controller,
  ) async {
    final result = await controller.runJavaScriptReturningResult(r'''
      JSON.stringify(location.origin === 'https://hanime1.me' ? {
        status: performance.getEntriesByType('navigation')[0]?.responseStatus,
        path: location.pathname,
        html: document.documentElement.outerHTML
      } : {path: '', html: ''})
    ''');
    final decoded = jsonDecode(result.toString());
    final page = decoded is String ? jsonDecode(decoded) : decoded;
    return (
      status: page['status'] as int?,
      path: page['path'] as String,
      html: page['html'] as String,
    );
  }

  Future<Hanime1AccountPage> get(Uri uri) {
    _resetIdleParkTimer();
    final key = uri.toString();
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final next = _getFastOrLoad(uri);
    _inFlight[key] = next;
    return next.whenComplete(() {
      if (identical(_inFlight[key], next)) {
        _inFlight.remove(key);
      }
    });
  }

  /// Uses the authenticated page's fetch, never loading a watch page in WebView.
  Future<Hanime1AccountPage> getWatch(Uri uri, {required Uri accountPage}) async {
    if (!isSite(uri) || uri.path != '/watch' || !isSite(accountPage)) {
      throw ArgumentError('Invalid watch URL');
    }
    if (!_sessionPrimed || _webView == null) await get(accountPage);
    final webView = _webView;
    if (!_sessionPrimed || webView == null) throw StateError('Browser session unavailable');
    _resetIdleParkTimer();
    final result = await _fetchInPage(webView, uri, headersOnly: true);
    if (result == null) throw StateError('Browser watch request failed');
    return result;
  }

  Future<Hanime1AccountPage> _getFastOrLoad(Uri uri) async {
    if (!isSite(uri)) throw ArgumentError.value(uri.host, 'host');
    // Once WebView is already on hanime1.me, in-page fetch() skips subresource
    // loading (CSS/images/scripts) and runs concurrently in ~200-400ms.
    if (_sessionPrimed && _webView != null) {
      try {
        final fast = await _fetchInPage(_webView!, uri);
        if (fast != null &&
            fast.status != null &&
            fast.status! >= 200 &&
            fast.status! < 400 &&
            fast.html.isNotEmpty) {
          return fast;
        }
      } catch (_) {}
    }
    final next = _pending.then((_) => _load(uri));
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Hanime1AccountPage?> _fetchInPage(
    WebViewController controller,
    Uri uri, {
    bool headersOnly = false,
  }
  ) async {
    final reqId = ++_fetchSeq;
    final completer = Completer<Hanime1AccountPage?>();
    _fetchCompleters[reqId] = completer;
    final targetJson = jsonEncode(uri.toString());
    try {
      await controller.runJavaScript('''
        (async () => {
          try {
            if (location.origin !== 'https://hanime1.me') {
              Hanime1FetchBridge.postMessage(JSON.stringify({id: $reqId, ok: false}));
              return;
            }
            const resp = await fetch($targetJson, { credentials: 'include' });
            const html = ${headersOnly ? "''" : 'await resp.text()'};
            ${headersOnly ? 'if (resp.body) await resp.body.cancel();' : ''}
            const finalUrl = new URL(resp.url || $targetJson, location.origin);
            Hanime1FetchBridge.postMessage(JSON.stringify({
              id: $reqId,
              ok: true,
              status: resp.status,
              path: finalUrl.pathname,
              html
            }));
          } catch (e) {
            Hanime1FetchBridge.postMessage(JSON.stringify({id: $reqId, ok: false}));
          }
        })();
      ''');
      return await completer.future.timeout(const Duration(seconds: 10));
    } finally {
      _fetchCompleters.remove(reqId);
    }
  }

  Future<WebViewController> _ensureWebView() async {
    final existing = _webView;
    if (existing != null) return existing;
    final webView = WebViewController();
    await webView.setJavaScriptMode(JavaScriptMode.unrestricted);
    await webView.addJavaScriptChannel(
      'Hanime1FetchBridge',
      onMessageReceived: (JavaScriptMessage message) {
        try {
          final decoded = jsonDecode(message.message);
          if (decoded is! Map) return;
          final id = decoded['id'];
          if (id is! int) return;
          final completer = _fetchCompleters.remove(id);
          if (completer == null || completer.isCompleted) return;
          if (decoded['ok'] != true) {
            completer.complete(null);
            return;
          }
          completer.complete((
            status: decoded['status'] as int?,
            path: (decoded['path'] as String?) ?? '',
            html: (decoded['html'] as String?) ?? '',
          ));
        } catch (_) {}
      },
    );
    await webView.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            !request.isMainFrame || isSite(Uri.tryParse(request.url))
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageFinished: (url) async {
          if (_pageDone || !isSite(Uri.tryParse(url))) return;
          final path = Uri.parse(url).path;
          final completer = _pageCompleter;
          if (completer == null || completer.isCompleted) return;
          try {
            if (await webView.currentUrl() != url || _pageDone) return;
            final page = await readCurrent(webView);
            if (page.path != path || _pageDone || completer.isCompleted) return;
            _pageDone = true;
            _sessionPrimed = true;
            completer.complete(page);
          } catch (_) {
            if (_pageDone || completer.isCompleted) return;
            _pageDone = true;
            completer.complete((status: null, path: path, html: ''));
          }
        },
      ),
    );
    _webView = webView;
    return webView;
  }

  Future<Hanime1AccountPage> _load(Uri uri) async {
    if (!isSite(uri)) throw ArgumentError.value(uri.host, 'host');
    final active = _activeLoad;
    if (active != null) {
      await active.catchError((Object _) => (status: null, path: '', html: ''));
    }
    final webView = await _ensureWebView();
    final loaded = Completer<Hanime1AccountPage>();
    _pageCompleter = loaded;
    _pageDone = false;
    final task = () async {
      try {
        await webView.loadRequest(uri);
        return await loaded.future.timeout(const Duration(seconds: 15));
      } catch (_) {
        if (!_sessionPrimed) {
          _webView = null;
          try {
            await webView.loadRequest(Uri.parse('about:blank'));
          } catch (_) {}
        }
        rethrow;
      } finally {
        _pageDone = true;
        if (identical(_pageCompleter, loaded)) {
          _pageCompleter = null;
        }
      }
    }();
    _activeLoad = task;
    try {
      return await task;
    } finally {
      if (identical(_activeLoad, task)) {
        _activeLoad = null;
      }
    }
  }
}
