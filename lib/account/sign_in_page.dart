import 'package:material_ui/material_ui.dart';

import 'account_service.dart';

enum SignInWay {
  google('Google'),
  facebook('Facebook');

  const SignInWay(this.label);
  final String label;
}

/// "Sign in to report": asked once after the terms, and again by whoever wants
/// to report without an account.
///
/// Everybody can look without one, so "Not now" is as large as the rest, and
/// is there in every state, also while waiting for the service.
class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.trouble, required this.onSignIn, required this.onNotNow});

  /// See [AccountService.trouble].
  final Future<AccountTrouble?> Function() trouble;

  /// Goes on in the browser.
  final ValueChanged<SignInWay> onSignIn;
  final VoidCallback onNotNow;

  static const notNow = 'Not now, view only';

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  /// The way that was pressed, while the service is asked whether it is there.
  SignInWay? _asking;

  /// The last one pressed, for "Try again".
  SignInWay _way = SignInWay.google;
  AccountTrouble? _trouble;

  Future<void> _go(SignInWay way) async {
    if (_asking != null) return;
    setState(() => _asking = _way = way);
    final trouble = await widget.trouble();
    if (!mounted) return;
    setState(() {
      _asking = null;
      _trouble = trouble;
    });
    if (trouble == null) widget.onSignIn(way);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), trouble = _trouble;
    final body = theme.textTheme.bodyLarge!.copyWith(height: 1.45);
    Widget narrow(Widget child) => Center(
      heightFactor: 1,
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child),
    );
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, size) => Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: narrow(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            'Sign in to report',
                            style: theme.textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (trouble == null)
                          Text(
                            'With an account you can report what you see and confirm what others report. '
                            'Without one you can view only: the map, warnings and directions all work.',
                            style: body,
                          )
                        else
                          AccountTroubleCard(trouble),
                      ],
                    ),
                  ),
                ),
              ),
              // Always in sight, however much there is to read. Only where the
              // letters are larger than the screen has room for, these scroll too.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.maxHeight * 0.6),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                  child: narrow(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (trouble == null)
                          for (final way in SignInWay.values)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _button(way, 'Continue with ${way.label}'),
                            )
                        else
                          Padding(padding: const EdgeInsets.only(bottom: 12), child: _button(_way, 'Try again')),
                        OutlinedButton(
                          onPressed: widget.onNotNow,
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                          child: const Text(SignInPage.notNow, textAlign: TextAlign.center),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(SignInWay way, String label) => FilledButton(
    onPressed: _asking == null ? () => _go(way) : null,
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
    child: Text(_asking == way ? 'One moment…' : label, textAlign: TextAlign.center),
  );
}

/// Why signing in doesn't work, what does, and what not to wait for.
class AccountTroubleCard extends StatelessWidget {
  const AccountTroubleCard(this.trouble, {super.key});
  final AccountTrouble trouble;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final body = theme.textTheme.bodyLarge!.copyWith(color: scheme.onSurface, height: 1.4);
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    switch (trouble) {
                      AccountTrouble.offlineMode => Icons.airplanemode_active_rounded,
                      AccountTrouble.noInternet => Icons.wifi_off_rounded,
                      AccountTrouble.down => Icons.cloud_off_rounded,
                      AccountTrouble.busy => Icons.groups_rounded,
                    },
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(trouble.title, style: theme.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(trouble.why, style: body),
              const SizedBox(height: 10),
              Text(AccountTrouble.meanwhile, style: body),
              const SizedBox(height: 10),
              Text(AccountTrouble.danger, style: body.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
