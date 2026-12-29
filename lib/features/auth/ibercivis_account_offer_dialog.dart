import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ibercivis_account.dart';
import '../../l10n/app_localizations.dart';

/// The web app's pages, which anybody opens without signing in.
final _termsOfService = Uri.parse('https://map.open-red.es/terms-of-service');
final _privacyPolicy = Uri.parse('https://map.open-red.es/privacy-policy');

/// Asks what [offer] asks: whether to link the OpenRed account that already
/// holds the address, or whether to create one when none does. True only on an
/// explicit accept: declining, or leaving the dialog any other way, links and
/// creates nothing.
///
/// The texts are the versions [ibercivisAccountLinkWording] and
/// [ibercivisNewAccountWording] name.
Future<bool> showIbercivisAccountOfferDialog(
  BuildContext context,
  IbercivisAccountOffer offer,
) async {
  final l10n = AppLocalizations.of(context);
  final (:title, :body, :terms, :declineNote, :accept, :decline) = switch (offer) {
    IbercivisAccountLinkOffer() => (
      title: l10n.ibercivisLinkTitle,
      body: l10n.ibercivisLinkBody(offer.email),
      terms: l10n.ibercivisLinkTerms,
      declineNote: l10n.ibercivisLinkDeclineNote,
      accept: l10n.ibercivisLinkAccept,
      decline: l10n.ibercivisLinkDecline,
    ),
    IbercivisNewAccountOffer() => (
      title: l10n.ibercivisNewAccountTitle,
      body: l10n.ibercivisNewAccountBody(offer.email),
      terms: l10n.ibercivisNewAccountTerms,
      declineNote: l10n.ibercivisNewAccountDeclineNote,
      accept: l10n.ibercivisNewAccountAccept,
      decline: l10n.ibercivisNewAccountDecline,
    ),
  };
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body),
            const SizedBox(height: 12),
            Text(terms),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => _open(context, _termsOfService),
                  child: Text(l10n.termsOfService),
                ),
                TextButton(
                  onPressed: () => _open(context, _privacyPolicy),
                  child: Text(l10n.privacyPolicy),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              declineNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(decline),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(accept),
        ),
      ],
    ),
  );
  return accepted ?? false;
}

Future<void> _open(BuildContext context, Uri page) async {
  var opened = false;
  try {
    opened = await launchUrl(page, mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('Could not open $page: $e');
  }
  if (opened || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(AppLocalizations.of(context).aboutOpenUrlFailed('$page'))),
  );
}
