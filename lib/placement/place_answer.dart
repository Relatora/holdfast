/// What the panel says while an incident is being placed: who it reaches by
/// the hour on the dial, and whether you are one of them.
///
/// Plain Dart, from the same sums as the cloud on the map and the panel's
/// answer once it has been reported.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/effects/danger_zone.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/poi.dart';

const _shops = {PoiCategory.bigbox, PoiCategory.grocery, PoiCategory.hardware, PoiCategory.outdoor};

/// "8 shops, 5 clinics and 1 shelter", or null when there are none.
String? _counted(Map<String, int> counts) {
  final parts = [
    for (final MapEntry(key: name, value: n) in counts.entries)
      if (n > 0) '$n $name${n == 1 ? '' : 's'}',
  ];
  return switch (parts) {
    [] => null,
    [final only] => only,
    [...final first, final last] => '${first.join(', ')} and $last',
  };
}

/// The places [hazard] has reached by [at].
String? reachedBy(Hazard hazard, DateTime at, Iterable<Poi> places) {
  final counts = {'shop': 0, 'clinic': 0, 'shelter': 0};
  for (final poi in places) {
    final name = switch (poi.category) {
      PoiCategory.medical => 'clinic',
      PoiCategory.shelter => 'shelter',
      final c when _shops.contains(c) => 'shop',
      _ => null,
    };
    if (name == null) continue;
    final arrives = arrivalAt(hazard, LatLng(poi.latitude, poi.longitude));
    if (arrives != null && !arrives.isAfter(at)) counts[name] = counts[name]! + 1;
  }
  return _counted(counts);
}

/// The answer for [hazard], still under the pin, at [at] on the dial.
///
/// [start] is when it happens: now, or the time it is planned for. [me] is
/// where you are, when that is known.
Statement describePlacing(
  Hazard hazard, {
  required DateTime at,
  required DateTime start,
  required Iterable<Poi> places,
  required String Function(DateTime) clock,
  LatLng? me,
}) {
  final type = hazard.type;
  final mine = me == null ? null : arrivalAt(hazard, me);
  final inIt = mine != null && !mine.isAfter(at);
  final state = inIt ? OutlookState.now : OutlookState.soon;
  final ahead = at.difference(start) >= const Duration(minutes: 1);

  if (driftUnknown(hazard)) {
    return Statement(
      'Which way is the wind blowing?',
      'Look at smoke, a flag or the trees. Drag the ring to the side the wind comes from, further out for stronger.',
      state,
    );
  }

  final yours = switch (mine) {
    null => null,
    _ when inIt && !mine.isAfter(start) => 'You are inside it from the start.',
    _ when inIt => 'You would be in it from ${clock(mine)}.',
    _ when mine.isBefore(start.add(outlookHorizon)) => 'It would reach you at about ${clock(mine)}.',
    _ => null,
  };

  if (hazard.tsunami case final tsunami?) {
    final km = tsunami.depth.speedKmh * at.difference(start).inSeconds / 3600;
    return Statement(
      ahead ? 'By ${clock(at)} the first wave could be ${formatDistance(km * 1000)} out' : 'The wave starts here',
      [
        if (yours != null) '$yours Only the coast and low ground near it are at risk.',
        if (yours == null) 'Only coasts and low ground near them are at risk.',
      ].join(),
      state,
    );
  }

  final reached = reachedBy(hazard, at, places);
  if (hazard.wind case final wind? when frontMetersPerHour(hazard) != null) {
    final what = driftName(type);
    return Statement(
      ahead
          ? 'By ${clock(at)} ${driftInSentence(type)} covers ${reached ?? 'no shops or clinics'}'
          : '$what starts here',
      [
        ?yours,
        'Wind from the ${wind.fromCompass}, ${wind.speedKmh.round()} km/h'
            '${wind.source == WindSource.forecast ? ' (forecast)' : ''}. Drag the ring if that\'s wrong.',
      ].join(' '),
      state,
    );
  }

  if (hazard.nuclear case final nuclear?) {
    return Statement(
      reached == null ? 'No shops or clinics in the danger area' : 'The danger area covers $reached',
      [
        ?yours,
        '${nuclear.yieldLabel}, ${nuclear.burst.label.toLowerCase()}. Change its size under Details.',
      ].join(' '),
      state,
    );
  }

  if (type == HazardType.emp) {
    return Statement(
      hazard.emp == null ? 'Did everything stop here?' : 'It could reach ${hazard.emp!.reachLabel} every way',
      hazard.emp == null
          ? 'Put the pin where it happened. A power cut alone is not a pulse: phones, radios and some cars stop too.'
          : 'Put the pin below the burst. Change its height under Details.',
      state,
    );
  }

  if (type == HazardType.noInternet) {
    return Statement(
      'No internet here?',
      'If this phone has none either, the report waits on it and goes out by itself, with the time it came back.',
      state,
    );
  }

  return Statement(
    reached == null || dangerZoneMeters(hazard) < 200 ? '${type.label} here?' : '${type.label} here, close to $reached',
    [
      ?yours,
      type == HazardType.earthquake
          ? 'Put the pin where you felt it.'
          : 'Move the map to put the pin exactly on it.',
    ].join(' '),
    state,
  );
}
