import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'legal_text.dart';

/// One of the [LegalDocument]s, to be read. It scrolls by itself.
class LegalView extends StatefulWidget {
  const LegalView(this.document, {super.key, this.color, this.linkColor, this.controller});

  final LegalDocument document;

  /// Of the words and of the links; the theme's own when null.
  final Color? color, linkColor;
  final ScrollController? controller;

  @override
  State<LegalView> createState() => _LegalViewState();
}

class _LegalViewState extends State<LegalView> {
  List<LegalBlock>? _blocks;
  final _links = <Uri, TapGestureRecognizer>{};

  @override
  void initState() {
    super.initState();
    widget.document.read().then((blocks) {
      if (mounted) setState(() => _blocks = blocks);
    });
  }

  @override
  void dispose() {
    for (final link in _links.values) {
      link.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _follow(Uri link) => _links.putIfAbsent(
    link,
    () => TapGestureRecognizer()..onTap = () => launchUrl(link, mode: LaunchMode.externalApplication).ignore(),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = widget.color ?? theme.colorScheme.onSurface;
    final linkColor = widget.linkColor ?? theme.colorScheme.primary;
    final body = theme.textTheme.bodyLarge!.copyWith(color: color, height: 1.45);
    final heading = theme.textTheme.titleLarge!.copyWith(color: color, fontWeight: FontWeight.w700);

    Widget words(LegalBlock block, TextStyle style) => Text.rich(
      TextSpan(
        children: [
          for (final span in block.spans)
            TextSpan(
              text: span.text,
              recognizer: span.link == null ? null : _follow(span.link!),
              style: span.link != null
                  ? TextStyle(color: linkColor, decoration: TextDecoration.underline, decorationColor: linkColor)
                  : span.bold
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
        ],
      ),
      style: style,
    );

    return SingleChildScrollView(
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final block in _blocks ?? const <LegalBlock>[])
                switch (block.kind) {
                  LegalKind.heading => Padding(
                    padding: const EdgeInsets.only(top: 26, bottom: 2),
                    child: Semantics(header: true, child: words(block, heading)),
                  ),
                  LegalKind.paragraph => Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: words(block, body),
                  ),
                  LegalKind.point => Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(child: SizedBox(width: 20, child: Text('•', style: body))),
                        Expanded(child: words(block, body)),
                      ],
                    ),
                  ),
                },
            ],
          ),
        ),
      ),
    );
  }
}

/// The same as a screen of its own, from Settings.
class LegalScreen extends StatelessWidget {
  const LegalScreen(this.document, {super.key});
  final LegalDocument document;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(document == LegalDocument.privacy ? 'Privacy' : document.title)),
    body: SafeArea(top: false, child: LegalView(document)),
  );
}
