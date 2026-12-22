import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../contamination/sample_sheet.dart';
import '../map/hazard_marker.dart';
import '../net/network_gate.dart';
import '../pois/known_airports.dart';
import '../pois/poi.dart' show distanceMeters;
import '../reputation/achievement_badge.dart';
import '../reputation/achievements.dart';
import '../settings/app_settings.dart';
import '../theme/motion.dart';
import '../training/training_hooks.dart';
import 'effects/nuclear_view.dart';
import 'aviation_impact.dart';
import 'effects/spread.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_engine.dart';
import 'hazard_repository.dart';
import 'wind_service.dart';

/// Bottom sheet for reporting a hazard at a map position.
///
/// The flow is category → type → (type-specific details) → severity →
/// note. Grouping by category keeps 16 hazard types from becoming a wall of
/// chips, and the details only appear for the types that need them.
///
/// [initialType] and [initialWind] come from the placement flow, which has
/// already chosen what and where; a tsunami placed that way is at its
/// origin out at sea ([tsunamiAtOrigin]).
///
/// Completes with the type that was reported, which can differ from
/// [initialType], or null when the sheet was closed without reporting.
Future<HazardType?> showReportHazardSheet(
  BuildContext context, {
  required double latitude,
  required double longitude,
  HazardType? initialType,
  Wind? initialWind,
  bool tsunamiAtOrigin = false,
}) {
  return showModalBottomSheet<HazardType>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReportHazardSheet(
      latitude: latitude,
      longitude: longitude,
      initialType: initialType,
      initialWind: initialWind,
      tsunamiAtOrigin: tsunamiAtOrigin,
      // Opened from the caller's context: this sheet is gone by then.
      onAddReading: () => showAddSampleSheet(context, latitude: latitude, longitude: longitude),
    ),
  );
}

class _ReportHazardSheet extends StatefulWidget {
  const _ReportHazardSheet({
    required this.latitude,
    required this.longitude,
    required this.onAddReading,
    this.initialType,
    this.initialWind,
    this.tsunamiAtOrigin = false,
  });

  final double latitude;
  final double longitude;
  final HazardType? initialType;
  final Wind? initialWind;
  final bool tsunamiAtOrigin;

  /// Switches to the "Add a reading" sheet, for someone with a number
  /// rather than a sighting.
  final VoidCallback onAddReading;

  @override
  State<_ReportHazardSheet> createState() => _ReportHazardSheetState();
}

class _ReportHazardSheetState extends State<_ReportHazardSheet> {
  HazardCategory _category = HazardCategory.fire;
  HazardType? _type;
  HazardSeverity _severity = HazardSeverity.moderate;
  final _details = TextEditingController();
  bool _sending = false;

  // Nuclear detonation.
  NuclearPreset? _preset = NuclearPreset.hiroshima;
  final _yield = TextEditingController();
  bool _megatons = false;
  BurstType _burst = BurstType.air;

  // Radiation.
  RadiationLevel _radiation = RadiationLevel.elevated;
  final _reading = TextEditingController();

  // Wind (optional, for hazards that drift).
  bool _withWind = false;
  double _windFrom = 270;
  double _windKmh = 15;
  WindSource _windSource = WindSource.manual;
  bool _fetchingWind = false;

  /// When a planned release happens (a controlled detonation or burn); null
  /// for something happening now.
  DateTime? _startsAt;

  // Tsunami: reported where the wave starts (with the depth its speed
  // depends on, for arrival rings) or where waves are hitting.
  late bool _tsunamiOrigin = widget.tsunamiAtOrigin;
  TsunamiDepth _tsunamiDepth = TsunamiDepth.deepOcean;

  @override
  void initState() {
    super.initState();
    if (widget.initialType case final type?) {
      _category = type.category;
      _type = type;
    }
    if (widget.initialWind case final wind?) {
      _withWind = true;
      _windFrom = wind.fromDegrees;
      _windKmh = wind.speedKmh.clamp(0, 100).toDouble();
      _windSource = wind.source;
    }
  }

