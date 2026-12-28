import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api_service.dart';
import '../../l10n/app_localizations.dart';

/// What a build too old for the server shows at launch. It has no way past it:
/// the only way on is to install a newer build.
class UpdateRequiredScreen extends StatelessWidget {
  const UpdateRequiredScreen({super.key, required this.update});

  final RequiredUpdate update;

  Future<void> _openDownloadPage(BuildContext context, Uri page) async {
    var opened = false;
    try {
      opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Could not open the download page: $e');
    }
    if (opened || !context.mounted) return;
    // The address, so that it can still be typed somewhere else.
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$page')));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The page only has the Android app. On an iPhone the update is in the App Store.
    final page = Theme.of(context).platform == TargetPlatform.android
        ? update.downloadPage
        : null;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.system_update, size: 64),
                const SizedBox(height: 24),
                Text(
                  l10n.updateRequiredTitle,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Text(l10n.updateRequiredBody, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Text(l10n.updateRequiredKeepTracks, textAlign: TextAlign.center),
                if (page != null) ...[
                  const SizedBox(height: 32),
                  Text(l10n.updateRequiredFromPage, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => _openDownloadPage(context, page),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(l10n.updateRequiredOpenPage),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
