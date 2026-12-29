// Signing in with an Ibercivis account at an address no OpenRed account holds:
// the app shows the terms, and only an acceptance creates the account.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_red/api_service.dart';
import 'package:open_red/features/auth/ibercivis_account_offer_dialog.dart';
import 'package:open_red/features/auth/login_screen.dart';
import 'package:open_red/ibercivis_account.dart';
import 'package:open_red/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'installed_version.dart';

const code = IbercivisAccountCode(
  code: 'an-authorization-code',
  codeVerifier: 'the-verifier',
  redirectUri: ibercivisAccountRedirectUri,
);

const offer = {'new_account_ticket': 'one-answer', 'email': 'newcomer@openred.invalid'};

Widget anApp(WidgetBuilder home) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: home),
    );

void main() {
  group('the API answers with an offer to create an account', () {
    late List<http.Request> sent;

    setUp(() {
      installAsInPubspec();
      SharedPreferences.setMockInitialValues({});
      sent = [];
    });

    Future<IbercivisSignInFailure?> redeem(
      List<http.Response> answers, {
      required ConfirmIbercivisAccountOffer confirmOffer,
    }) {
      final client = MockClient((request) async {
        sent.add(request);
        return answers[sent.length - 1];
      });
      return http.runWithClient(
        () => ApiService().redeemIbercivisAccountCode(code, confirmOffer: confirmOffer),
        () => client,
      );
    }

    test('accepting creates the account and signs in', () async {
      final failure = await redeem(
        [
          http.Response(jsonEncode(offer), 202),
          http.Response(jsonEncode({'key': 'the-token'}), 200),
          http.Response(jsonEncode({'pk': 12}), 200),
        ],
        confirmOffer: (offer) async => offer is IbercivisNewAccountOffer,
      );

      expect(failure, isNull);
      expect(sent[1].url.path, '/dj-rest-auth/ibercivis/new-account/');
      expect(jsonDecode(sent[1].body), {
        'new_account_ticket': 'one-answer',
        'wording': '2026-12-new-account-placeholder',
      });
      expect(await ApiService().getToken(), 'the-token');
    });

    test('declining posts nothing more and signs nobody in', () async {
      final failure = await redeem(
        [http.Response(jsonEncode(offer), 202)],
        confirmOffer: (_) async => false,
      );

      expect(failure, IbercivisSignInFailure.newAccountDeclined);
      expect(sent, hasLength(1));
      expect(await ApiService().getToken(), isNull);
    });

    test('a refused acceptance signs nobody in', () async {
      final failure = await redeem(
        [
          http.Response(jsonEncode(offer), 202),
          http.Response(jsonEncode({'new_account_ticket': ['Incorrect value']}), 400),
        ],
        confirmOffer: (_) async => true,
      );

      expect(failure, IbercivisSignInFailure.failed);
      expect(await ApiService().getToken(), isNull);
    });
  });

  group('the step', () {
    Future<List<bool>> openDialog(WidgetTester tester) async {
      final answers = <bool>[];
      await tester.pumpWidget(anApp(
        (context) => Scaffold(
          body: TextButton(
            onPressed: () async => answers.add(await showIbercivisAccountOfferDialog(
              context,
              const IbercivisNewAccountOffer(ticket: 'one-answer', email: 'newcomer@openred.invalid'),
            )),
            child: const Text('sign in'),
          ),
        ),
      ));
      await tester.tap(find.text('sign in'));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('says what accepting does, and names no account to link', (tester) async {
      await openDialog(tester);

      expect(find.textContaining('you accept OpenRed\'s terms of service'), findsOneWidget);
      expect(find.textContaining(RegExp('link|already uses', caseSensitive: false)), findsNothing);
    });

    testWidgets('opens the terms and the privacy policy', (tester) async {
      final opened = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        },
      );
      await openDialog(tester);

      await tester.tap(find.text('Terms of service'));
      await tester.tap(find.text('Privacy policy'));
      await tester.pumpAndSettle();

      expect(opened, [
        'https://map.open-red.es/terms-of-service',
        'https://map.open-red.es/privacy-policy',
      ]);
    });

    testWidgets('shows the address of a page that does not open', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async => false,
      );
      await openDialog(tester);

      await tester.tap(find.text('Terms of service'));
      await tester.pumpAndSettle();

      expect(find.textContaining('https://map.open-red.es/terms-of-service'), findsOneWidget);
    });

    testWidgets('creates only on accept', (tester) async {
      final answers = await openDialog(tester);

      await tester.tap(find.text('Create my account'));
      await tester.pumpAndSettle();

      expect(answers, [true]);
    });

    testWidgets('leaving it creates nothing', (tester) async {
      final answers = await openDialog(tester);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(answers, [false]);
    });
  });

  testWidgets('declining is answered with a message that names no account to link', (tester) async {
    late String message;
    await tester.pumpWidget(anApp((context) {
      final bar = ibercivisSignInFailureSnackBar(
        AppLocalizations.of(context),
        IbercivisSignInFailure.newAccountDeclined,
        ibercivisAccountOnly: true,
      );
      message = (bar.content as Text).data!;
      return const SizedBox();
    }));

    expect(message, contains('No OpenRed account was created'));
    expect(message, isNot(contains('link')));
  });
}