  Future<void> _pickStartsAt() async {
    final now = DateTime.now();
    final initial = _startsAt ?? now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      // Open-Meteo forecasts 16 days ahead; later than that, no wind.
      lastDate: now.add(const Duration(days: 16)),
      helpText: 'Planned for',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null || !mounted) return;
    setState(() {
      _startsAt = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      // A wind fetched for "now" no longer applies.
      if (_windSource == WindSource.forecast) _windSource = WindSource.manual;
    });
  }

  /// In training the wind is the scenario's, never today's weather.
  void _useScenarioWind(Wind? wind) {
    if (wind == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This drill has no wind. Enter one by hand if you want to try it.')),
      );
      return;
    }
    setState(() {
      _windFrom = wind.fromDegrees;
      _windKmh = wind.speedKmh.clamp(0, 100).toDouble();
      _windSource = wind.source;
    });
  }

  /// The wind now, or for a planned release the forecast wind at that hour.
  Future<void> _useCurrentWind() async {
    final repo = context.read<HazardRepository>();
    if (repo.isSandbox) {
      _useScenarioWind(repo.sandboxWind);
      return;
    }
    setState(() => _fetchingWind = true);
    final gate = context.read<NetworkGate?>();
    final service = WindService(client: gate == null ? null : GatedClient(gate));
    final startsAt = _startsAt;
    final wind = startsAt != null && startsAt.isAfter(DateTime.now())
        ? await service.forecastAt(widget.latitude, widget.longitude, startsAt)
        : await service.current(widget.latitude, widget.longitude);
    if (!mounted) return;
    setState(() {
      _fetchingWind = false;
      if (wind != null) {
        _windFrom = wind.fromDegrees;
        _windKmh = wind.speedKmh.clamp(0, 100).toDouble();
        _windSource = WindSource.forecast;
      }
    });
    if (wind == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't get the wind (no connection?). Enter it by hand.")),
      );
    }
  }

  @override
  void dispose() {
    _details.dispose();
    _yield.dispose();
    _reading.dispose();
    super.dispose();
  }

  /// The yield in kt from the preset or the typed number, or null if the
  /// typed number isn't valid.
  double? get _yieldKt {
    if (_preset != null) return _preset!.yieldKt;
    final typed = double.tryParse(_yield.text.trim().replaceAll(',', '.'));
    if (typed == null || typed <= 0) return null;
    return _megatons ? typed * 1000 : typed;
  }

  bool get _ready => _type != null && (_type != HazardType.nuclearDetonation || _yieldKt != null);

  Map<String, Object?> _buildDetails(HazardType type) => hazardDetails(
        wind: type.spreadsWithWind && _withWind
            ? Wind(fromDegrees: _windFrom, speedKmh: _windKmh, source: _windSource)
            : null,
        radiation: type == HazardType.radiation
            ? RadiationDetails(level: _radiation, reading: double.tryParse(_reading.text.trim().replaceAll(',', '.')))
            : null,
        nuclear: type == HazardType.nuclearDetonation
            ? NuclearDetails(yieldKt: _yieldKt!, preset: _preset, burst: _burst)
            : null,
        startsAt: type.spreadsWithWind ? _startsAt : null,
        tsunami: type == HazardType.tsunami && _tsunamiOrigin ? TsunamiDetails(depth: _tsunamiDepth) : null,
      );

  /// Severity the report carries: chosen by the reporter, except where the
  /// details already say how bad it is.
  HazardSeverity _severityFor(HazardType type) => switch (type) {
        HazardType.nuclearDetonation => HazardSeverity.extreme,
        HazardType.radiation => _radiation.severity,
        _ => _severity,
      };

  Future<void> _submit() async {
    final type = _type;
    if (type == null || !_ready) return;
    setState(() => _sending = true);
    await context.read<HazardRepository>().report(
          type: type,
          severity: _severityFor(type),
          latitude: widget.latitude,
          longitude: widget.longitude,
          description: _details.text,
          details: _buildDetails(type),
        );
    await HapticFeedback.mediumImpact();
    if (!mounted) return;
    final practice = context.read<HazardRepository>().isSandbox;
    Navigator.pop(context, type);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(practice
            ? 'Practice report added. It stays in this training run.'
            : 'Reported. It will show for everyone once others nearby confirm it.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final animate = Motion.enabled(context);
    final type = _type;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Report a hazard', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'At ${widget.latitude.toStringAsFixed(5)}, ${widget.longitude.toStringAsFixed(5)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            // Step 1: what kind of thing. A wrap rather than a sideways
            // scroller: a mouse can't drag-scroll a row on desktop or web.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in HazardCategory.values)
                  if (category != HazardCategory.other)
                    ChoiceChip(
                      avatar: Icon(category.icon, size: 18),
                      label: Text(category.label),
                      selected: _category == category,
                      onSelected: (_) => setState(() {
                        _category = category;
                        if (_type?.category != category) _type = null;
                      }),
                    ),
              ],
            ),
            const Divider(height: 24),
            const SizedBox(height: 12),
            // Step 2: which hazard.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, t) in _category.types.indexed)
                  _staggered(
                    animate,
                    i,
                    ChoiceChip(
                      key: ValueKey(t),
                      avatar: Icon(t.icon, color: t.color, size: 18),
                      label: Text(t.label),
                      selected: _type == t,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() => _type = t);
                      },
                    ),
                  ),
              ],
            ),
            // Step 3: details for the types that have them.
            if (type == HazardType.nuclearDetonation) ..._nuclearInputs(theme),
            if (type == HazardType.radiation) ..._radiationInputs(theme),
            if (type == HazardType.tsunami) ..._tsunamiInputs(theme),
            if (type != null && type.spreadsWithWind) ...[
              const SizedBox(height: 12),
              _plannedInput(theme),
              ..._windInputs(theme),
            ],
            if (type != null && type != HazardType.nuclearDetonation && type != HazardType.radiation) ...[
              const SizedBox(height: 20),
              Text('How serious?', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<HazardSeverity>(
                segments: [for (final s in HazardSeverity.values) ButtonSegment(value: s, label: Text(s.label))],
                selected: {_severity},
                onSelectionChanged: (s) => setState(() => _severity = s.first),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _details,
              maxLength: 280,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'What do you see? (optional)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: !_ready || _sending ? null : _submit,
                icon: const Icon(Icons.campaign_rounded),
                label: Text(type == null ? 'Choose a hazard type' : 'Report ${type.label.toLowerCase()}'),
              ),
            ),
            if (_category == HazardCategory.chemical)
              Center(
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onAddReading();
                  },
                  icon: const Icon(Icons.science_rounded),
                  label: const Text('Measured something? Add a reading instead'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _nuclearInputs(ThemeData theme) => [
        const SizedBox(height: 20),
        Text('Weapon size', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Pick the closest, or enter the yield if it has been announced.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in NuclearPreset.values)
              ChoiceChip(
                label: Text('${preset.label} · ${NuclearDetails(yieldKt: preset.yieldKt).yieldLabel}'),
                selected: _preset == preset,
                onSelected: (_) => setState(() => _preset = preset),
              ),
            ChoiceChip(
              avatar: const Icon(Icons.edit_rounded, size: 18),
              label: const Text('Enter yield'),
              selected: _preset == null,
              onSelected: (_) => setState(() => _preset = null),
            ),
          ],
        ),
        if (_preset == null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _yield,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Yield',
                    border: const OutlineInputBorder(),
                    errorText: _yield.text.isNotEmpty && _yieldKt == null ? 'Enter a number above 0' : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<bool>(
                segments: const [ButtonSegment(value: false, label: Text('kt')), ButtonSegment(value: true, label: Text('Mt'))],
                selected: {_megatons},
                onSelectionChanged: (s) => setState(() => _megatons = s.first),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        SegmentedButton<BurstType>(
          segments: [for (final b in BurstType.values) ButtonSegment(value: b, label: Text(b.label))],
          selected: {_burst},
          onSelectionChanged: (s) => setState(() => _burst = s.first),
        ),
        const SizedBox(height: 4),
        Text(
          _burst == BurstType.air
              ? 'Exploded in the air: the widest blast damage, little local fallout.'
              : 'Exploded at ground level: a smaller blast, but heavy fallout downwind.',
          style: theme.textTheme.bodySmall,
        ),
      ];

  List<Widget> _tsunamiInputs(ThemeData theme) => [
        const SizedBox(height: 20),
        Text('Where is this?', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Where it starts'), icon: Icon(Icons.waves_rounded)),
            ButtonSegment(value: false, label: Text('Where waves hit'), icon: Icon(Icons.beach_access_rounded)),
          ],
          selected: {_tsunamiOrigin},
          onSelectionChanged: (s) => setState(() => _tsunamiOrigin = s.first),
        ),
        if (_tsunamiOrigin) ...[
          const SizedBox(height: 12),
          Text('How deep is the water there?', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'The deeper the water, the faster the wave: it sets the arrival rings.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final depth in TsunamiDepth.values)
                ChoiceChip(
                  label: Text('${depth.label} · ${depth.speedKmh.round()} km/h'),
                  selected: _tsunamiDepth == depth,
                  onSelected: (_) => setState(() => _tsunamiDepth = depth),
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
            color: _radiation == level ? level.color.withValues(alpha: 0.2) : null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: _radiation == level ? level.color : Colors.transparent, width: 2),
            ),
            child: ListTile(
              dense: true,
              leading: CircleAvatar(radius: 10, backgroundColor: level.color),
              title: Text('${level.label} · ${level.range}'),
              subtitle: Text(level.advice),
              onTap: () => setState(() {
                _radiation = level;
                _reading.clear();
              }),
            ),
          ),
        const SizedBox(height: 4),
        TextField(
          controller: _reading,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Meter reading in µSv/h (optional)',
            helperText: 'If you have a meter, the level is set from it.',
            border: OutlineInputBorder(),
          ),
          onChanged: (text) {
            final value = double.tryParse(text.trim().replaceAll(',', '.'));
            if (value != null && value >= 0) setState(() => _radiation = RadiationLevel.forReading(value));
          },
        ),
      ];

  /// "Happening now", or the time of a planned release.
  Widget _plannedInput(ThemeData theme) {
    final startsAt = _startsAt;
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
        TextButton(
          onPressed: _pickStartsAt,
          child: Text(startsAt == null ? "It's planned…" : 'Change'),
        ),
        if (startsAt != null)
          IconButton(
            tooltip: 'Happening now instead',
            onPressed: () => setState(() => _startsAt = null),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }

  List<Widget> _windInputs(ThemeData theme) {
    final wind = Wind(fromDegrees: _windFrom, speedKmh: _windKmh);
    return [
      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Add the wind'),
        subtitle: const Text('Shows where smoke, gas, dust, ash or fallout is likely to drift.'),
        value: _withWind,
        onChanged: (v) => setState(() => _withWind = v),
      ),
      if (_withWind) ...[
        // Hidden in offline mode: the wind can still be set by hand below.
        if (context.watch<AppSettings>().fetchWind && (context.watch<NetworkGate?>()?.online ?? true))
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _fetchingWind ? null : _useCurrentWind,
              icon: _fetchingWind
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_download_outlined),
              label: Text(switch ((_startsAt != null, _windSource == WindSource.forecast)) {
                (true, true) => 'Forecast wind at ${formatClock(_startsAt!)} filled in',
                (true, false) => 'Use forecast wind at ${formatClock(_startsAt!)}',
                (false, true) => 'Current wind filled in',
                (false, false) => 'Use current wind',
              }),
            ),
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
                onSelected: (_) => setState(() {
                  _windFrom = i * 45.0;
                  _windSource = WindSource.manual;
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text('Strength: ${wind.strength}, ${wind.speedKmh.round()} km/h', style: theme.textTheme.labelLarge),
        Slider(
          value: _windKmh,
          max: 100,
          divisions: 20,
          label: '${_windKmh.round()} km/h',
          onChanged: (v) => setState(() {
            _windKmh = v;
            _windSource = WindSource.manual;
          }),
        ),
      ],
    ];
  }
}

