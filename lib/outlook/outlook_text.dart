/// The outlook in words: one sentence for the panel, and a line under it
/// saying what to do or how sure this is.
///
/// Plain Dart. The wording follows a few rules. It says "you" only when it
/// knows where you are. A time to come is "about", never a promise. A report
/// nobody has confirmed says so. And advice is what can be done in the
/// next minute, not a lecture: the report's own page has the rest.
library;

import '../hazards/effects/danger_zone.dart';
import '../hazards/effects/distant.dart';
import '../hazards/effects/spread.dart' show plumeFrontMetersPerHour;
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../pois/poi.dart' show formatDistance;
import 'outlook.dart';

/// What the panel says.
class Statement {
  const Statement(this.headline, this.detail, this.state);
  final String headline;
  final String detail;
  final OutlookState state;
}

/// What reaches you, for a hazard that travels: "Smoke reaches you…".
String driftName(HazardType type) => switch (type) {
  HazardType.fire => 'Smoke',
  HazardType.gasLeak => 'Gas',
  HazardType.chemicalSpill => 'The chemical cloud',
  HazardType.volcanicAsh || HazardType.volcanicEruption => 'Ash',
  HazardType.radiation => 'Radioactive dust',
  HazardType.nuclearDetonation => 'Fallout',
  HazardType.leadDust => 'Lead dust',
  HazardType.tsunami => 'The first wave',
  _ => type.label,
};

/// Whether it comes to you, rather than lying where it was reported.
bool travels(HazardType type) => driftName(type) != type.label;

/// Whether [hazard] has a cloud and the air is too still to carry it off:
/// where it doesn't reach you, it isn't drifting clear of you either.
bool staysClose(Hazard hazard) => plumeFrontMetersPerHour(hazard) != null && hazard.wind!.isStill;

/// The same, mid-sentence: "you are in the smoke".
String driftInSentence(HazardType type) => switch (type) {
  HazardType.chemicalSpill => 'the chemical cloud',
  HazardType.tsunami => 'the first wave',
  _ => 'the ${driftName(type).toLowerCase()}',
};

/// What to do about being in it, in one breath.
String adviceFor(HazardType type) => switch (type) {
  HazardType.fire => 'Go indoors and shut the windows. If the fire is coming your way, leave now.',
  HazardType.gasLeak => 'Walk away, into the wind. No flames, switches or phone calls until you are clear.',
  HazardType.chemicalSpill => 'Get indoors, shut windows and vents, and seal the gaps with tape or wet towels.',
  HazardType.radiation || HazardType.nuclearDetonation =>
    'Get to the middle of a solid building and stay there. Take off dusty clothes at the door.',
  HazardType.leadDust => 'Stay indoors with the windows shut. Wash your hands before you eat.',
  HazardType.volcanicAsh => 'Stay indoors and cover your nose and mouth. Ash stalls engines, so don\'t drive.',
  HazardType.volcanicEruption => 'Leave the area now, and keep out of the valleys.',
  HazardType.earthquake => 'Expect aftershocks: drop, cover and hold on when one comes. Stay out of damaged buildings.',
  HazardType.lava => 'Leave now, away from the flow and uphill.',
  HazardType.flood => 'Get to higher ground. Don\'t walk or drive through the water.',
  HazardType.tsunami => 'Near the coast, get to high ground now and stay there: later waves can be bigger.',
  HazardType.powerLines => 'Stay 10 m back, and touch nothing the wire touches.',
  HazardType.structuralCollapse => 'Keep clear of it and of anything leaning.',
  HazardType.unrest => 'Go indoors or take another street.',
  HazardType.roadBlocked => 'Take another way round.',
  HazardType.police => 'Keep clear and do what officers say.',
  HazardType.peopleHurt => 'Help only if it is safe, and call an ambulance if you can.',
  HazardType.contaminatedWater => 'Don\'t drink the tap water, even boiled, until you know what is in it.',
  HazardType.emp => 'Fill containers with water while it runs. Power and phones may be out for a long time.',
  HazardType.noInternet => 'Calls and text messages may still work. Card payments may not: carry some cash.',
  HazardType.trafficJam => 'Slow down early, and keep your distance.',
  HazardType.crash => 'Slow down, and leave room for those who help. First there? Call for help.',
  HazardType.stoppedVehicle => 'Slow down and move over. Someone may be standing beside it.',
  HazardType.roadObject => 'Slow down and watch the road.',
  HazardType.roadworks => 'Slow down, and watch for workers and closed lanes.',
  HazardType.roadWeather => 'Slow down, keep your distance and brake gently.',
  HazardType.other => 'Keep clear.',
};

