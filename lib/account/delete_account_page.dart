import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../platform/feel.dart';
import 'account_service.dart';
import 'sign_in_page.dart' show AccountTroubleCard;

/// What deleting an account does, and the way to it.
///
/// It happens in the browser, on a page of the sign-in service that also works
/// without the app (`accounts/src/index.js`), which has the full list of what stays.
class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({super.key, required this.service, this.openPage = _inBrowser});

  final AccountService service;
  final Future<bool> Function(Uri page) openPage;

  static Future<bool> _inBrowser(Uri page) => launchUrl(page, mode: LaunchMode.externalApplication);

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  final _scroll = ScrollController();
  bool _asking = false;
  AccountTrouble? _trouble;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    Feel.tap();
    setState(() => _asking = true);
    final trouble = await widget.service.trouble();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _trouble = trouble;
    });
    if (trouble != null) {
      // What is wrong stands at the top, and they may have read to the end.
      _scroll.jumpTo(0);
      return;
    }
    final page = widget.service.deletePage;
    final opened = await widget.openPage(page).catchError((_) => false);
    if (opened || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Couldn’t open the browser. The page is $page'),
        action: SnackBarAction(
          label: 'Copy',
          onPressed: () => Clipboard.setData(ClipboardData(text: '$page')),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), trouble = _trouble;
    Widget row(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 12),
      child: Semantics(header: true, child: Text(text, style: theme.textTheme.titleLarge)),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Delete your account')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    children: [
                      if (trouble != null) ...[AccountTroubleCard(trouble), const SizedBox(height: 12)],
                      heading('What is deleted'),
                      row(Icons.alternate_email_rounded, 'Your email address, and that you signed in with it.'),
                      row(Icons.devices_rounded, 'The names of your devices. None of them can renew its access.'),
                      heading('What stays'),
                      row(
                        Icons.campaign_rounded,
                        'What you reported, confirmed and measured, and problems you told us about. It goes by a number '
                        'that then leads to nobody. Reports leave the map when they run out, but the record of them '
                        'stays on the map server.',
                      ),
                      row(
                        Icons.undo_rounded,
                        'To take a report off the map before that, open it and take it back first. Afterwards you can’t.',
                      ),
                      row(Icons.map_rounded, 'Your maps, places and settings on this device. No account is needed for them.'),
                    ],
                  ),
                ),
                // Always in sight, however much there is to read.
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'You sign in once more in the browser. There you see the account and the full list before anything is deleted.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _asking ? null : _go,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                        child: Text(
                          _asking
                              ? 'One moment…'
                              : trouble == null
                              ? 'Continue in the browser'
                              : 'Try again',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