/// Pops the hazard-type chips in one after another (skipped in reduced motion).
Widget _staggered(bool animate, int index, Widget child) => animate
    ? child.animate(delay: (25 * index).ms).fadeIn(duration: 200.ms).scaleXY(begin: 0.9, end: 1)
    : child;

/// The type-specific facts a report carries, as rows for the details sheet.
List<Widget> _detailRows(Hazard hazard, ThemeData theme) {
  final nuclear = hazard.nuclear, radiation = hazard.radiation, wind = hazard.wind;
  final startsAt = hazard.startsAt;
  final planned = hazard.plannedAt(DateTime.now());
  return [
    if (startsAt != null)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(planned ? Icons.schedule_rounded : Icons.history_rounded),
        title: Text(planned ? 'Planned: ${formatPlanned(startsAt)}' : 'Planned for ${formatPlanned(startsAt)}'),
        subtitle: Text(planned
            ? 'The plume shows where it would drift at that time.'
            : 'That time has passed. Confirm or clear this report if you know whether it happened.'),
      ),
    if (nuclear != null)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.brightness_7_rounded),
        title: Text('${nuclear.yieldLabel} ${nuclear.burst.label.toLowerCase()}'),
        subtitle: Text(nuclear.preset?.label ?? 'Yield entered by the reporter'),
      ),
    if (radiation != null)
      Card(
        margin: const EdgeInsets.only(top: 10),
        color: radiation.level.color.withValues(alpha: 0.18),
        child: ListTile(
          leading: CircleAvatar(radius: 12, backgroundColor: radiation.level.color),
          title: Text('${radiation.level.label} radiation · '
              '${radiation.reading != null ? '${radiation.reading} µSv/h measured' : radiation.level.range}'),
          subtitle: Text(radiation.level.advice),
        ),
      ),
    if (spreadPlumes(hazard) case final plumes when plumes.isNotEmpty)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.blur_on_rounded),
        title: Text('Likely spread: ${[
          for (final p in plumes) '${p.hours.round()} h → ${(p.lengthMeters / 1000).toStringAsFixed(p.lengthMeters < 10000 ? 1 : 0)} km'
        ].join(', ')}'),
        subtitle: Text(hazard.type == HazardType.leadDust
            ? 'Dust settles along this path. Soil and surfaces may stay contaminated; '
                'test before children play outside. An estimate: terrain and weather change it.'
            : 'Downwind, widening as it goes. An estimate: terrain and weather change it.'),
      ),
    if (hazard.type == HazardType.leadDust) const _LeadGuidance(),
    if (hazard.tsunami case final tsunami?)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.waves_rounded),
        title: Text('The first wave travels about ${tsunami.depth.speedKmh.round()} km/h'),
        subtitle: Text(
          'Over ${tsunami.depth.label.toLowerCase()}. The rings show where it could be after '
          '${TsunamiDetails.ringMinutes.join(', ')} minutes. A rough guide: waves slow and grow near shore.',
        ),
      ),
    if (hazard.type == HazardType.volcanicEruption)
      const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.volcano_rounded),
        title: Text('Stay out of the 10 km danger zone'),
        subtitle: Text('Falling rock and pyroclastic flows (fast avalanches of hot gas and ash) kill near the vent. '
            'Downwind, ash: stay indoors, wear a mask or wet cloth, and keep ash out of engines and water.'),
      ),
    if (hazard.type == HazardType.tsunami)
      const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.landscape_rounded),
        title: Text('Move to high ground or inland now'),
        subtitle: Text('Tsunamis come in several waves over hours. Stay away from the coast until officials give the all-clear.'),
      ),
    if (hazard.type == HazardType.lava)
      const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.landscape_rounded),
        title: Text('Lava follows valleys and low ground'),
        subtitle: Text('Keep to higher ground and away from its downhill path. Gases near it can be deadly.'),
      ),
    if (wind != null)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Transform.rotate(
          // The arrow points where the wind carries things.
          angle: wind.towardDegrees * 3.14159265 / 180,
          child: const Icon(Icons.navigation_rounded),
        ),
        title: Text('Wind ${wind.strength}, ${wind.summary}'),
        subtitle: Text(switch ((wind.source, startsAt)) {
          (WindSource.forecast, final DateTime at) => 'Forecast wind at ${formatClock(at)}',
          (WindSource.forecast, null) => 'From a weather forecast',
          (WindSource.manual, _) => 'Reported by hand',
        }),
      ),
  ];
}

