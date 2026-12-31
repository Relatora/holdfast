/// The panel's answer, short enough for a car's card.
///
/// Android Auto gives the card one line for the title and two under it, and
/// cuts off whatever runs over: half of "seal the gaps with tape" helps
/// nobody. So the car has its own wording, checked against the room there
/// is (test/car/car_text_test.dart), and the phone keeps the full sentence.
///
/// Plain Dart. The rules of lib/outlook/outlook_text.dart hold here too: a
/// report nobody has confirmed says so, and advice is for the next minute.
library;

import '../hazards/effects/danger_zone.dart';
import '../hazards/effects/distant.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/poi.dart' show formatDistance;
import '../weather/weather_alert.dart';

/// Letters that fit across the card, measured on Google's in-car emulator
/// with a little to spare.
const carLineLength = 26;

/// Lines under the title.
const carDetailLines = 2;

/// How many lines [text] takes when broken between words, as the car does.
int carLines(String text) {
  var lines = 1, used = 0;
  for (final word in text.split(' ')) {
    if (used > 0 && used + 1 + word.length > carLineLength) {
      lines++;
      used = word.length;
    } else {
      used += (used > 0 ? 1 : 0) + word.length;
    }
  }
  return lines;
}

/// The sentences that fit, most important first. A sentence is shown whole
/// or not at all.
String _fit(List<String> sentences) {
  var text = sentences.firstOrNull ?? '';
  for (final more in sentences.skip(1)) {
    if (carLines('$text $more') <= carDetailLines) text = '$text $more';
  }
  return text;
}

String _capital(String text) => text[0].toUpperCase() + text.substring(1);

/// "chemical cloud", "smoke": what reaches you, without its article.
String _drift(HazardType type) => driftInSentence(type).replaceFirst('the ', '');

/// [adviceFor], in half the words.
String carAdviceFor(HazardType type) => switch (type) {
  HazardType.fire => 'Get indoors. Leave if the fire nears.',
  HazardType.gasLeak => 'Go upwind. No flames, no calls.',
  HazardType.chemicalSpill => 'Get indoors, shut windows and vents.',
  HazardType.radiation || HazardType.nuclearDetonation => 'Get deep inside a solid building.',
  HazardType.leadDust => 'Stay indoors, windows shut.',
  HazardType.volcanicAsh => 'Get indoors. Ash stalls engines.',
  HazardType.volcanicEruption => 'Leave now. Keep out of valleys.',
  HazardType.earthquake => 'Stop clear of bridges.',
  HazardType.lava => 'Leave now, uphill and away.',
  HazardType.flood => 'Go higher. Don\'t drive into water.',
  HazardType.tsunami => 'Get to high ground and stay there.',
  HazardType.powerLines => 'Stay 10 m back. Touch nothing.',
  HazardType.structuralCollapse => 'Keep clear of anything leaning.',
  HazardType.unrest => 'Take another street.',
  HazardType.roadBlocked => 'Take another way round.',
  HazardType.police => 'Keep clear. Do as officers say.',
  HazardType.peopleHurt => 'Call for help. Stop only if safe.',
  HazardType.contaminatedWater => 'Don\'t drink the tap water.',
  HazardType.emp => 'Traffic lights may be out.',
  HazardType.noInternet => 'Calls may still work.',
  HazardType.trafficJam => 'Slow down early.',
  HazardType.crash => 'Slow down. Leave room for help.',
  HazardType.stoppedVehicle => 'Slow down and move over.',
  HazardType.roadObject => 'Slow down and watch the road.',
  HazardType.roadworks => 'Slow down. Watch for workers.',
  HazardType.roadWeather => 'Slow down and keep your distance.',
  HazardType.other => 'Keep clear.',
};

/// Never later than it is: "2 h" for 2 h 50 min.
String _ahead(Duration d) => d.inMinutes >= 60 ? '${d.inHours} h' : formatAhead(d);

