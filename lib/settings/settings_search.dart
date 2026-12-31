/// Finding a setting by typing: what each part of the page can be found by,
/// and the field in the page's own bar, where it covers nothing.
library;

import 'package:material_ui/material_ui.dart';

/// One thing on the page, and the words it answers to.
class Setting {
  const Setting(this.child, {this.also = ''});

  final Widget child;

  /// What people call it who don't use our words for it, and the words of a
  /// [child] that is more than a tile.
  final String also;

  /// Its name and what it says about itself, where [child] is a tile.
  (String, String) get _said => switch (child) {
    ListTile(:final title, :final subtitle) => (_text(title), _text(subtitle)),
    SwitchListTile(:final title, :final subtitle) => (_text(title), _text(subtitle)),
    _ => ('', ''),
  };

  static String _text(Widget? widget) => widget is Text ? widget.data ?? '' : '';
}

/// A part of the page, under a heading of its own.
class SettingsSection {
  const SettingsSection(this.title, this.settings);

  final String title;
  final List<Setting> settings;

  SettingsSection? _only(bool Function(Setting) test) {
    final those = [
      for (final setting in settings)
        if (test(setting)) setting,
    ];
    return those.isEmpty ? null : SettingsSection(title, those);
  }
}

/// What a search found, in the order of the page.
class SettingsFound {
  SettingsFound._(this.named, this.mentioned);

  /// [query] in [sections]: every word of it starts a word of the setting, in
  /// any order. Null when nothing has been typed.
  static SettingsFound? of(String query, List<SettingsSection> sections) {
    final wanted = _words(query);
    if (wanted.isEmpty) return null;
    bool has(String text) {
      final words = _words(text);
      return wanted.every((w) => words.any((word) => word.startsWith(w)));
    }

    bool isNamed(SettingsSection section, Setting s) => has('${section.title} ${s._said.$1} ${s.also}');
    bool isMentioned(SettingsSection section, Setting s) =>
        !isNamed(section, s) && has('${section.title} ${s._said.$1} ${s.also} ${s._said.$2}');
    return SettingsFound._(
      [for (final section in sections) ?section._only((s) => isNamed(section, s))],
      [for (final section in sections) ?section._only((s) => isMentioned(section, s))],
    );
  }

  /// Those that are called so.
  final List<SettingsSection> named;

  /// Those that only say so in their small print.
  final List<SettingsSection> mentioned;

  int get count => [...named, ...mentioned].fold(0, (sum, section) => sum + section.settings.length);

  static List<String> _words(String text) => text
      .toLowerCase()
      .replaceAll(RegExp("['’]"), '')
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((word) => word.isNotEmpty)
      .toList();
}

/// The search field. It stands in the bar at the top, where it is always in
/// reach and never over anything.
class SettingsSearchField extends StatelessWidget {
  const SettingsSearchField({super.key, required this.controller, required this.focus});

  final TextEditingController controller;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    OutlineInputBorder edge(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width),
    );
    return TextField(
      controller: controller,
      focusNode: focus,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      style: Theme.of(context).textTheme.bodyLarge,
      decoration: InputDecoration(
        hintText: 'Search settings',
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        enabledBorder: edge(scheme.outline, 1),
        focusedBorder: edge(scheme.primary, 2),
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Clear the search',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    controller.clear();
                    focus.requestFocus();
                  },
                ),
        ),
      ),
    );
  }
}
