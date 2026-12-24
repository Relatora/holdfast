/// Ctrl K: one field that finds events, places and everything the app can
/// do.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/motion.dart';
import 'centre_look.dart';

/// Something to find, and what choosing it does.
class Finding {
  const Finding({required this.icon, required this.title, required this.detail, required this.run, this.words = ''});
  final IconData icon;
  final String title, detail;
  final VoidCallback run;

  /// What else it is found by.
  final String words;

  /// How well it fits [query], lower is better, or null when it doesn't.
  int? fits(String query) {
    final name = title.toLowerCase();
    if (name.startsWith(query)) return 0;
    if (name.contains(' $query')) return 1;
    // Every word somewhere, in any order.
    final all = '$name ${detail.toLowerCase()} ${words.toLowerCase()}';
    return query.split(RegExp(r'\s+')).every(all.contains) ? 2 : null;
  }
}

/// Opens it. What is chosen runs after it has closed.
Future<void> showPalette(
  BuildContext context, {
  required List<Finding> all,

  /// For whatever isn't among them.
  required Finding Function(String query) elsewhere,
}) async {
  final chosen = await showGeneralDialog<Finding>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close search',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: Motion.enabledNow(context) ? const Duration(milliseconds: 220) : Duration.zero,
    pageBuilder: (context, _, _) => _Palette(all: all, elsewhere: elsewhere),
    transitionBuilder: (context, animation, _, child) {
      final curve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.04), end: Offset.zero).animate(curve),
          child: child,
        ),
      );
    },
  );
  chosen?.run();
}

class _Palette extends StatefulWidget {
  const _Palette({required this.all, required this.elsewhere});
  final List<Finding> all;
  final Finding Function(String query) elsewhere;

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  static const _row = 58.0, _most = 8;
  final _scroll = ScrollController();
  late List<Finding> _found = _find('');
  int _on = 0;

  List<Finding> _find(String text) {
    final query = text.trim().toLowerCase();
    if (query.isEmpty) return widget.all.take(_most).toList();
    final fits = <(int, int, Finding)>[
      for (final (i, f) in widget.all.indexed)
        if (f.fits(query) case final how?) (how, i, f),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [...fits.take(_most - 1).map((f) => f.$3), widget.elsewhere(text.trim())];
  }

  void _move(int by) {
    setState(() => _on = (_on + by) % _found.length);
    // Keep it in sight in a low window.
    if (_scroll.hasClients) {
      final p = _scroll.position, top = _on * _row;
      if (top < p.pixels) _scroll.jumpTo(top);
      if (top + _row > p.pixels + p.viewportDimension) _scroll.jumpTo(top + _row - p.viewportDimension);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    void choose(Finding f) => Navigator.of(context).pop(f);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 72, 16, 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Material(
            color: look.slab,
            elevation: 24,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    autofocus: true,
                    style: TextStyle(fontSize: 20, color: look.ink),
                    decoration: InputDecoration(
                      hintText: 'Search events, places and actions',
                      hintStyle: TextStyle(fontSize: 20, color: look.soft),
                      prefixIcon: Icon(Icons.search_rounded, color: look.soft),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(vertical: 18),
                    ),
                    onChanged: (text) => setState(() {
                      _found = _find(text);
                      _on = 0;
                    }),
                    onSubmitted: (_) => choose(_found[_on]),
                  ),
                  Divider(height: 1, color: look.line),
                  Flexible(
                    child: ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      itemExtent: _row,
                      itemCount: _found.length,
                      itemBuilder: (context, i) {
                        final f = _found[i];
                        return MouseRegion(
                          onHover: (_) => _on == i ? null : setState(() => _on = i),
                          child: Material(
                            color: i == _on ? look.raise : Colors.transparent,
                            child: InkWell(
                              onTap: () => choose(f),
                              child: Semantics(
                                selected: i == _on,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 18),
                                  child: Row(
                                    children: [
                                      Icon(f.icon, size: 22, color: look.ink),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              f.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600,
                                                color: look.ink,
                                              ),
                                            ),
                                            if (f.detail.isNotEmpty)
                                              Text(
                                                f.detail,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 14, color: look.soft),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
