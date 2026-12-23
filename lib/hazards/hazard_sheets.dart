import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../contamination/sample_sheet.dart';
import '../location/locator.dart';
import '../map/hazard_marker.dart';
import '../pois/known_airports.dart';
import '../pois/poi.dart' show distanceMeters, formatDistance;
import '../reputation/achievement_badge.dart';
import '../reputation/achievements.dart';
import '../theme/night_filter.dart';
import '../training/training_hooks.dart';
import 'effects/nuclear_view.dart';
import 'aviation_impact.dart';
import 'effects/shaking.dart';
import 'effects/spread.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_engine.dart';
import 'hazard_repository.dart';
import 'planned_time.dart';
import 'report_draft.dart';
import 'report_form.dart';

export 'planned_time.dart';

/// Bottom sheet for reporting a hazard at a map position.
///
/// The flow is category → type → (type-specific details) → severity →
/// note. Grouping by category keeps 16 hazard types from becoming a wall of
/// chips, and the details only appear for the types that need them.
///
/// [initialType] and [initialWind] fill in what the caller already knows; a
/// tsunami can be reported at its origin out at sea ([tsunamiAtOrigin]).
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
  final draft = ReportDraft(
    at: LatLng(latitude, longitude),
    type: initialType,
    wind: initialWind,
    tsunamiAtOrigin: tsunamiAtOrigin,
  );
  return showModalBottomSheet<HazardType>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReportHazardSheet(
      draft: draft,
      from: context.read<DeviceLocator?>()?.last?.at,
      // Opened from the caller's context: this sheet is gone by then.
      onAddReading: () => showAddSampleSheet(context, latitude: latitude, longitude: longitude),
    ),
  );
}

class _ReportHazardSheet extends StatefulWidget {
  const _ReportHazardSheet({required this.draft, required this.onAddReading, this.from});

  final ReportDraft draft;

  /// Where the reporter is, when the device knows.
  final LatLng? from;

  /// Switches to the "Add a reading" sheet, for someone with a number
  /// rather than a sighting.
  final VoidCallback onAddReading;

  @override
  State<_ReportHazardSheet> createState() => _ReportHazardSheetState();
}