/// "Wed 09:00" within the coming week, "Wed 3 Dec 09:00" otherwise; local time.
String formatPlanned(DateTime at) {
  final local = at.toLocal();
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final soon = local.difference(DateTime.now()).abs() < const Duration(days: 6);
  final day = days[local.weekday - 1];
  return soon ? '$day ${formatClock(local)}' : '$day ${local.day} ${months[local.month - 1]} ${formatClock(local)}';
}

/// "09:00", local time.
String formatClock(DateTime at) {
  final local = at.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

/// What to do about lead dust, after the U.S. Army's public advice for the
/// 2026 Iowa Army Ammunition Plant lead azide detonation and the EPA's lead
/// guidance. Lead harms slowly: the advice is about not breathing in or
/// swallowing the dust, above all for small children.
class _LeadGuidance extends StatelessWidget {
  const _LeadGuidance();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget item(IconData icon, String title, String body) => ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(icon),
          title: Text(title, style: theme.textTheme.titleSmall),
          subtitle: Text(body),
        );
    return Card(
      margin: const EdgeInsets.only(top: 10),
      color: HazardType.leadDust.color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            item(Icons.child_care_rounded, 'Most at risk',
                'Children under 6, pregnant women and people with chronic illness. Protect them first.'),
            item(Icons.home_rounded, 'Shelter in place',
                'Close windows and doors. Set heating or air conditioning to recirculate and turn off exhaust '
                    'fans. Cover animal feed and water.'),
            item(Icons.cleaning_services_rounded, 'Afterwards',
                'Wet-wipe and mop surfaces children touch. Never sweep or dry-dust: it lifts the dust again. '
                    'Wash hands, toys and garden produce.'),
            item(Icons.science_rounded, 'Get tested',
                'Have soil tested before children play on it or you grow food there. A blood lead test shows '
                    'exposure from about the past month.'),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet showing a hazard's status, time left and vote buttons.
Future<void> showHazardDetailsSheet(BuildContext context, String hazardId) {
  if (context.read<HazardRepository>().byId(hazardId) case final hazard?) {
    TrainingHooks.report(OpenedHazard(hazard.type));
  }
  return showModalBottomSheet<void>(
    context: context,
    // Scroll-controlled: a nuclear report's ring legend runs long.
    isScrollControlled: true,
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      child: SingleChildScrollView(child: _HazardDetailsSheet(hazardId: hazardId)),
    ),
  );
}

class _HazardDetailsSheet extends StatelessWidget {
  const _HazardDetailsSheet({required this.hazardId});

  final String hazardId;

  static String _ago(Duration d) {
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  static String _left(Duration d) {
    if (d.inHours < 1) return '${d.inMinutes} min';
    if (d.inDays < 1) return '${d.inHours} h ${d.inMinutes % 60} min';
    return '${d.inDays} d ${d.inHours % 24} h';
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<HazardRepository>();
    final hazard = repo.byId(hazardId);
    if (hazard == null) return const SizedBox(height: 120);
    final assessment = repo.assess(hazard);
    final theme = Theme.of(context);
    final mine = hazard.reportedBy == repo.deviceId;
    final myVote = repo.myVote(hazard);

    final (statusLabel, statusIcon) = switch (assessment.status) {
      HazardStatus.unverified => ('Unverified: needs confirmation', Icons.hourglass_top_rounded),
      HazardStatus.verified => (hazard.official ? 'Official source' : 'Verified by people nearby', Icons.verified_rounded),
      HazardStatus.disputed => ('Disputed: someone says it is gone', Icons.help_outline_rounded),
      HazardStatus.cleared => ('Cleared', Icons.check_circle_outline_rounded),
      HazardStatus.expired => ('Expired', Icons.history_rounded),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: hazard.type.color,
                child: Icon(hazard.type.icon, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hazard.type.label, style: theme.textTheme.titleLarge),
                    Text('${hazard.severity.label} severity · reported ${_ago(repo.now.difference(hazard.reportedAt))}'),
                  ],
                ),
              ),
            ],
          ),
          if (hazard.description.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('"${hazard.description}"', style: theme.textTheme.bodyLarge),
          ],
          if (hazard.source case final source?) _SourceRow(source: source),
          ..._detailRows(hazard, theme),
          if (hazard.nuclear case final nuclear?) NuclearEffectsPanel(hazard: hazard, details: nuclear),
          _AffectedAirports(hazard: hazard),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(statusIcon),
            title: Text(statusLabel),
            subtitle: Text(
              '${assessment.confirmWeight.toStringAsFixed(1)} confirmations · '
              '${assessment.clearWeight.toStringAsFixed(1)} "gone" votes · '
              'expires in ${_left(assessment.remaining(repo.now))} unless confirmed',
            ),
          ),
          // Linear timer showing how much of the lifetime is left.
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: assessment.remaining(repo.now).inSeconds / hazard.type.lifetime.inSeconds,
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 20),
          _ReporterRow(hazard: hazard, mine: mine),
          if (mine)
            const Text('You reported this. Others nearby need to confirm it.')
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      repo.vote(hazard.id, VoteKind.confirm);
                    },
                    icon: Icon(myVote == VoteKind.confirm ? Icons.check_circle_rounded : Icons.visibility_rounded),
                    label: const Text('Still there'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      repo.vote(hazard.id, VoteKind.clear);
                    },
                    icon: Icon(myVote == VoteKind.clear ? Icons.check_circle_rounded : Icons.do_not_disturb_on_outlined),
                    label: const Text("It's gone"),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The downloaded airports this hazard is likely to close, most urgent
