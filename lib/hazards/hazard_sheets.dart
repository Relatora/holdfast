import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../location/locator.dart';
import '../coach/coach_target.dart';
import '../map/hazard_marker.dart';
import '../map/scenes/hazard_scene.dart';
import '../people/complaints.dart';
import '../people/problem_buttons.dart';
import '../platform/feel.dart';
import '../pois/known_airports.dart';
import '../pois/poi.dart' show distanceMeters, formatDistance;
import '../reputation/achievement_badge.dart';
import '../reputation/achievements.dart';
import '../theme/motion.dart';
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
import 'same_event.dart' show metersToNearest;
import 'take_back.dart';

export 'planned_time.dart';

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
      CoachTarget(
        'report.spread',
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.blur_on_rounded),
          title: Text(spreadInWords([for (final p in plumes) (hours: p.hours, meters: p.lengthMeters)], wind)),
          subtitle: Text(
            hazard.type == HazardType.leadDust
                ? 'Dust settles ${wind?.isStill ?? false ? 'around here' : 'along this path'}. Soil and surfaces may stay contaminated; '
                      'test before children play outside. An estimate: terrain and weather change it.'
                : '${wind?.isStill ?? false ? 'The air is nearly still, so it stays close.' : 'It widens as it goes.'} '
                      'An estimate: terrain and weather change it.',
          ),
        ),
      ),
    if (hazard.type == HazardType.leadDust) const _LeadGuidance(),
    if (hazard.type == HazardType.earthquake) ..._quakeRows(hazard.quake),
    if (hazard.type == HazardType.emp) ..._empRows(hazard.emp),
    if (hazard.type == HazardType.noInternet) ..._noInternetRows(hazard),
    if (hazard.wildfire case final fire?) ..._fireRows(fire),
    if (hazard.eruption case final eruption? when hazard.type == HazardType.volcanicEruption)
      ..._eruptionRows(eruption),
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
    if (hazard.type == HazardType.volcanicEruption && hazard.eruption == null)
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
          (WindSource.estimate, _) => 'Wind forecast for this place. Nobody there has reported it.',
          (WindSource.manual, _) => 'Reported by hand',
        }),
      ),
  ];
}

/// What is known of an official eruption, and what to do near it. The advice
/// is that of Ready.gov and the USGS.
List<Widget> _eruptionRows(EruptionDetails eruption) {
  Widget row(IconData icon, String title, String body) =>
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(title), subtitle: Text(body));
  return [
    if (eruption.ash case final ash?)
      row(
        Icons.cloud_rounded,
        sentenceCase(ash),
        'From the warnings to aircraft, measured from sea level. Most of it stays in the sky.',
      ),
    if (eruption.alert case final alert?)
      row(
        Icons.campaign_rounded,
        'USGS alert: $alert',
        alert == 'red'
            ? 'A dangerous eruption is under way or about to begin.'
            : 'More restless than usual and could erupt, or erupting with little or no ash.',
      ),
    if (eruption.erupting)
      row(
        Icons.volcano_rounded,
        'Stay out of the 10 km danger zone',
        'Falling rock and pyroclastic flows (fast avalanches of hot gas and ash) kill near the vent, and mudflows '
            'run far down the valleys. Local officials may close more ground, or less.',
      )
    else
      row(
        Icons.volcano_rounded,
        'Stay 3 km from the crater',
        'Local officials may close more ground, or less: do what they say.',
      ),
    row(
      Icons.masks_rounded,
      'If ash falls, stay indoors',
      'Shut windows and vents. Outside, a snug N95 mask helps and a cloth one does little. Ash ruins engines: '
          'don\'t drive in it.',
    ),
  ];
}

/// An official wildfire's figures, and what to do near one. The advice is
/// that of Ready.gov and Canada's Get Prepared.
List<Widget> _fireRows(FireDetails fire) {
  Widget row(IconData icon, String title, String body) =>
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(title), subtitle: Text(body));
  return [
    row(
      Icons.local_fire_department_rounded,
      [sentenceCase(fire.size), ?fire.control].join(', '),
      fire.place.isEmpty ? 'Place not named' : fire.place,
    ),
    row(
      Icons.radar_rounded,
      'The circle is a guess at how far it reaches',
      'It is as large as the ground burned so far, around where the fire began. The fire itself runs with the wind '
          'and uphill, and can be outside it.',
    ),
    row(
      Icons.directions_car_filled_rounded,
      'Told to leave? Go at once',
      'Leave before it is close if you can: smoke hides the road, and everybody goes at the same time.',
    ),
    row(
      Icons.masks_rounded,
      'Keep the smoke out',
      'Windows shut, air conditioning on recirculate. Outside, a snug N95 mask helps and a cloth one does not.',
    ),
  ];
}

/// How long somebody was without internet, and what still works.
List<Widget> _noInternetRows(Hazard hazard) => [
  if (hazard.backAt case final back?)
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.wifi_rounded),
      title: Text('Offline from ${formatSpan(hazard.reportedAt, back)}'),
      subtitle: const Text('The report waited on the phone it was made on, and went out when there was a connection again.'),
    ),
  const ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(Icons.call_rounded),
    title: Text('Try a call or a text message'),
    subtitle: Text(
      'They often work when the internet doesn\'t. Card payments may not, so carry some cash. '
      'Holdfast\'s maps and directions work without it.',
    ),
  ),
];