class _ReportHazardSheetState extends State<_ReportHazardSheet> {
  @override
  void dispose() {
    widget.draft.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final repo = context.read<HazardRepository>();
    final reported = await widget.draft.submit(repo, from: repo.isSandbox ? null : widget.from);
    if (reported == null) return;
    await HapticFeedback.mediumImpact();
    if (!mounted) return;
    Navigator.pop(context, reported.type);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          repo.isSandbox
              ? 'Practice report added. It stays in this training run.'
              : 'Reported. It will show for everyone once others nearby confirm it.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = widget.draft;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: ListenableBuilder(
          listenable: draft,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Report a hazard', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'At ${draft.at.latitude.toStringAsFixed(5)}, ${draft.at.longitude.toStringAsFixed(5)}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              ReportForm(
                draft: draft,
                onAddReading: () {
                  Navigator.pop(context);
                  widget.onAddReading();
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: !draft.ready || draft.sending ? null : _submit,
                      icon: const Icon(Icons.campaign_rounded),
                      label: Text(switch (draft.type) {
                        null => 'Choose a hazard type',
                        final type => 'Report ${type.label.toLowerCase()}',
                      }),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The type-specific facts a report carries, as rows for the details sheet.
List<Widget> _detailRows(BuildContext context, Hazard hazard, ThemeData theme) {
  final nuclear = hazard.nuclear, radiation = hazard.radiation, wind = hazard.wind;
  final startsAt = hazard.startsAt;
  final planned = hazard.plannedAt(DateTime.now());
  return [
    if (startsAt != null)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(planned ? Icons.schedule_rounded : Icons.history_rounded),
        title: Text(planned ? 'Planned: ${formatPlanned(startsAt)}' : 'Planned for ${formatPlanned(startsAt)}'),
        subtitle: Text(
          planned
              ? 'The plume shows where it would drift at that time.'
              : 'That time has passed. Confirm or clear this report if you know whether it happened.',
        ),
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
        color: nightSafe(context, radiation.level.color).withValues(alpha: 0.18),
        child: ListTile(
          leading: CircleAvatar(radius: 12, backgroundColor: nightSafe(context, radiation.level.color)),
          title: Text(
            '${radiation.level.label} radiation · '
            '${radiation.reading != null ? '${radiation.reading} µSv/h measured' : radiation.level.range}',
          ),
          subtitle: Text(radiation.level.advice),
        ),
      ),
    if (spreadPlumes(hazard) case final plumes when plumes.isNotEmpty)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.blur_on_rounded),
        title: Text(
          'Likely spread: ${[for (final p in plumes) '${p.hours.round()} h → ${(p.lengthMeters / 1000).toStringAsFixed(p.lengthMeters < 10000 ? 1 : 0)} km'].join(', ')}',
        ),
        subtitle: Text(
          hazard.type == HazardType.leadDust
              ? 'Dust settles along this path. Soil and surfaces may stay contaminated; '
                    'test before children play outside. An estimate: terrain and weather change it.'
              : 'Downwind, widening as it goes. An estimate: terrain and weather change it.',
        ),
      ),
    if (hazard.type == HazardType.leadDust) const _LeadGuidance(),
    if (hazard.type == HazardType.earthquake) ..._quakeRows(hazard.quake),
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
        subtitle: Text(
          'Falling rock and pyroclastic flows (fast avalanches of hot gas and ash) kill near the vent. '
          'Downwind, ash: stay indoors, wear a mask or wet cloth, and keep ash out of engines and water.',
        ),
      ),
    if (hazard.type == HazardType.tsunami)
      const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.landscape_rounded),
        title: Text('Move to high ground or inland now'),
        subtitle: Text(
          'Tsunamis come in several waves over hours. Stay away from the coast until officials give the all-clear.',
        ),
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

/// An earthquake's numbers, when a service measured it, and what to do now.
/// The advice is that of the USGS and Ready.gov.
List<Widget> _quakeRows(QuakeDetails? quake) {
  Widget row(IconData icon, String title, String body) =>
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(title), subtitle: Text(body));
  String reach(double intensity) => formatDistance(shakingRadiusMeters(quake!, intensity));
  return [
    if (quake != null) ...[
      row(
        Icons.sensors_rounded,
        '${quake.label}, ${quake.depthKm.round()} km deep',
        quake.place.isEmpty ? 'Place not named' : quake.place,
      ),
      if (shakingRadiusMeters(quake, feltIntensity) > 0)
        row(
          Icons.radar_rounded,
          shakingRadiusMeters(quake, strongIntensity) > 0
              ? 'Strong shaking out to about ${reach(strongIntensity)}'
              : 'Felt out to about ${reach(feltIntensity)}',
          '${shakingRadiusMeters(quake, strongIntensity) > 0 ? 'Felt out to about ${reach(feltIntensity)}. ' : ''}'
          'A rough estimate from its size and depth: soft ground shakes harder.',
        ),
      if (quake.mayRaiseTsunami)
        row(
          Icons.tsunami_rounded,
          'A tsunami is possible',
          'It was large and under or near the sea. On the coast, get to high ground and wait for the all-clear.',
        ),
    ],
    row(
      Icons.table_restaurant_rounded,
      'Aftershocks: drop, cover, hold on',
      'Get under a sturdy table and hold on to it. Outside, keep away from walls and wires.',
    ),
    row(
      Icons.home_work_rounded,
      'Check before you stay',
      'Leave a building with cracks or leaning walls. Smell gas? Get out, and shut it off outside if you can.',
    ),
  ];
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
      color: nightSafe(context, HazardType.leadDust.color).withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            item(
              Icons.child_care_rounded,
              'Most at risk',
              'Children under 6, pregnant women and people with chronic illness. Protect them first.',
            ),
            item(
              Icons.home_rounded,
              'Shelter in place',
              'Close windows and doors. Set heating or air conditioning to recirculate and turn off exhaust '
                  'fans. Cover animal feed and water.',
            ),
            item(
              Icons.cleaning_services_rounded,
              'Afterwards',
              'Wet-wipe and mop surfaces children touch. Never sweep or dry-dust: it lifts the dust again. '
                  'Wash hands, toys and garden produce.',
            ),
            item(
              Icons.science_rounded,
              'Get tested',
              'Have soil tested before children play on it or you grow food there. A blood lead test shows '
                  'exposure from about the past month.',
            ),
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
    final mine = repo.isMine(hazard);
    final myVote = repo.myVote(hazard);
    // Measured, and over: there is nothing left to confirm or clear.
    final onRecord = hazard.official && hazard.type == HazardType.earthquake;
    final felt = hazard.type == HazardType.earthquake;

