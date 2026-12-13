import 'package:flutter/material.dart';

import '../../ibercivis_account.dart';
import '../../l10n/app_localizations.dart';

/// Asks whether to link the OpenRed account that already holds the address to
/// the Ibercivis account just signed in with. True only on an explicit accept:
/// declining, or leaving the dialog any other way, links nothing.
///
/// The text is the version [ibercivisAccountLinkWording] names.
Future<bool> showIbercivisAccountLinkDialog(
  BuildContext context,
  IbercivisAccountLinkOffer offer,
) async {
  final l10n = AppLocalizations.of(context);
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.ibercivisLinkTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.ibercivisLinkBody(offer.email)),
            const SizedBox(height: 12),
            Text(l10n.ibercivisLinkTerms),
            const SizedBox(height: 12),
            Text(
              l10n.ibercivisLinkDeclineNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.ibercivisLinkDecline),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.ibercivisLinkAccept),
        ),
      ],
    ),
  );
  return accepted ?? false;
}