/// first: where airlifts and medical flights can no longer land.
class _AffectedAirports extends StatelessWidget {
  const _AffectedAirports({required this.hazard});
  final Hazard hazard;

  @override
  Widget build(BuildContext context) {
    if (!affectsFlights(hazard.type)) return const SizedBox.shrink();
    final known = context.watch<KnownAirports?>();
    final impacts = airportImpacts([hazard], known?.value ?? const []);
    if (impacts.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text('Airports likely affected', style: theme.textTheme.titleSmall),
        Text('Airlifts and medical flights may have to use another field.', style: theme.textTheme.bodySmall),
        for (final impact in impacts.take(6))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Badge(
              backgroundColor: hazard.type.color,
              label: const Icon(Icons.priority_high_rounded, size: 10, color: Colors.white),
              child: const Icon(Icons.local_airport_rounded),
            ),
            title: Text(impact.airport.title),
            subtitle: Text('${impact.band == AirportBand.wavesSoon ? 'Waves in about ${impact.minutes} min, if on the coast' : impact.band.label} · '
                '${(distanceMeters(hazard.latitude, hazard.longitude, impact.airport.latitude, impact.airport.longitude) / 1000).round()} km away'),
            trailing: known?.open == null ? null : const Icon(Icons.chevron_right_rounded),
            onTap: known?.open == null
                ? null
                : () {
                    Navigator.pop(context);
                    known!.open!(impact.airport);
                  },
          ),
      ],
    );
  }
}