    final (statusLabel, statusIcon) = switch (assessment.status) {
      HazardStatus.unverified => ('Not confirmed yet', Icons.hourglass_top_rounded),
      HazardStatus.verified => (
        hazard.official ? 'Official source' : 'Confirmed by people nearby',
        Icons.verified_rounded,
      ),
      HazardStatus.disputed => ('Disputed: someone says it is gone', Icons.help_outline_rounded),
      HazardStatus.cleared => ('Cleared', Icons.check_circle_outline_rounded),
      HazardStatus.withdrawn => (mine ? 'You took this back' : 'Taken back by its reporter', Icons.undo_rounded),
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
                backgroundColor: nightSafe(context, hazard.type.color),
                child: Icon(hazard.type.icon, color: nightSafe(context, Colors.white)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hazard.type.label, style: theme.textTheme.titleLarge),
                    Text(
                      '${hazard.severity.label} severity · reported ${_ago(repo.now.difference(hazard.reportedAt))}',
                    ),
                  ],
                ),
              ),
            ],
          ),
          // A feed's words are for apps that can't read its numbers: the rows
          // below say the same, better.
          if (hazard.description.isNotEmpty && !(hazard.official && hazard.quake != null)) ...[
            const SizedBox(height: 14),
            Text('"${hazard.description}"', style: theme.textTheme.bodyLarge),
          ],
          if (hazard.source case final source?) _SourceRow(source: source, official: hazard.official),
          ..._detailRows(context, hazard, theme),
          if (hazard.nuclear case final nuclear?) NuclearEffectsPanel(hazard: hazard, details: nuclear),
          _AffectedAirports(hazard: hazard),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(statusIcon),
            title: Text(statusLabel),
            subtitle: Text(
              onRecord
                  ? 'Leaves the map in ${_left(assessment.remaining(repo.now))}'
                  : '${describeVotes(assessment)}. Expires in ${_left(assessment.remaining(repo.now))} unless confirmed',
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
          _WitnessRow(hazard: hazard),
          if (mine)
            _MyReport(hazard: hazard, assessment: assessment)
          else if (!onRecord)
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      repo.vote(hazard.id, VoteKind.confirm, distanceMeters: _myDistance(context, repo, hazard));
                    },
                    icon: Icon(myVote == VoteKind.confirm ? Icons.check_circle_rounded : Icons.visibility_rounded),
                    label: Text(felt ? 'I felt it too' : 'Still there'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      repo.vote(hazard.id, VoteKind.clear, distanceMeters: _myDistance(context, repo, hazard));
                    },
                    icon: Icon(
                      myVote == VoteKind.clear ? Icons.check_circle_rounded : Icons.do_not_disturb_on_outlined,
                    ),
                    label: Text(felt ? 'I felt nothing' : "It's gone"),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The foot of your own report's page: where it stands, and a way to take
/// it back while nobody else has vouched for it.
class _MyReport extends StatelessWidget {
  const _MyReport({required this.hazard, required this.assessment});
  final Hazard hazard;
  final HazardAssessment assessment;

