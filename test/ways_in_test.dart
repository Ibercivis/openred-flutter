// Which ways in the sign-in screen shows for each answer of the server, and the
// hidden gesture: pressing and holding the logo shows the Ibercivis button to
// the people who test it, while the other ways in are still open.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_red/features/auth/login_screen.dart';
import 'package:open_red/ibercivis_account.dart';
import 'package:open_red/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'installed_version.dart';

const service = {'issuer': 'https://sign-in.openred.test/realms/a', 'client_id': 'openred'};

final ibercivisButton = find.text('Sign in with your Ibercivis account');
final googleButton = find.text('Continue with Google');
final signUp = find.textContaining("Don't have an account");
final password = find.widgetWithText(TextFormField, 'Password');
final beforeTheButton = find.textContaining('will be refused');

http.Response options({required bool only, Object? appSignIn = service}) => http.Response(
      jsonEncode({'ibercivis_account_only': only, 'app_sign_in': appSignIn}),
      200,
    );

void main() {
  setUp(() {
    installAsInPubspec();
    SharedPreferences.setMockInitialValues({});
  });

  /// Opens the sign-in screen against a server that gives [answer], and holds
  /// the logo if [holdLogo].
  Future<void> open(
    WidgetTester tester,
    http.Response Function() answer, {
    bool holdLogo = false,
  }) =>
      http.runWithClient(() async {
        await tester.pumpWidget(
          const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LoginScreen(),
          ),
        );
        await tester.pumpAndSettle();
        if (holdLogo) {
          await tester.longPress(find.byType(Image));
          await tester.pumpAndSettle();
        }
      }, () => MockClient((_) async => answer()));

  void expectTodaysWaysIn() {
    expect(password, findsOneWidget);
    expect(googleButton, findsOneWidget);
    expect(signUp, findsOneWidget);
  }

  testWidgets('an Ibercivis account alone, when the server accepts no other', (tester) async {
    await open(tester, () => options(only: true));

    expect(ibercivisButton, findsOneWidget);
    expect(password, findsNothing);
    expect(googleButton, findsNothing);
    expect(signUp, findsNothing);
  });

  testWidgets("today's ways in alone, while the server accepts them", (tester) async {
    await open(tester, () => options(only: false));

    expectTodaysWaysIn();
    expect(ibercivisButton, findsNothing);
  });

  testWidgets("today's ways in on a server without the route", (tester) async {
    await open(tester, () => http.Response('Not found', 404));

    expectTodaysWaysIn();
    expect(ibercivisButton, findsNothing);
  });

  testWidgets("today's ways in when the server names no service to open", (tester) async {
    await open(tester, () => options(only: true, appSignIn: null));

    expectTodaysWaysIn();
    expect(ibercivisButton, findsNothing);
  });

  testWidgets("today's ways in when the service is over plain HTTP", (tester) async {
    final overHttp = {...service, 'issuer': 'http://sign-in.openred.test/realms/a'};
    await open(tester, () => options(only: true, appSignIn: overHttp));

    expectTodaysWaysIn();
    expect(ibercivisButton, findsNothing);
  });

  group('holding the logo', () {
    testWidgets('adds the Ibercivis button, after who it refuses', (tester) async {
      await open(tester, () => options(only: false), holdLogo: true);

      expectTodaysWaysIn();
      expect(ibercivisButton, findsOneWidget);
      expect(
        tester.getTopLeft(beforeTheButton).dy,
        lessThan(tester.getTopLeft(ibercivisButton).dy),
      );
    });

    testWidgets('says so when the server names no service', (tester) async {
      await open(tester, () => options(only: false, appSignIn: null), holdLogo: true);

      expect(find.textContaining('not available'), findsOneWidget);
      expect(ibercivisButton, findsNothing);
    });

    testWidgets('changes nothing when it is already the only way in', (tester) async {
      await open(tester, () => options(only: true), holdLogo: true);

      expect(ibercivisButton, findsOneWidget);
      expect(beforeTheButton, findsNothing);
    });

    testWidgets('is not announced to a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, () => options(only: false));

      expect(find.semantics.byAction(SemanticsAction.longPress), findsNothing);
      semantics.dispose();
    });
  });

  group('what a refusal says', () {
    Future<String> message(WidgetTester tester, IbercivisSignInFailure failure, {required bool only}) async {
      late String text;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(builder: (context) {
          final bar = ibercivisSignInFailureSnackBar(
            AppLocalizations.of(context), failure, ibercivisAccountOnly: only,
          );
          text = (bar.content as Text).data!;
          return const SizedBox();
        }),
      ));
      return text;
    }

    for (final failure in [IbercivisSignInFailure.emailInUse, IbercivisSignInFailure.declined]) {
      testWidgets('$failure names the password only while it still works', (tester) async {
        expect(await message(tester, failure, only: false), contains('password'));
        expect(await message(tester, failure, only: true), isNot(contains('password')));
      });
    }
  });
}
