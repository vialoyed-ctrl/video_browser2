import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/services/hanime1_auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    Get.reset();
  });

  test(
    'extractUidFromHtml prioritizes own account menu links over creator links',
    () {
      const html = '''
      <html>
        <body>
          <div class="creator-card"><a href="https://hanime1.me/user/999999">Other Creator</a></div>
          <nav>
            <a href="https://hanime1.me/user/100001/histories">觀看紀錄</a>
            <a href="https://hanime1.me/user/100001/saves">稍後觀看</a>
            <form action="https://hanime1.me/logout" method="POST"></form>
          </nav>
        </body>
      </html>
    ''';

      expect(Hanime1AuthService.extractUidFromHtml(html), '100001');
      expect(Hanime1AuthService.hasAuthenticatedMarkers(html), isTrue);
    },
  );

  test('extractDisplayNameFromHtml prefers .profile-display-name over h1', () {
    const html = '''
      <html>
        <body>
          <h1>Hanime1.me</h1>
          <div class="profile-display-name">TestUser</div>
          <div class="profile-sub-stats-id">ID: 204888</div>
        </body>
      </html>
    ''';

    expect(Hanime1AuthService.extractDisplayNameFromHtml(html), 'TestUser');
    expect(Hanime1AuthService.extractUidFromHtml(html), '204888');
  });

  test(
    'guest hanime1_session cookie alone does not restore fake logged-in state',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'hanime1_cookies': 'hanime1_session=guest_token_123',
        'hanime1_email': 'saved@example.invalid',
      });

      final auth = await Hanime1AuthService().init();
      expect(auth.isLoggedIn.value, isFalse);
      expect(auth.userId.value, isEmpty);
      expect(auth.cookieHeader, isEmpty);
    },
  );

  test('updateSessionCookies ignores set-cookie when logged out', () async {
    final auth = await Hanime1AuthService().init();
    auth.updateSessionCookies(<String>['hanime1_session=guest_xyz; Path=/']);
    expect(auth.isLoggedIn.value, isFalse);
    expect(auth.cookieHeader, isEmpty);
  });

  test('tryBackfillUidFromHtml backfills missing UID when logged in', () async {
    final auth = await Hanime1AuthService().init();
    auth.isLoggedIn.value = true;
    auth.userId.value = '';
    const html =
        '<nav><form action="/logout"></form>'
        '<a href="/user/778899/playlists">播放清單</a></nav>';

    final ok = auth.tryBackfillUidFromHtml(html);
    expect(ok, isTrue);
    expect(auth.userId.value, '778899');
  });

  test(
    'public links and an incomplete account page cannot commit a session',
    () async {
      final auth = await Hanime1AuthService(
        dio: _stubResponses((request) {
          return Response<String>(
            requestOptions: request,
            statusCode: 200,
            data: request.uri.path == '/subscriptions'
                ? '<a href="/user/999/likes">公開連結</a>'
                : '<form action="/logout"></form><a href="/user/999">創作者</a>',
          );
        }),
      ).init();

      expect(await auth.loginWithCookies('hanime1_session=guest'), isFalse);
      expect(auth.isLoggedIn.value, isFalse);
      expect(auth.cookieHeader, isEmpty);
    },
  );

  test(
    'verified identity commits and a blocked re-login preserves it',
    () async {
      var blocked = false;
      final auth = await Hanime1AuthService(
        dio: _stubResponses((request) {
          return Response<String>(
            requestOptions: request,
            statusCode: blocked ? 403 : 200,
            data: blocked
                ? '<title>Access denied</title>'
                : '''
          <a href="/user/999">創作者</a>
          <nav><form action="/logout"></form>
          <a href="/user/123/histories">觀看紀錄</a></nav>
        ''',
          );
        }),
      ).init();

      expect(await auth.loginWithCookies('hanime1_session=account'), isTrue);
      expect(auth.userId.value, '123');
      blocked = true;
      expect(await auth.loginWithCookies('hanime1_session=other'), isFalse);
      expect(auth.isLoggedIn.value, isTrue);
      expect(auth.cookieHeader, 'hanime1_session=account');
      expect(auth.userId.value, '123');
    },
  );

  test('a rejected legacy session stays logged out and retains stored credentials', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'hanime1_cookies': 'hanime1_session=guest',
      'hanime1_logged_in': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final auth = await Hanime1AuthService(
      dio: _stubResponses((request) {
        return Response<String>(
          requestOptions: request,
          statusCode: 200,
          redirects: [
            RedirectRecord(302, 'GET', Uri.parse('https://hanime1.me/login')),
          ],
        );
      }),
    ).init();

    expect(auth.isLoggedIn.value, isFalse);
    if (auth.isLoggingIn.value) {
      await auth.isLoggingIn.stream.firstWhere((busy) => !busy);
    }
    expect(auth.isLoggedIn.value, isFalse);
    expect(prefs.getString('hanime1_cookies'), 'hanime1_session=guest');
  });

  test(
    'browser login confirms its own account without storing browser cookies',
    () async {
      final auth = await Hanime1AuthService().init();
      expect(
        await auth.loginFromBrowser('<a href="/user/999">公開帳戶</a>'),
        isFalse,
      );
      expect(
        await auth.loginFromBrowser('''
      <nav><form action="/logout"></form>
      <a href="/user/123/histories">觀看紀錄</a></nav>
    '''),
        isTrue,
      );
      expect(auth.cookieHeader, isEmpty);

      final restored = await Hanime1AuthService().init();
      expect(restored.isLoggedIn.value, isTrue);
      expect(restored.usesBrowserSession, isTrue);
      expect(restored.userId.value, '123');
      await restored.logout();
      expect((await Hanime1AuthService().init()).usesBrowserSession, isFalse);
    },
  );
}

Dio _stubResponses(Response<String> Function(RequestOptions) respond) =>
    Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) => handler.resolve(respond(request)),
        ),
      );