  void _takeBack(BuildContext context) {
    HapticFeedback.lightImpact();
    // Read before the page closes: Undo outlives it.
    final repo = context.read<HazardRepository>();
    final messenger = ScaffoldMessenger.of(context);
    repo.takeBack(hazard.id);
    Navigator.pop(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${hazard.type.label} report taken back'),
          persist: false,
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Undo', onPressed: () => repo.putBack(hazard.id)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final witnesses = assessment.witnesses;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (assessment.status) {
          HazardStatus.verified => 'You reported this, and people nearby confirmed it.',
          HazardStatus.disputed => 'You reported this. Someone nearby says it is gone.',
          _ => 'You reported this. Its marker gets a check mark once people nearby confirm it.',
        }),
        if (context.read<HazardRepository>().canTakeBack(hazard)) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: () => _takeBack(context),
            icon: const Icon(Icons.undo_rounded),
            label: const Text('Take back my report'),
          ),
          const SizedBox(height: 6),
          Text(
            "For a mistake, or when it's over. It leaves everyone's map.",
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ] else if (witnesses > 0) ...[
          const SizedBox(height: 6),
          Text(
            "You can't take it back now: ${witnesses == 1 ? 'someone else says' : '$witnesses other people say'} "
            "it's still there. It goes once others say it's gone, or when it expires.",
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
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
              backgroundColor: nightSafe(context, hazard.type.color),
              label: Icon(Icons.priority_high_rounded, size: 10, color: nightSafe(context, Colors.white)),
              child: const Icon(Icons.local_airport_rounded),
            ),
            title: Text(impact.airport.title),
            subtitle: Text(
              '${impact.band == AirportBand.wavesSoon ? 'Waves in about ${impact.minutes} min, if on the coast' : impact.band.label} · '
              '${(distanceMeters(hazard.latitude, hazard.longitude, impact.airport.latitude, impact.airport.longitude) / 1000).round()} km away',
            ),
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
  const _SourceRow({required this.source, required this.official});
  final ReportSource source;

  /// Straight from the source's own feed, rather than somebody citing it.
  final bool official;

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
    subtitle: Text(
      official
          ? 'Straight from its own feed. Early numbers are often revised.'
          : 'A citation, not a confirmation: people nearby still confirm or clear it.',
    ),
    trailing: TextButton(onPressed: () => _open(context), child: const Text('Open source')),
  );
}

/// How far this device is from [hazard], when it knows: a vote from next to
/// it counts for more. Not in a drill, which may be set somewhere else.
double? _myDistance(BuildContext context, HazardRepository repo, Hazard hazard) {
  final me = repo.isSandbox ? null : context.read<DeviceLocator?>()?.last?.at;
  return me == null ? null : distanceMeters(me.latitude, me.longitude, hazard.latitude, hazard.longitude);
}

/// "within 100 m", "about 3 km away": distances are shared rough, so they
/// are said rough.
String describeRough(double meters) => meters <= 100
    ? 'within 100 m'
    : 'about ${meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).round()} km'} away';

/// The people who say it is still there, and how far from it they were.
/// Distances only: where anybody was is never shared.
class _WitnessRow extends StatelessWidget {
  const _WitnessRow({required this.hazard});
  final Hazard hazard;

  @override
  Widget build(BuildContext context) {
    // Each device's latest word counts, as in the assessment.
    final latest = <String, HazardVote>{};
    for (final vote in hazard.votes) {
      if (vote.deviceId == hazard.reportedBy) continue;
      final before = latest[vote.deviceId];
      if (before == null || vote.at.isAfter(before.at)) latest[vote.deviceId] = vote;
    }
    final confirmed = latest.values.where((v) => v.kind == VoteKind.confirm).toList();
    if (confirmed.isEmpty) return const SizedBox.shrink();
    final known = [for (final v in confirmed) ?v.distanceMeters]..sort();
    final n = confirmed.length;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.group_rounded, size: 36),
      title: Text('Confirmed by $n ${n == 1 ? 'person' : 'people'}'),
      subtitle: Text(switch (known) {
        [] => 'How far away they were isn\'t known.',
        [final only] => '${n == 1 ? 'They were' : 'One was'} ${describeRough(only)}.',
        [final near, ..., final far] when describeRough(near) == describeRough(far) =>
          '${known.length == 2 ? 'Both' : 'All'} were ${describeRough(near)}.',
        [final near, ..., final far] => 'The nearest was ${describeRough(near)}, the furthest ${describeRough(far)}.',
      }),
    );
  }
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
      subtitle: Text(
        sentenceCase(
          [
            if (reporterDistance(hazard) case final meters?) '${describeRough(meters)} when reporting',
            if (record.goodReports > 0) '${record.goodReports} report${record.goodReports == 1 ? '' : 's'} held up',
            'counts ${record.multiplier.toStringAsFixed(1)}×',
          ].join(' · '),
        ),
      ),
    );
  }
}
