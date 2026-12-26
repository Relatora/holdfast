import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../brand/holdfast_mark.dart';
import 'legal_text.dart';
import 'legal_view.dart';

/// What everybody has to know before they rely on Holdfast, and agree to:
/// the terms in five lines, and all of them one tap away, with no signal.
///
/// It lies over the whole app (see [IntroOverlay]) and has no way past it but
/// the button. A key or a tap beside it does nothing: agreeing is something
/// people do, not something that happens to them. Where not all five lines fit
/// the screen, the button first goes down to the rest: nobody agrees to what
/// they were never shown.
class TermsPage extends StatefulWidget {
  const TermsPage({super.key, required this.onAgree, this.again = false});

  final VoidCallback onAgree;

  /// Agreed to earlier terms: these are new.
  final bool again;

  static const heading = 'Before you rely on it';
  static const agree = 'I understand and agree', more = 'Read on';

  /// Each with what it comes down to, for who reads only that.
  static const points = [
    (
      Icons.emergency_rounded,
      'It is not an emergency service.',
      'In danger, call your local emergency number and do what officials say.',
    ),
    (
      Icons.rule_rounded,
      'It can be wrong.',
      'Reports, warnings, maps and directions can be mistaken, late or missing. No warning doesn’t mean no danger.',
    ),
    (
      Icons.visibility_rounded,
      'You decide.',
      'Look for yourself before you follow it. On the road, the law and the signs come first.',
    ),
    (
      Icons.campaign_rounded,
      'Only report what you see.',
      'A false report can hurt people. Never use Holdfast to harm anybody.',
    ),
    (
      Icons.handshake_rounded,
      'You use it at your own risk.',
      'As far as the law allows, those who make it aren’t liable for what comes of using or misusing it.',
    ),
  ];

  @override
  State<TermsPage> createState() => _TermsPageState();
}

class _TermsPageState extends State<TermsPage> {
  LegalDocument? _reading;
  final _scroll = ScrollController();

  /// Everything has been on the screen, once.
  bool _seen = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_look);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _look() {
    if (_seen || !mounted || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 8) setState(() => _seen = true);
  }

  void _press() {
    if (_reading != null) {
      setState(() => _reading = null);
    } else if (_seen) {
      widget.onAgree();
    } else {
      final at = _scroll.position;
      final to = math.min(at.pixels + at.viewportDimension * 0.8, at.maxScrollExtent);
      MediaQuery.disableAnimationsOf(context)
          ? _scroll.jumpTo(to)
          : _scroll.animateTo(to, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    }
  }

  static const _text = TextStyle(fontFamily: 'Barlow', fontSize: 17, height: 1.4, color: MarkColors.cage);
  static const _button = TextStyle(fontFamily: 'Barlow', fontSize: 17, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    final reading = _reading;
    // The size of the screen or of the letters may have changed.
    if (!_seen) WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    return Material(
      color: MarkColors.slate,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(child: reading == null ? _summary() : _document(reading)),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: FilledButton(
                  onPressed: _press,
                  style: FilledButton.styleFrom(
                    backgroundColor: MarkColors.beacon,
                    foregroundColor: MarkColors.slate,
                    minimumSize: const Size.fromHeight(56),
                    textStyle: _button,
                  ),
                  child: Text(reading != null ? 'Back' : (_seen ? TermsPage.agree : TermsPage.more), textAlign: TextAlign.center),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _title(String words) => Semantics(
    header: true,
    child: Text(
      words,
      style: const TextStyle(
        fontFamily: 'Barlow Condensed',
        fontSize: 38,
        height: 1.05,
        fontWeight: FontWeight.w700,
        color: MarkColors.cage,
      ),
    ),
  );

  Widget _document(LegalDocument document) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Align(alignment: AlignmentDirectional.centerStart, child: _title(document.title)),
          ),
        ),
      ),
      Expanded(
        child: LegalView(document, key: ValueKey(document), color: MarkColors.cage, linkColor: MarkColors.beacon),
      ),
    ],
  );

  Widget _summary() => Center(
    child: SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _title(TermsPage.heading),
            if (widget.again)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('The terms have changed since you agreed to them.', style: _text),
              ),
            for (final (icon, first, rest) in TermsPage.points)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 28, color: MarkColors.beacon),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: '$first ', style: const TextStyle(fontWeight: FontWeight.w700)),
                            TextSpan(text: rest),
                          ],
                        ),
                        style: _text,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              children: [
                for (final (document, label) in const [
                  (LegalDocument.terms, 'Read all the terms'),
                  (LegalDocument.privacy, 'What the app sends'),
                ])
                  TextButton(
                    onPressed: () => setState(() => _reading = document),
                    style: TextButton.styleFrom(
                      foregroundColor: MarkColors.beacon,
                      textStyle: _button.copyWith(decoration: TextDecoration.underline),
                      padding: const EdgeInsetsDirectional.only(end: 12),
                      minimumSize: const Size(0, 48),
                    ),
                    child: Text(label),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
