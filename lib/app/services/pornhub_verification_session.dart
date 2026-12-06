import 'dart:async';

import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Shares the site's verification cookie without replacing the account session.
class PornHubVerificationSession {
  static const _channel = MethodChannel(
    'com.example.video_browser/webview_cookies',
  );
  static final _pending = <String, Future<String?>>{};
  static final _cookieValue = RegExp(r'^\d+\*\d+:\d+:\d+:1$');

  static String? verificationCookie(String header) {
    for (final part in header.split(';')) {
      final pair = part.trim();
      final equals = pair.indexOf('=');
      if (equals > 0 && _cookieValue.hasMatch(pair.substring(equals + 1))) {
        return pair;
      }
    }
    return null;
  }

  static String merge(String existing, String verification) {
    final name = verification.split('=').first.trim();
    final parts = existing.split(';').map((part) => part.trim()).where((part) {
      return part.isNotEmpty && part.split('=').first.trim() != name;
    });
    return [...parts, verification].join('; ');
  }

  Future<bool> canUseForGuest(Uri uri) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'getCookies',
        {'url': uri.toString()},
      );
      for (final part in (raw ?? '').split(';')) {
        final pair = part.trim();
        if (pair.isEmpty) continue;
        final name = pair.split('=').first.trim();
        if (name == 'age_verified' || name == 'platform') continue;
        if (verificationCookie(pair) != null) continue;
        return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> read(Uri uri) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'getCookies',
        {'url': uri.toString()},
      );
      return verificationCookie(raw ?? '');
    } catch (_) {
      return null;
    }
  }

  Future<String?> verify(Uri uri, String userAgent) {
    final key = uri.origin + uri.path + '|' + userAgent;
    return _pending.putIfAbsent(key, () {
      final task = _verify(uri, userAgent);
      task.whenComplete(() {
        if (identical(_pending[key], task)) _pending.remove(key);
      });
      return task;
    });
  }

  Future<String?> _verify(Uri uri, String userAgent) async {
    final webView = WebViewController();
    try {
      final previousCookie = await read(uri);
      await webView.setJavaScriptMode(JavaScriptMode.unrestricted);
      await webView.setUserAgent(userAgent);
      await webView.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final target = Uri.tryParse(request.url);
          return !request.isMainFrame ||
                  (target != null &&
                      target.scheme == 'https' &&
                      target.host == uri.host &&
                      target.port == 443 &&
                      target.userInfo.isEmpty)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ));
      await webView.loadRequest(uri);
      for (var attempt = 0; attempt < 16; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final cookie = await read(uri);
        if (cookie != null && cookie != previousCookie) return cookie;
      }
    } catch (_) {
      return null;
    } finally {
      try {
        await webView.setNavigationDelegate(NavigationDelegate());
        await webView.loadRequest(Uri.parse('about:blank'));
      } catch (_) {}
    }
    return null;
  }
}
