import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../map/hazard_marker.dart';
import '../net/network_gate.dart';
import '../platform/feel.dart';
import '../settings/app_settings.dart';
import '../theme/motion.dart';
import '../theme/night_filter.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_repository.dart';
import 'planned_time.dart';
import 'report_draft.dart';
import 'wind_service.dart';

/// Everything a report can say, edited in place on a [ReportDraft].
///
/// The order is category, type, what that type needs to know, how serious,
/// and a note. Grouping by category keeps the many hazard types from becoming a
/// wall of chips, and the details only appear for the types that need them.
///
/// The report sheet and the placing panel both show this form. It takes its
/// colours from the theme around it, so each can put it on its own ground.
class ReportForm extends StatefulWidget {
  const ReportForm({super.key, required this.draft, required this.onAddReading, this.chooseType = true});

  final ReportDraft draft;

  /// Offered for chemicals and radiation: a number is worth more than a
  /// sighting.
  final VoidCallback onAddReading;

  /// Whether to ask what it is, or leave that to whoever shows the form.
  final bool chooseType;

  @override
  State<ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends State<ReportForm> {
  bool _fetchingWind = false;

  /// Why there is no forecast, said beside the button that asked for it.
  String? _windProblem;

  ReportDraft get draft => widget.draft;

  Future<void> _pickTime() async {
    // On the app's own colours, whatever ground the form stands on.
    final root = Navigator.of(context, rootNavigator: true).context;
    final now = DateTime.now();
    final initial = draft.startsAt ?? now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: root,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      // Open-Meteo forecasts 16 days ahead; later than that, no wind.
      lastDate: now.add(const Duration(days: 16)),
      helpText: 'Planned for',
    );
    if (day == null || !root.mounted) return;
    final time = await showTimePicker(context: root, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null || !mounted) return;
    draft.plan(DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  /// The wind now, or for a planned release the forecast wind at that hour.
  /// In training it is the scenario's, never today's weather.
  Future<void> _useForecast() async {
    final repo = context.read<HazardRepository>();
    final gate = context.read<NetworkGate?>();
    final Wind? wind;
    if (repo.isSandbox) {
      wind = repo.sandboxWind;
    } else {
      setState(() => _fetchingWind = true);
      wind = await windFor(gate, draft.at, draft.startsAt);
      if (!mounted) return;
    }
    setState(() {
      _fetchingWind = false;
      _windProblem = wind != null
          ? null
          : repo.isSandbox
          ? 'This drill has no wind. Set one below if you want to try it.'
          : "Couldn't get the wind. Check the connection, or set it below.";
    });
    if (wind != null) draft.useWind(wind);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      final theme = Theme.of(context);
      final type = draft.type;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.chooseType) ..._typeInputs(context),
          // Details for the types that have them.
          if (type == HazardType.nuclearDetonation) ..._nuclearInputs(theme),
          if (type == HazardType.radiation) ..._radiationInputs(theme),
          if (type == HazardType.tsunami) ..._tsunamiInputs(theme),
          if (type == HazardType.emp) ..._empInputs(theme),
          if (type != null && type.spreadsWithWind) ...[
            const SizedBox(height: 12),
            _plannedInput(theme),
            ..._windInputs(theme),
          ],
          if (!const {null, HazardType.nuclearDetonation, HazardType.radiation, HazardType.noInternet}.contains(type)) ...[
            const SizedBox(height: 20),
            Text(type == HazardType.earthquake ? 'How strong was the shaking?' : 'How serious?', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            _OneOf(
              options: {for (final s in HazardSeverity.values) s: (s.label, null)},
              selected: draft.severity,
              onSelected: (s) => draft.update(() => draft.severity = s),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: draft.note,
            maxLength: 280,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'What do you see? (optional)', border: OutlineInputBorder()),
          ),
          if (draft.category == HazardCategory.chemical)
            Center(
              child: TextButton.icon(
                onPressed: widget.onAddReading,
                icon: const Icon(Icons.science_rounded),
                label: const Text('Measured something? Add a reading instead'),
              ),
            ),
        ],
      );
    },
  );

  /// What kind of thing, then which. Wraps rather than sideways scrollers:
  /// a mouse can't drag-scroll a row on desktop or web.
  List<Widget> _typeInputs(BuildContext context) {
    final animate = Motion.enabled(context);
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final category in HazardCategory.values)
            if (category != HazardCategory.other)
              ChoiceChip(
                avatar: Icon(category.icon, size: 18),
                label: Text(category.label),
                selected: draft.category == category,
                onSelected: (_) => draft.chooseCategory(category),
              ),
        ],
      ),
      const Divider(height: 24),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, t) in draft.category.types.indexed)
            _staggered(
              animate,
              i,
              ChoiceChip(
                key: ValueKey(t),
                avatar: Icon(t.icon, color: nightSafe(context, t.color), size: 18),
                label: Text(t.label),
                selected: draft.type == t,
                onSelected: (_) {
                  Feel.tick();
                  draft.chooseType(t);
                },
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _nuclearInputs(ThemeData theme) => [
    const SizedBox(height: 20),
    Text('Weapon size', style: theme.textTheme.titleSmall),
    const SizedBox(height: 4),
    Text('Pick the closest, or enter the yield if it has been announced.', style: theme.textTheme.bodySmall),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final preset in NuclearPreset.values)
          ChoiceChip(
            label: Text('${preset.label} · ${NuclearDetails(yieldKt: preset.yieldKt).yieldLabel}'),
            selected: draft.preset == preset,
            onSelected: (_) => draft.update(() => draft.preset = preset),
          ),
        ChoiceChip(
          avatar: const Icon(Icons.edit_rounded, size: 18),
          label: const Text('Enter yield'),
          selected: draft.preset == null,
          onSelected: (_) => draft.update(() => draft.preset = null),
        ),
      ],
    ),
    if (draft.preset == null) ...[
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: draft.yieldText,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => draft.update(() {}),
              decoration: InputDecoration(
                labelText: 'Yield',
                border: const OutlineInputBorder(),
                errorText: draft.yieldText.text.isNotEmpty && draft.yieldKt == null ? 'Enter a number above 0' : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          _OneOf(
            options: const {false: ('kt', null), true: ('Mt', null)},
            selected: draft.megatons,
            onSelected: (mt) => draft.update(() => draft.megatons = mt),
          ),
        ],
      ),
    ],
    const SizedBox(height: 12),
    _OneOf(
      options: {for (final b in BurstType.values) b: (b.label, null)},
      selected: draft.burst,
      onSelected: (b) => draft.update(() => draft.burst = b),
    ),
    const SizedBox(height: 4),
    Text(
      draft.burst == BurstType.air
          ? 'Exploded in the air: the widest blast damage, little local fallout.'
          : 'Exploded at ground level: a smaller blast, but heavy fallout downwind.',
      style: theme.textTheme.bodySmall,
    ),
  ];

  List<Widget> _empInputs(ThemeData theme) => [
    const SizedBox(height: 20),
    Text('How high was the burst?', style: theme.textTheme.titleSmall),
    const SizedBox(height: 4),
    Text('Only if the news or the authorities have said so.', style: theme.textTheme.bodySmall),
    const SizedBox(height: 8),
    _OneOf<BurstHeight?>(
      options: {
        null: ('Not known', null),
        for (final h in BurstHeight.values) h: (h.label, null),
      },
      selected: draft.empHeight,
      onSelected: (h) => draft.update(() => draft.empHeight = h),
    ),
    const SizedBox(height: 4),
    Text(switch (draft.empHeight) {
      null => 'Put the pin where the electronics failed.',
      final h => '${h.where}. Put the pin below it: it could reach ${EmpDetails(height: h).reachLabel} every way.',
    }, style: theme.textTheme.bodySmall),
  ];

  List<Widget> _tsunamiInputs(ThemeData theme) => [
    const SizedBox(height: 20),
    Text('Where is this?', style: theme.textTheme.titleSmall),
    const SizedBox(height: 8),
    _OneOf(
      options: const {
        true: ('Where it starts', Icons.waves_rounded),
        false: ('Where waves hit', Icons.beach_access_rounded),
      },
      selected: draft.tsunamiOrigin,
      onSelected: (starts) => draft.update(() => draft.tsunamiOrigin = starts),
    ),
    if (draft.tsunamiOrigin) ...[
      const SizedBox(height: 12),
      Text('How deep is the water there?', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Text('The deeper the water, the faster the wave: it sets the arrival rings.', style: theme.textTheme.bodySmall),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final depth in TsunamiDepth.values)
            ChoiceChip(
              label: Text('${depth.label} · ${depth.speedKmh.round()} km/h'),
              selected: draft.tsunamiDepth == depth,
              onSelected: (_) => draft.update(() => draft.tsunamiDepth = depth),
            ),
        ],
      ),
    ],
  ];

  List<Widget> _radiationInputs(ThemeData theme) => [
    const SizedBox(height: 20),
    Text('How high is it?', style: theme.textTheme.titleSmall),
    const SizedBox(height: 8),
    for (final level in RadiationLevel.values)
      Card(
        margin: const EdgeInsets.only(bottom: 6),
        color: draft.radiation == level ? nightSafe(context, level.color).withValues(alpha: 0.2) : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: draft.radiation == level ? nightSafe(context, level.color) : Colors.transparent, width: 2),
        ),
        child: ListTile(
          dense: true,
          leading: CircleAvatar(radius: 10, backgroundColor: nightSafe(context, level.color)),
          title: Text('${level.label} · ${level.range}'),
          subtitle: Text(level.advice),
          onTap: () => draft.update(() {
            draft.radiation = level;
            draft.reading.clear();
          }),
        ),
      ),
    const SizedBox(height: 4),
    TextField(
      controller: draft.reading,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(
        labelText: 'Meter reading in µSv/h (optional)',
        helperText: 'If you have a meter, the level is set from it.',
        border: OutlineInputBorder(),
      ),
      onChanged: (text) {
        final value = double.tryParse(text.trim().replaceAll(',', '.'));
        if (value != null && value >= 0) draft.update(() => draft.radiation = RadiationLevel.forReading(value));
      },
    ),
  ];

  /// "Happening now", or the time of a planned release.
  Widget _plannedInput(ThemeData theme) {
    final startsAt = draft.startsAt;
    return Row(
      children: [
        const Icon(Icons.schedule_rounded, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            startsAt == null ? 'Happening now' : 'Planned: ${formatPlanned(startsAt)}',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: 8),
        // As wide as its words, unless they are too large to share the row.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
          child: TextButton(onPressed: _pickTime, child: Text(startsAt == null ? "It's planned…" : 'Change')),
        ),
        if (startsAt != null)
          IconButton(
            tooltip: 'Happening now instead',
            onPressed: () => draft.plan(null),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }

  List<Widget> _windInputs(ThemeData theme) {
    final wind = Wind(fromDegrees: draft.windFrom, speedKmh: draft.windKmh);
    return [
      const SizedBox(height: 12),
      FeltSwitchTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Add the wind'),
        subtitle: const Text('Shows where smoke, gas, dust, ash or fallout is likely to drift.'),
        value: draft.withWind,
        onChanged: (v) => draft.switchWind(v),
      ),
      if (draft.withWind) ...[
        // Hidden in offline mode: the wind can still be set by hand below.
        if (context.watch<AppSettings>().fetchWind && (context.watch<NetworkGate?>()?.online ?? true))
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _fetchingWind ? null : _useForecast,
              icon: _fetchingWind
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_download_outlined),
              label: Text(switch ((draft.startsAt != null, draft.windSource == WindSource.forecast)) {
                (true, true) => 'Forecast wind at ${formatClock(draft.startsAt!)} filled in',
                (true, false) => 'Use forecast wind at ${formatClock(draft.startsAt!)}',
                (false, true) => 'Current wind filled in',
                (false, false) => 'Use current wind',
              }),
            ),
          ),
        if (_windProblem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(liveRegion: true, child: Text(problem, style: theme.textTheme.bodySmall)),
          ),
        const SizedBox(height: 8),
        Text('Blowing from', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, label) in const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'].indexed)
              ChoiceChip(
                label: Text(label),
                selected: wind.fromCompass == label,
                onSelected: (_) => draft.turnWind(from: i * 45.0),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text('Strength: ${wind.strength}, ${wind.speedKmh.round()} km/h', style: theme.textTheme.labelLarge),
        Slider(
          value: draft.windKmh,
          max: 100,
          divisions: 20,
          label: '${draft.windKmh.round()} km/h',
          onChanged: (v) {
            Feel.tick();
            draft.turnWind(kmh: v);
          },
        ),
      ],
    ];
  }
}

/// Pops the hazard-type chips in one after another (skipped in reduced motion).
Widget _staggered(bool animate, int index, Widget child) =>
    animate ? child.animate(delay: (25 * index).ms).fadeIn(duration: 200.ms).scaleXY(begin: 0.9, end: 1) : child;

/// One of a few answers. Side by side in one control as long as they fit,
/// and as chips that wrap once the text is too large for that.
class _OneOf<T> extends StatelessWidget {
  const _OneOf({required this.options, required this.selected, required this.onSelected});

  final Map<T, (String, IconData?)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(14) > 18) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final MapEntry(key: value, value: (label, _)) in options.entries)
            ChoiceChip(label: Text(label), selected: value == selected, onSelected: (_) => onSelected(value)),
        ],
      );
    }
    return SegmentedButton<T>(
      // The filled segment says which; a tick would push its word onto two
      // lines on a phone.
      showSelectedIcon: false,
      segments: [
        for (final MapEntry(key: value, value: (label, icon)) in options.entries)
          ButtonSegment(value: value, label: Text(label), icon: icon == null ? null : Icon(icon)),
      ],
      selected: {selected},
      onSelectionChanged: (s) => onSelected(s.first),
    );
  }
}