/// What a pulse does and doesn't do, and how to get by after one.
List<Widget> _empRows(EmpDetails? emp) {
  Widget row(IconData icon, String title, String body) =>
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(title), subtitle: Text(body));
  return [
    if (emp != null)
      row(
        Icons.radar_rounded,
        'Could reach ${emp.reachLabel} every way',
        'As far as a burst ${emp.height.label} up can be seen from. Not everything inside the circle fails.',
      ),
    row(
      Icons.water_drop_rounded,
      'Fill containers with water now',
      'The pulse is over and doesn\'t hurt people. The power may be out for a long time, and pumps, card machines '
          'and phones with it.',
    ),
    row(
      Icons.restart_alt_rounded,
      'Try what stopped again',
      'Switch it off, wait, and switch it on. Small things that weren\'t plugged in, such as phones and torches, '
          'often still work. Unplug the rest.',
    ),
    row(
      Icons.radio_rounded,
      'Listen to a battery or car radio',
      'It can come from a nuclear weapon high up. If you see a flash or are told to shelter, get to the middle of a '
          'solid building.',
    ),
    row(
      Icons.medical_services_rounded,
      'Look in on anyone who needs a machine to live',
      'Oxygen, dialysis and medicine that must stay cold can\'t wait for the power to come back.',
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
    useSafeArea: true,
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
    // Its feed keeps it up to date: nobody here confirms or clears it.
    final onRecord = onlyItsFeedDecides(hazard);
    final felt = hazard.type == HazardType.earthquake, pulse = hazard.type == HazardType.emp;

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
              HazardScene(hazard.type, size: 52, moving: Motion.enabled(context), night: isNightVision(context)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hazard.label, style: theme.textTheme.titleLarge),
                    Text(
                      sentenceCase([
                        // How bad it is to be offline depends on who you are.
                        if (hazard.type != HazardType.noInternet) '${hazard.severity.label} severity',
                        '${hazard.wildfire == null && hazard.eruption == null ? 'reported' : 'last word'} ${_ago(repo.now.difference(hazard.reportedAt))}',
                      ].join(' · ')),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hazard.isDemo) const _DemoCard(),
          // A feed's words are for apps that can't read its numbers: the rows
          // below say the same, better.
          if (hazard.description.isNotEmpty &&
              !(hazard.official && (hazard.quake != null || hazard.wildfire != null || hazard.eruption != null))) ...[
            const SizedBox(height: 14),
            CoachTarget('report.quote', child: Text('"${hazard.description}"', style: theme.textTheme.bodyLarge)),
          ],
          if (hazard.source case final source?) _SourceRow(source: source, official: hazard.official),
          ..._detailRows(context, hazard, theme),
          if (hazard.nuclear case final nuclear?) NuclearEffectsPanel(hazard: hazard, details: nuclear),
          _AffectedAirports(hazard: hazard),
          const SizedBox(height: 16),
          CoachTarget(
            'report.status',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(statusIcon),
              title: Text(statusLabel),
              subtitle: Text(
                onRecord
                    ? hazard.eruption != null
                          ? 'Leaves the map a day and a half after the last word of it'
                          : hazard.wildfire == null
                          ? 'Leaves the map in ${_left(assessment.remaining(repo.now))}'
                          : 'Leaves the map when it is under control, or in '
                                '${_left(assessment.remaining(repo.now))} without news of it'
                    // Once it is confirmed, the row of people below says by whom.
                    : assessment.status == HazardStatus.verified
                    ? 'Stays on the map for ${_left(assessment.remaining(repo.now))}, longer if more people confirm it'
                    : '${describeVotes(assessment)}. Leaves the map in ${_left(assessment.remaining(repo.now))} '
                          'unless somebody confirms it',
              ),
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
          _WitnessRow(hazard: hazard, me: repo.deviceId),
          if (hazard.alsoAt.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.scatter_plot_rounded, size: 36),
              title: Text('Reported in ${hazard.everywhere.length} places'),
              subtitle: const Text('The dots on the map are the others. Directions keep clear of them all.'),
            ),
          if (mine)
            _MyReport(hazard: hazard, assessment: assessment)
          else if (!onRecord && !hazard.isDemo)
            Row(
              children: [
                Expanded(
                  child: CoachTarget.named(
                    ['report.still', 'report.still.${hazard.id}'],
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Feel.tap();
                        repo.vote(hazard.id, VoteKind.confirm, distanceMeters: _myDistance(context, repo, hazard));
                      },
                      icon: Icon(myVote == VoteKind.confirm ? Icons.check_circle_rounded : Icons.visibility_rounded),
                      label: Text(
                        felt
                            ? 'I felt it too'
                            : pulse
                            ? 'It hit here too'
                            : 'Still there',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: CoachTarget.named(
                    ['report.gone', 'report.gone.${hazard.id}'],
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Feel.tap();
                        repo.vote(hazard.id, VoteKind.clear, distanceMeters: _myDistance(context, repo, hazard));
                      },
                      icon: Icon(
                        myVote == VoteKind.clear ? Icons.check_circle_rounded : Icons.do_not_disturb_on_outlined,
                      ),
                      label: Text(
                        felt
                            ? 'I felt nothing'
                            : pulse
                            ? 'All works here'
                            : "It's gone",
                      ),
                    ),
                  ),
                ),
              ],
            ),
          // The words and the place are those of whoever reported it first.
          if (!hazard.official && !hazard.isDemo && !repo.isSandbox && hazard.reportedBy != repo.deviceId)
            ProblemButtons(
              subject: ComplaintSubject(
                id: hazard.id,
                person: hazard.reportedBy,
                kind: hazard.type.label,
                words: hazard.description,
              ),
            ),
        ],
      ),
    );
  }
}