/// What [describe] says about now and where you are, for the car.
Statement describeForCar(Outlook outlook, {required String Function(DateTime) clock}) {
  final now = outlook.now, state = outlook.stateAt(now);
  List<String> unsure(Threat threat) => [
    if (threat.hazard.isDemo)
      'Only a demo.'
    else if (!threat.confirmed)
      'Not confirmed.'
    else if (threat.hazard.wind?.source == WindSource.estimate)
      'Estimated.',
  ];

  if (state == OutlookState.now) {
    final inside = outlook.here(now);
    final threat = inside.first;
    final type = threat.hazard.type;
    final drifted = threat.metersAway > dangerZoneMeters(threat.hazard);
    return Statement(
      switch (type) {
        HazardType.tsunami when drifted => 'First wave may be here',
        _ when drifted && threat.hazard.wind?.source == WindSource.estimate => '${_capital(_drift(type))} likely here',
        _ when drifted => 'In the ${_drift(type)}',
        // Inside a circle as large as it, which is not where it is.
        _ when threat.hazard.wildfire != null && threat.metersAway > avoidRadiusMeters(type) => 'Wildfire may be here',
        _ when threat.hazard.eruption != null => 'Volcano ${formatDistance(threat.metersAway)} away',
        _ => '${type.label} here',
      },
      _fit([
        if (threat.hazard.eruption?.erupting ?? true) carAdviceFor(type) else 'It could erupt. Obey closures.',
        ...unsure(threat),
        if (inside.length > 1) '${inside.length - 1} more here.',
      ]),
      state,
    );
  }

  if (outlook.first case final first?) {
    final type = first.hazard.type;
    final arrives = first.arrives!;
    final left = _ahead(arrives.difference(now)), at = clock(arrives);
    if (type == HazardType.tsunami) {
      return Statement('First wave in $left', _fit(['Go high by about $at.', ...unsure(first)]), state);
    }
    final planned =
        frontMetersPerHour(first.hazard) == null ||
        first.hazard.startsAt?.isAfter(now) == true && first.metersAway <= dangerZoneMeters(first.hazard);
    if (!planned) {
      return Statement(
        '${_capital(_drift(type))} in $left',
        _fit(['Leave before $at or go indoors.', ...unsure(first)]),
        state,
      );
    }
    final title = '${type.label} in $left';
    return title.length <= carLineLength
        ? Statement(title, _fit(['Planned for $at. Leave now.', ...unsure(first)]), state)
        // Too long a name for beside the time, so it goes underneath.
        : Statement('Danger in $left', _fit(['${type.label}. Leave now.', ...unsure(first)]), state);
  }

  if (outlook.pulse(now) case final threat?) {
    return Statement('Electromagnetic pulse', _fit([carAdviceFor(HazardType.emp), ...unsure(threat)]), state);
  }

  if (outlook.quake(now) case final threat?) {
    final near = threat.metersAway < 1000;
    return Statement(
      near ? 'Earthquake here' : 'Earthquake ${formatDistance(threat.metersAway)} away',
      _fit([
        if (threat.hazard.quake?.mayRaiseTsunami ?? false)
          'By the coast? Go high.'
        else
          carAdviceFor(threat.hazard.type),
        ...unsure(threat),
        'Expect aftershocks.',
      ]),
      state,
    );
  }

  if (outlook.uncertain case final threat?) {
    return Statement(
      '${_capital(_drift(threat.hazard.type))} may come',
      _fit([
        '${formatDistance(threat.metersAway)} away, ${threat.hazard.eruption == null ? 'wind unknown' : 'mostly high up'}.',
        ...unsure(threat),
      ]),
      state,
    );
  }

  final nearest = outlook.nearest;
  if (nearest == null) return Statement('All clear around you', 'No hazards reported on your map.', state);
  if (nearest.metersAway > nearbyNewsMeters) {
    return Statement('All clear around you', 'Nothing within ${formatDistance(nearbyNewsMeters)}.', state);
  }
  final passes = frontMetersPerHour(nearest.hazard) != null && nearest.hazard.type != HazardType.tsunami;
  final goes = !passes
      ? ''
      : staysClose(nearest.hazard)
      ? ', hardly drifting'
      : ', drifting clear';
  return Statement(
    'All clear around you',
    '${nearest.hazard.kindLabel} ${formatDistance(nearest.metersAway)} away$goes.',
    state,
  );
}