/// Where the report's facts come from, with a link to the original. Opens
/// in the system browser: the report itself stays readable offline, the
/// link needs a connection.
class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source});
  final ReportSource source;

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opened = await launchUrl(source.url, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!opened) {
      messenger?.showSnackBar(SnackBar(content: Text("Couldn't open ${source.site}. The link: ${source.url}")));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.article_outlined),
        title: Text('Source: ${source.name} (${source.site})'),
        subtitle: const Text('A citation, not a confirmation: people nearby still confirm or clear it.'),
        trailing: TextButton(onPressed: () => _open(context), child: const Text('Open source')),
      );
}

/// Who reported it and how reliable they have been, so people can weigh a
/// report before acting on it.
class _ReporterRow extends StatelessWidget {
  const _ReporterRow({required this.hazard, required this.mine});

  final Hazard hazard;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    if (hazard.official) return const SizedBox.shrink();
    final record = context.watch<HazardRepository>().recordFor(hazard.reportedBy);
    final tier = Tier.of(record);
    final who = mine
        ? 'you'
        : record.settledReports == 0
            ? 'a new reporter'
            : 'a ${tier.label.toLowerCase()}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: AchievementBadge(icon: tier.icon, color: tier.color, size: 36, animate: false),
      title: Text('Reported by $who'),
      subtitle: Text([
        if (record.goodReports > 0) '${record.goodReports} report${record.goodReports == 1 ? '' : 's'} held up',
        'counts ${record.multiplier.toStringAsFixed(1)}×',
      ].join(' · ')),
    );
  }
}