/// Says that it isn't real, and takes it and the other demos off the map.
class _DemoCard extends StatelessWidget {
  const _DemoCard();

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 14),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This is a demo, not a real hazard. Only this device shows it.'),
          TextButton.icon(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () {
              Feel.tap();
              context.read<HazardRepository>().removeDemoHazards();
              Navigator.pop(context);
            },
            icon: const Icon(Icons.layers_clear_rounded),
            label: const Text('Remove all demo hazards'),
          ),
        ],
      ),
    ),
  );
}

/// The foot of your own report's page: where it stands, and a way to take
/// it back while nobody else has vouched for it.
class _MyReport extends StatelessWidget {
  const _MyReport({required this.hazard, required this.assessment});
  final Hazard hazard;
  final HazardAssessment assessment;

  void _takeBack(BuildContext context) {
    Feel.tap();
    takeBackReport(ScaffoldMessenger.of(context), context.read<HazardRepository>(), hazard);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.read<HazardRepository>();
    final witnesses = assessment.witnesses;
    final others = {for (final r in hazard.reports) if (r.reportedBy != repo.deviceId) r.reportedBy}.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (assessment.status) {
          HazardStatus.verified => 'You reported this, and people nearby confirmed it.',
          HazardStatus.disputed => 'You reported this. Someone nearby says it is gone.',
          _ => 'You reported this. Its marker gets a check mark once people nearby confirm it.',
        }),
        if (repo.canTakeBack(hazard)) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: () => _takeBack(context),
            icon: const Icon(Icons.undo_rounded),
            label: const Text('Take back my report'),
          ),
          const SizedBox(height: 6),
          Text(
            others == 0
                ? "For a mistake, or when it's over. It leaves everyone's map."
                : others == 1
                ? 'Someone else reported it too. Their report stays.'
                : '$others other people reported it too. Their reports stay.',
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
  return me == null ? null : metersToNearest(hazard, me.latitude, me.longitude);
}

/// "within 100 m", "about 3 km away": distances are shared rough, so they
/// are said rough.
String describeRough(double meters) => meters <= 100
    ? 'within 100 m'
    : 'about ${meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).round()} km'} away';

/// The people who say it is still there, and how far from it they were.
/// Distances only: where anybody was is never shared.
class _WitnessRow extends StatelessWidget {
  const _WitnessRow({required this.hazard, required this.me});
  final Hazard hazard;

  /// You don't confirm what you reported yourself, whoever was first.
  final String me;

  bool get _mine => hazard.reports.any((r) => r.reportedBy == me);

  @override
  Widget build(BuildContext context) {
    // Each device's latest word counts, as in the assessment.
    final latest = <String, HazardVote>{};
    for (final vote in hazard.votes) {
      if (vote.deviceId == hazard.reportedBy || vote.deviceId == me && _mine) continue;
      final before = latest[vote.deviceId];
      if (before == null || vote.at.isAfter(before.at)) latest[vote.deviceId] = vote;
    }
    final confirmed = latest.values.where((v) => v.kind == VoteKind.confirm).toList();
    // Whoever reported it before you did is one of them.
    final first = _mine && hazard.reportedBy != me;
    final n = confirmed.length + (first ? 1 : 0);
    if (n == 0) return const SizedBox.shrink();
    final known = [for (final v in confirmed) ?v.distanceMeters, if (first) ?reporterDistance(hazard)]..sort();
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
    final repo = context.watch<HazardRepository>();
    final report = mine ? hazard.reports.firstWhere((r) => r.reportedBy == repo.deviceId) : hazard;
    final record = repo.recordFor(report.reportedBy);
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
            if (reporterDistance(report) case final meters?) '${describeRough(meters)} when reporting',
            if (record.goodReports > 0) '${record.goodReports} report${record.goodReports == 1 ? '' : 's'} held up',
            // Only worth a word when it isn't one person, one say.
            if (record.multiplier.toStringAsFixed(1) != '1.0')
              'their word counts ${record.multiplier.toStringAsFixed(1)} times'
            else if (record.goodReports == 0)
              'none of their reports has been settled yet',
          ].join(' · '),
        ),
      ),
    );
  }
}