/// What to do about [alert] behind the wheel. Its own advice runs to
/// paragraphs, most of it for people at home.
String _carAdviceForWeather(WeatherAlert alert) {
  final name = alert.name.toLowerCase();
  // The start of a word: there is "ice" in "911 service" too.
  bool about(List<String> words) => name.contains(RegExp('\\b(?:${words.join('|')})'));
  return switch (null) {
    _ when alert.solar => 'GPS may be off. Trust the signs.',
    _ when about(['tsunami', 'surge']) => 'Get to high ground.',
    _ when about(['evacuation']) => 'Leave the area now.',
    _ when about(['chemical', 'biological', 'hazardous materials', 'radiolog', 'nuclear']) => 'Windows up, fan off.',
    _ when about(['flood', 'dam ', 'overland']) => 'Don\'t drive into water.',
    _ when about(['tornado', 'extreme wind', 'thunderstorm']) => 'Get into a solid building.',
    _ when about(['snow', 'winter', 'blizzard', 'ice', 'freezing', 'squall']) => 'Get off the road if you can.',
    _ when about(['wind', 'hurricane', 'tropical']) => 'Slow down. Watch for debris.',
    _ => 'Take care on the road.',
  };
}

/// [withWeather], for the car.
Statement withWeatherForCar(
  Statement says,
  WeatherAlert? lead, {
  required DateTime now,
  required String Function(DateTime) clock,
}) {
  if (lead == null || !alertLeads(lead, says, now)) return says;
  final hours = _capital(alertHours(lead, now, clock)), advice = _carAdviceForWeather(lead);
  // A forecast of the sun is good to the day, not the hour. What it does to
  // the map on this screen matters more.
  if (lead.solar) {
    final name = lead.name.replaceFirst(RegExp(r' \(G\d\)'), '');
    final short = name.length <= carLineLength ? name : 'Solar storm expected';
    return Statement(short, _fit([advice, '$hours.']), alertState(lead, now));
  }
  if (lead.name.length <= carLineLength) return Statement(lead.name, _fit(['$hours.', advice]), alertState(lead, now));
  // "Severe thunderstorm", and the rest underneath.
  final short = lead.name.replaceFirst(RegExp(r' (warning|emergency)$'), '');
  return Statement(
    short.length <= carLineLength ? short : 'Weather warning',
    _fit(['Warning ${alertHours(lead, now, clock)}.', advice]),
    alertState(lead, now),
  );
}

/// The end of a trip. [clearOf] is the hazard you drove out of, if any.
Statement arrivedForCar(String destination, {HazardType? clearOf, required OutlookState state}) => Statement(
  'You\'ve arrived',
  _fit([if (clearOf != null) 'Clear of ${driftInSentence(clearOf)}.', if (destination.isNotEmpty) '$destination.']),
  state,
);

const lostForCar = Statement('Lost your position', 'Check your phone once you have stopped.', OutlookState.soon);

/// Nothing is saved on the phone yet, so there is no road to draw.
const noMapForCar = Statement('No map here yet', 'Once stopped, save this area on your phone.', OutlookState.soon);

/// Before the first position. The phone answers for the middle of its map
/// until then, which in a car would be about somewhere else.
const findingForCar = Statement(
  'Finding where you are',
  'Taking long? Check your phone once stopped.',
  OutlookState.soon,
);
