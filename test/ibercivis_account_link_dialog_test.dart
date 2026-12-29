import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_red/features/auth/ibercivis_account_offer_dialog.dart';
import 'package:open_red/ibercivis_account.dart';
import 'package:open_red/l10n/app_localizations.dart';

const offer = IbercivisAccountLinkOffer(
  linkTicket: 'one-answer',
  email: 'ana@example.org',
);

/// Opens the dialog from a button and keeps what it answered.
Future<List<bool>> openDialog(WidgetTester tester) async {
  final answers = <bool>[];
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              answers.add(await showIbercivisAccountOfferDialog(context, offer)),
          child: const Text('sign in'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('sign in'));
  await tester.pumpAndSettle();
  return answers;
}

void main() {
  testWidgets('names the account before linking it', (tester) async {
    await openDialog(tester);

    expect(find.textContaining('ana@example.org'), findsOneWidget);
    expect(find.textContaining('terms of service'), findsOneWidget);
  });

  testWidgets('links only on accept', (tester) async {
    final answers = await openDialog(tester);

    await tester.tap(find.text('Link my account'));
    await tester.pumpAndSettle();

    expect(answers, [true]);
  });

  testWidgets('declining does not link', (tester) async {
    final answers = await openDialog(tester);

    await tester.tap(find.text('No, thanks'));
    await tester.pumpAndSettle();

    expect(answers, [false]);
  });

  testWidgets('leaving the dialog does not link', (tester) async {
    final answers = await openDialog(tester);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(answers, [false]);
  });
}
