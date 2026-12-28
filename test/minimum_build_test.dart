// The check at launch: a build older than the oldest one the API accepts asks
// its user to update and goes no further. Any doubt starts the app as usual,
// because recording in the field needs no network.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_red/api_service.dart';
import 'package:open_red/features/auth/login_screen.dart';
import 'package:open_red/features/auth/splash_screen.dart';
import 'package:open_red/features/auth/update_required_screen.dart';
import 'package:open_red/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const downloadPage = 'https://openred.test/app/';

http.Response minimum(int build, {String? page = downloadPage}) => http.Response(
      jsonEncode({'minimum_build': build, 'download_url': page}),
      200,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Open-red',
      packageName: 'es.ibercivis.openred',
      version: '1.1.0',
      buildNumber: '9',
      buildSignature: '',
    );
  });

  Future<T> against<T>(http.Response Function(http.Request) answer, Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient((request) async => answer(request)));

  group('the update the server requires', () {
    Future<RequiredUpdate?> asked(http.Response Function(http.Request) answer) =>
        against(answer, () => ApiService().requiredUpdate());

    test('a lower build number has to update, and is told where', () async {
      final update = await asked((_) => minimum(10));

      expect(update?.downloadPage, Uri.parse(downloadPage));
    });

    test('the minimum itself and any later build start', () async {
      expect(await asked((_) => minimum(9)), isNull);
      expect(await asked((_) => minimum(0)), isNull);
    });

    test('an update is required even with no usable address to offer', () async {
      for (final page in [null, '', 'javascript:alert(1)']) {
        final update = await asked((_) => minimum(10, page: page));

        expect(update, isNotNull);
        expect(update!.downloadPage, isNull);
      }
    });

    test('a server without the route stops nobody', () async {
      expect(await asked((_) => http.Response('Not found', 404)), isNull);
    });

    test('no answer, or one that makes no sense, stops nobody', () async {
      expect(await asked((_) => throw http.ClientException('no route to host')), isNull);
      expect(await asked((_) => http.Response('<html>', 200)), isNull);
      expect(await asked((_) => http.Response('{"minimum_build": "soon"}', 200)), isNull);
    });
  });

  group('the launch', () {
    Future<void> launch(WidgetTester tester, http.Response Function(http.Request) answer) =>
        against(answer, () async {
          await tester.pumpWidget(
            const MaterialApp(
              locale: Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: SplashScreen(),
            ),
          );
          await tester.pump(const Duration(seconds: 2));
          await tester.pump(const Duration(seconds: 1));
        });

    http.Response Function(http.Request) withMinimum(int build, {String? page = downloadPage}) =>
        (request) => request.url.path == '/api/minimum-app-build/'
            ? minimum(build, page: page)
            : http.Response('Not found', 404);

    testWidgets('too old a build stops at the message to update', (tester) async {
      await launch(tester, withMinimum(10));

      expect(find.byType(UpdateRequiredScreen), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.textContaining('Do not uninstall'), findsOneWidget);
    });

    testWidgets('the download page is offered on Android', (tester) async {
      await launch(tester, withMinimum(10));

      expect(find.text('Open the download page'), findsOneWidget);
      expect(find.textContaining('from the OpenRed download page'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('with no download page, Android is sent to the store alone', (tester) async {
      await launch(tester, withMinimum(10, page: ''));

      expect(find.textContaining('in the app store'), findsOneWidget);
      expect(find.textContaining('download page'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('an iPhone is not sent to a page that only has the Android app', (tester) async {
      await launch(tester, withMinimum(10));

      expect(find.byType(UpdateRequiredScreen), findsOneWidget);
      expect(find.textContaining('in the app store'), findsOneWidget);
      expect(find.textContaining('download page'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a signed-in user stops there too, and stays signed in', (tester) async {
      SharedPreferences.setMockInitialValues({'auth_token': 'a-stored-token', 'auth_user_id': 7});

      await launch(
        tester,
        (request) => request.url.path == '/api/minimum-app-build/'
            ? minimum(10)
            : http.Response(jsonEncode({'detail': 'Token no válido.'}), 401),
      );

      expect(find.byType(UpdateRequiredScreen), findsOneWidget);
      expect(await ApiService().getToken(), 'a-stored-token');
      expect(await ApiService().getStoredUserId(), 7);
    });

    testWidgets('a refused token opens the sign-in screen, and is forgotten', (tester) async {
      SharedPreferences.setMockInitialValues({'auth_token': 'a-stored-token', 'auth_user_id': 7});

      await launch(
        tester,
        (request) => request.url.path == '/dj-rest-auth/user/'
            ? http.Response(jsonEncode({'detail': 'Token no válido.'}), 401)
            : http.Response('Not found', 404),
      );

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(await ApiService().getToken(), isNull);
      expect(await ApiService().getStoredUserId(), isNull);
    });

    testWidgets('a build that is new enough starts', (tester) async {
      await launch(tester, withMinimum(9));

      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('with no network the app starts', (tester) async {
      await launch(tester, (_) => throw http.ClientException('no route to host'));

      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });
}