/// "the Greene Mountain fire, about 12 ha, 20% contained".
String describeFire(FireDetails fire) => [
  if (fire.name.isEmpty) 'a wildfire' else fire.name.startsWith('Fire ') ? fire.label : 'the ${fire.label}',
  fire.size,
  ?fire.control,
].join(', ');

/// What to do near [eruption], which is official.
String adviceForEruption(EruptionDetails eruption) => eruption.erupting
    ? adviceFor(HazardType.volcanicEruption)
    : 'It is restless and could erupt. Do what local officials say, and be ready to leave.';

/// "Semeru eruption, ash up to 4,600 m, moving north-east".
String describeEruption(EruptionDetails eruption) => [eruption.label, ?eruption.ash].join(', ');

/// "12 min", "1 h", "2 h 05 min".
String formatAhead(Duration d) {
  final minutes = (d.inSeconds / 60).ceil();
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h ${rest.toString().padLeft(2, '0')} min';
}

/// "just now", "40 min ago", "5 h ago".
String formatSince(Duration d) => switch (d.inMinutes) {
  < 1 => 'just now',
  < 60 => '${d.inMinutes} min ago',
  _ => '${d.inHours} h ago',
};

/// What the panel says about [outlook] at [at], its now or a later time
/// picked on the dial.
///
/// [here] is true when the place is where you are, false for the middle of
/// the map. [clock] writes a time the way the device does.
Statement describe(Outlook outlook, DateTime at, {required bool here, required String Function(DateTime) clock}) {
  final state = outlook.stateAt(at);
  final ahead = at.difference(outlook.now) >= const Duration(minutes: 1);
  final you = here ? 'you' : 'this spot';
  final first = outlook.first;

  // A wind nobody there reported: where the cloud goes is Holdfast's guess.
  bool guessed(Threat threat) => threat.hazard.wind?.source == WindSource.estimate;

  String sure(Threat threat, String text) => threat.hazard.isDemo
      ? '$text This is a demo, not a real hazard.'
      : !threat.confirmed
      ? '$text This is one report, not confirmed yet.'
      : guessed(threat)
      ? '$text Estimated from the wind forecast.'
      : text;

  if (state == OutlookState.now) {
    final inside = outlook.here(at);
    final threat = inside.first;
    final type = threat.hazard.type;
    // Overtaken by what drifts from it, or standing in the thing itself?
    final drifted = threat.metersAway > dangerZoneMeters(threat.hazard);
    final more = switch (inside.length - 1) {
      0 => '',
      1 => ' There is one more hazard here.',
      final n => ' There are $n more hazards here.',
    };
    final String headline;
    // How large a fire is, is known, and where it began. Not where it is.
    if (threat.hazard.wildfire case final fire? when !drifted && threat.metersAway > avoidRadiusMeters(type)) {
      return Statement(
        here ? 'A wildfire may be where you are' : 'A wildfire may be at this spot',
        sure(
          threat,
          '${sentenceCase(describeFire(fire))}. Its edge isn\'t known here: follow local orders, '
          'and leave if you see it coming.$more',
        ),
        state,
      );
    }
    // Where the volcano is, is known too, and it isn't here.
    if (threat.hazard.eruption case final eruption? when type == HazardType.volcanicEruption && !drifted) {
      return Statement(
        // The map can be right on it, for whoever only looks at it.
        threat.metersAway < 100 ? eruption.label : '${eruption.label}, ${formatDistance(threat.metersAway)} away',
        '${sure(threat, [if (eruption.ash case final ash?) '${sentenceCase(ash)}.', adviceForEruption(eruption)].join(' '))}$more',
        state,
      );
    }
    if (type == HazardType.tsunami && drifted) {
      headline = ahead ? 'By ${clock(at)} the first wave could be here' : 'The first wave could be here by now';
    } else if (ahead) {
      final what = drifted ? 'in ${driftInSentence(type)}' : 'in the danger area';
      headline = 'At ${clock(at)} ${here ? 'you would be' : 'this spot is'} $what';
    } else if (drifted) {
      final you = here ? 'you' : 'this spot';
      headline = guessed(threat)
          ? '${driftName(type)} is likely reaching $you'
          : here
          ? 'You are in ${driftInSentence(type)}'
          : 'This spot is in ${driftInSentence(type)}';
    } else {
      headline = '${type.label} ${here ? 'where you are' : 'at this spot'}';
    }
    return Statement(headline, '${sure(threat, adviceFor(type))}$more', state);
  }

  if (first != null) {
    final type = first.hazard.type;
    final arrives = first.arrives!;
    final speed = frontMetersPerHour(first.hazard);
    if (!ahead) {
      final left = formatAhead(arrives.difference(outlook.now));
      if (type == HazardType.tsunami) {
        return Statement(
          'The first wave could reach $you in $left',
          sure(first, 'About ${clock(arrives)}. Only the coast and low ground near it are at risk: go high, not far.'),
          state,
        );
      }
      return Statement(
        speed == null ||
                first.hazard.startsAt?.isAfter(outlook.now) == true &&
                    first.metersAway <= dangerZoneMeters(first.hazard)
            ? '${type.label} planned ${here ? 'where you are' : 'here'} in $left'
            : '${driftName(type)} reaches $you in $left',
        sure(
          first,
          'About ${clock(arrives)}, at the ${guessed(first) ? 'wind forecast' : 'wind reported'}. '
          'Leave before then, or get indoors and shut the windows.',
        ),
        state,
      );
    }
    final gap = speed == null
        ? first.metersAway
        : speed * arrives.difference(at).inMilliseconds / Duration.millisecondsPerHour;
    // Before a planned release there is nothing on its way yet.
    final started = !hazardStart(first.hazard).isAfter(at);
    return Statement(
      started ? 'At ${clock(at)} it is ${formatDistance(gap)} from $you' : 'Nothing here yet at ${clock(at)}',
      sure(first, '${driftName(type)} gets here at about ${clock(arrives)}.'),
      state,
    );
  }

  if (outlook.pulse(at) case final threat?) {
    // Standing where it was reported, or under the same sky.
    final far = threat.metersAway >= 1000;
    return Statement(
      ahead
          ? 'Power may still be out at ${clock(at)}'
          : !far || threat.hazard.emp != null && threat.confirmed
          ? 'An EMP hit ${here ? 'where you are' : 'this spot'}'
          : 'An EMP hit ${formatDistance(threat.metersAway)} from $you',
      sure(
        threat,
        'Electromagnetic pulse, ${formatSince(outlook.now.difference(threat.hazard.reportedAt))}. '
        '${adviceFor(HazardType.emp)}',
      ),
      state,
    );
  }

  if (outlook.quake(at) case final threat?) {
    final hazard = threat.hazard, quake = hazard.quake;
    final near = threat.metersAway < 1000;
    final where = near ? (here ? 'where you are' : 'at this spot') : '${formatDistance(threat.metersAway)} from $you';
    final size = [if (quake != null) quake.label, formatSince(outlook.now.difference(hazard.reportedAt))].join(', ');
    return Statement(
      ahead ? 'Aftershocks still possible at ${clock(at)}' : 'Earthquake $where',
      sure(
        threat,
        [
          '${sentenceCase(size)}.',
          // A light shake needs no drill.
          if (quake != null && !threat.shaken!.strong)
            'The shaking here was probably light. Be ready for aftershocks.'
          else
            adviceFor(hazard.type),
          if (quake?.mayRaiseTsunami ?? false) 'Near the coast? Get to high ground now.',
        ].join(' '),
      ),
      state,
    );
  }

  if (outlook.uncertain case final threat?) {
    final type = threat.hazard.type;
    return Statement(
      '${driftName(type)} could reach $you',
      sure(
        threat,
        threat.hazard.eruption != null && type == HazardType.volcanicEruption
            ? '${threat.hazard.eruption!.label}, ${formatDistance(threat.metersAway)} away: '
                  '${threat.hazard.eruption!.ash ?? 'on alert'}. Most ash stays in the sky. If it starts to fall, '
                  'go indoors and shut the windows.'
            : threat.hazard.wildfire == null
            ? '${type.label}, ${formatDistance(threat.metersAway)} away, and nobody has said which way the wind blows.'
            : '${sentenceCase(describeFire(threat.hazard.wildfire!))}, began ${formatDistance(threat.metersAway)} away. '
                  'Which way the wind blows there isn\'t known.',
      ),
      state,
    );
  }

  final nearest = outlook.nearest;
  final where = here ? 'around you' : 'around this spot';
  final String detail;
  if (nearest == null) {
    detail = 'No hazards reported on your map.';
  } else if (nearest.metersAway > nearbyNewsMeters) {
    detail = 'Nothing reported within ${formatDistance(nearbyNewsMeters)}.';
  } else {
    final passes = frontMetersPerHour(nearest.hazard) != null && nearest.hazard.type != HazardType.tsunami;
    detail =
        'Nearest: ${nearest.hazard.kindLabel.toLowerCase()}, ${formatDistance(nearest.metersAway)} away'
        '${!passes
            ? ''
            : staysClose(nearest.hazard)
            ? '. The air there is nearly still, so ${driftInSentence(nearest.hazard.type)} stays near it'
            : ', drifting clear of $you'}.';
  }
  // Something close by is not "all clear around you", though it is here.
  final close = nearest != null && isNearby(nearest);
  return Statement(
    ahead
        ? 'Still clear at ${clock(at)}'
        : close
        ? 'Clear ${here ? 'where you are' : 'at this spot'}'
        : 'All clear $where',
    detail,
    state,
  );
}
