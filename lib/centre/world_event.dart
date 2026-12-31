/// One large hazard somewhere in the world, as the command centre knows it,
/// and the words for it.
///
/// Not a [Hazard]: those are what warnings and directions come from. These
/// are for looking at (server/world.go says why they are kept apart).
/// People's reports and the fire agencies' fires are hazards already, and
/// are shown here through [WorldEvent.ofHazard].
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../weather/solar_storm.dart' show StormLevel;
import 'globe/globe_view.dart';

/// The kinds the centre tells apart, in the order they start in.
enum WorldKind {
  quake('Earthquakes', Icons.sensors_rounded, Color(0xFFFFB627), Color(0xFFA86400),
      'Expect aftershocks. Stay out of damaged buildings.'),
  eruption('Eruptions', Icons.volcano_rounded, Color(0xFFFF6F52), Color(0xFFC3371A),
      'Stay out of the closed zone. Ash can ground flights far downwind.'),
  tsunami('Tsunamis', Icons.tsunami_rounded, Color(0xFF35D9E0), Color(0xFF006F78),
      'On that coast, do what local officials say. Waves can keep coming for hours, and the first is often not the '
      'largest.'),
  nuclear('Nuclear power stations', Icons.factory_rounded, Color(0xFFFFE93D), Color(0xFF6E6200),
      'If you are there, get inside, shut the doors and windows, and do what local officials say. They may tell some '
      'areas to leave.'),
  storm('Storms', Icons.cyclone_rounded, Color(0xFF9FDCFF), Color(0xFF0F6A99),
      'Finish getting ready before the wind rises, and stay away from the coast.'),
  flood('Floods', Icons.flood_rounded, Color(0xFF5AB4FF), Color(0xFF1160B0),
      'Don’t walk or drive through moving water.'),
  fire('Wildfires', Icons.local_fire_department_rounded, Color(0xFFFF9548), Color(0xFFB54A00),
      'Smoke travels much further than the flames.'),
  drought('Droughts', Icons.grass_rounded, Color(0xFFE2C98F), Color(0xFF7A5D1D),
      'Slow, but serious for water and crops.'),
  outage('Internet outages', Icons.wifi_off_rounded, Color(0xFFC3B5FF), Color(0xFF5A3FC0),
      'Card payments may be down too. Calls and texts may still work.'),
  weather('Severe weather', Icons.thunderstorm_rounded, Color(0xFFE9EEF6), Color(0xFF46566A),
      'Alerts differ from one county to the next. If you are there, look at the ones for your own place.'),
  iceberg('Icebergs', Icons.landscape_rounded, Color(0xFFB4F1FF), Color(0xFF14708A),
      'For planning, not for navigation. Only the largest around Antarctica are here, and smaller pieces drift around '
      'them unseen.'),
  solar('Solar storms', Icons.flare_rounded, Color(0xFFD4F55B), Color(0xFF557000),
      'It can’t hurt you. Power lines, GPS and long-range radio feel it.'),
  people('People’s reports', Icons.person_pin_circle_rounded, Color(0xFFA6DCC2), Color(0xFF1E6D4B),
      'Reported by people nearby.');

  const WorldKind(this.plural, this.icon, this.onDark, this.onLight, this.advice);

  final String plural;
  final IconData icon;

  /// Its colour on the dark globe, and on the light one.
  final Color onDark, onLight;

  /// What to know about any of them.
  final String advice;
}

@immutable
class WorldEvent {
  const WorldEvent({
    required this.id,
    required this.kind,
    required this.name,
    required this.lat,
    required this.lon,
    required this.level,
    required this.from,
    required this.at,
    this.till,
    this.facts = const {},
    this.url,
    this.source = '',
    this.hazard,
    this.confirmed = true,
  });

  /// One of the server's events, or null for one this app can't read: a kind
  /// from after it was built, or numbers that make no sense.
  static WorldEvent? fromJson(Object? json, {String source = ''}) {
    if (json case {
      'id': final String id,
      'kind': final String kind,
      'name': final String name,
      'lat': final num lat,
      'lon': final num lon,
      'from': final String from,
      'at': final String at,
    }) {
      final known = WorldKind.values.asNameMap()[kind];
      final start = DateTime.tryParse(from), last = DateTime.tryParse(at);
      if (known == null || known == WorldKind.people || start == null || last == null) return null;
      if (lat.abs() > 90 || lon.abs() > 180) return null;
      return WorldEvent(
        id: id,
        kind: known,
        name: name,
        lat: lat.toDouble(),
        lon: lon.toDouble(),
        level: switch (json['level']) { final num n => n.toInt().clamp(1, 3), _ => 1 },
        from: start,
        at: last,
        till: switch (json['till']) { final String t => DateTime.tryParse(t), _ => null },
        facts: switch (json['facts']) { final Map facts => facts.cast<String, Object?>(), _ => const {} },
        url: switch (json['url']) { final String u => Uri.tryParse(u), _ => null },
        // Some kinds have more than one source.
        source: switch (json['source']) { final String own => own, _ => source },
      );
    }
    return null;
  }

  /// A report from the map, or a fire from one of the agencies.
  factory WorldEvent.ofHazard(Hazard hazard, {required bool confirmed}) {
    final fire = hazard.official && hazard.type == HazardType.fire;
    return WorldEvent(
      id: hazard.id,
      kind: fire ? WorldKind.fire : WorldKind.people,
      name: hazard.label,
      lat: hazard.latitude,
      lon: hazard.longitude,
      level: hazard.severity == HazardSeverity.extreme ? 2 : 1,
      from: hazard.reportedAt,
      at: hazard.reportedAt,
      facts: {
        if (hazard.wildfire case final f?) 'hectares': f.hectares,
        if (hazard.description.isNotEmpty) 'said': hazard.description,
      },
      url: hazard.source?.url,
      source: hazard.source?.name ?? 'People’s reports',
      hazard: hazard,
      confirmed: confirmed,
    );
  }

  final String id;
  final WorldKind kind;

  /// Of the storm or the volcano, what was reported, or where it is.
  final String name;
  final double lat, lon;

  /// 1 to 3, how much it matters.
  final int level;

  final DateTime from, at;

  /// When it was over; null while it goes on. Earthquakes have none.
  final DateTime? till;
  final Map<String, Object?> facts;

  /// To read more.
  final Uri? url;
  final String source;

  /// The report on the map this is, if it is one.
  final Hazard? hazard;

  /// Others have seen it too. Always so for what an agency says.
  final bool confirmed;

  bool get official => kind != WorldKind.people;

  /// Whether it is somewhere. A solar storm is all around both poles, a mark
  /// for fifty weather alerts is only in the middle of them, one for a nuclear
  /// plant in the middle of a county, and an iceberg has drifted on: none has
  /// a spot on a street map to open. The alerts for the place looked at are
  /// there anyway.
  bool get isPlace =>
      kind != WorldKind.solar && kind != WorldKind.iceberg && kind != WorldKind.nuclear && alerts == 0;

  /// Of a volcano that has been erupting for months or years, with pauses:
  /// the year it began. It is no news, and its [at] is the last day somebody
  /// is known to have seen it.
  int? get sinceYear => _number('sinceYear')?.toInt();

  /// How strong a solar storm got, on NOAA's scale.
  StormLevel? get solarLevel => StormLevel.of(_number('g')?.toInt() ?? 0);

  /// How many it stands for.
  int get count => 1;

  double? _number(String fact) => switch (facts[fact]) { final num n => n.toDouble(), _ => null };
  double? get magnitude => _number('magnitude');
  double? get hectares => _number('hectares');

  /// Whether it belongs on the globe at [time]. An earthquake is over in a
  /// minute, and stays for as long as the picture goes back: what it did is
  /// not over.
  bool showsAt(DateTime time) => !from.isAfter(time) && (till == null || till!.isAfter(time));

  /// The small earthquakes there are a dozen of every day.
  bool get isMinor => kind == WorldKind.quake && level == 1;

  /// It is as serious as it gets, and still is: an earthquake of days ago
  /// is news no more, however strong it was.
  bool isUrgent(DateTime now) =>
      level == 3 && (kind != WorldKind.quake || now.difference(from) < const Duration(days: 1));

  /// Of a tsunami: warning, threat, advisory, watch, or open while nobody
  /// knows yet. The gravest there was, once it is over.
  String get _state => switch (facts['state']) { final String s => s, _ => '' };

  String get title => switch (kind) {
    WorldKind.tsunami => switch (_state) {
      'warning' || 'threat' || 'advisory' || 'watch' => 'Tsunami $_state, $name',
      _ => 'Possible tsunami, $name',
    },
    WorldKind.nuclear => [_what ?? 'Nuclear power station in trouble', if (name.isNotEmpty) name].join(', '),
    WorldKind.quake => 'Magnitude ${magnitude?.toStringAsFixed(1) ?? 'unknown'}',
    WorldKind.eruption => name.ifEmpty('A volcano'),
    WorldKind.iceberg => 'Iceberg $name'.trim(),
    WorldKind.people => name,
    WorldKind.storm => 'Cyclone $name'.trim(),
    WorldKind.flood => alerts > 0 ? _alerts : _in('Flood'),
    WorldKind.weather => _alerts,
    WorldKind.drought => _in('Drought'),
    WorldKind.fire => hazard == null ? _in('Large fire') : name,
    WorldKind.outage => _in('Internet outage'),
    WorldKind.solar => switch (solarLevel) {
      final level? => '${level.word} solar storm (${level.code})',
      null => 'Solar storm',
    },
  };

  /// How many official weather alerts it stands for.
  int get alerts => _number('alerts')?.toInt() ?? 0;

  /// The name its agency gives it.
  String? get _what => switch (facts['what']) { final String w => w, _ => null };

  /// "High wind warnings, Oregon and 2 more".
  String get _alerts {
    final what = _what ?? 'Weather alert';
    final places = [for (final p in name.split(', ')) if (p.isNotEmpty) p];
    final where = switch (places) {
      [] => '',
      [final one] => ', $one',
      [final one, final two] => ', $one and $two',
      [final one, ...] => ', $one and ${places.length - 1} more',
    };
    return '$what${alerts < 2 ? '' : what.endsWith('ch') ? 'es' : 's'}$where'; // watches, warnings
  }

  String get _alertsDetail {
    final until = switch (facts['until']) { final String t => DateTime.tryParse(t), _ => null };
    return [
      if (alerts < 2) 'One official alert' else '$alerts official alerts',
      if (until != null) '${alerts < 2 ? '' : 'the last '}until ${dayAndMonth(until)} ${utcClock(until)} UTC',
      if (name.split(', ') case final places when places.length > 2)
        'for ${places.take(places.length - 1).join(', ')} and ${places.last}',
    ].join(', ');
  }

  /// The title, for where it stands beside the mark and everybody sees where
  /// that is.
  String get short => alerts > 0 ? title.split(', ').first : title;

  String _in(String what) {
    final places = name.split(', ');
    if (name.isEmpty) return what;
    return places.length > 2 ? '$what across ${places.length} countries' : '$what in ${places.join(' and ')}';
  }

  /// What is known about it, in a line.
  String get detail {
    switch (kind) {
      case WorldKind.quake:
        final depth = _number('depthKm');
        return [name, if (depth != null) '${depth.round()} km deep'].join(', ');
      case WorldKind.eruption when sinceYear != null:
        // Yasur has been at it since before Captain Cook came by.
        final since = sinceYear! < 1800 ? 'for centuries' : 'since $sinceYear';
        return 'Erupting on and off $since';
      case WorldKind.eruption:
        final top = _number('ashTopM'), moves = _compass[facts['ashMoves']];
        return [
          if (top != null) 'Ash up to ${(top / 1000).toStringAsFixed(1)} km${moves == null ? '' : ', drifting $moves'}',
          if (facts['alert'] case final String alert) 'USGS alert level $alert',
        ].join('. ').ifEmpty('Erupting');
      case WorldKind.iceberg:
        final long = _number('longKm'), wide = _number('wideKm'), area = _number('areaKm2');
        return [
          if (long != null && wide != null) '${long.round()} by ${wide.round()} km',
          if (area != null) '${withCommas(area)} km² of ice',
        ].join(', ').ifEmpty('Large enough to have a name');
      case WorldKind.storm:
        final wind = _number('windKmh'), near = facts['near'];
        return [
          if (wind != null && wind > 0) 'Winds up to ${wind.round()} km/h' else 'Tropical cyclone',
          if (near is String && near.isNotEmpty) 'near $near',
        ].join(', ');
      case WorldKind.flood:
        return alerts > 0 ? _alertsDetail : 'Flooding reported';
      case WorldKind.weather:
        return _alertsDetail;
      case WorldKind.nuclear:
        final until = switch (facts['until']) { final String t => DateTime.tryParse(t), _ => null };
        return [
          if (facts['area'] case final String area when area.isNotEmpty) 'For $area' else 'An official warning',
          if (until != null) 'until ${dayAndMonth(until)} ${utcClock(until)} UTC, or longer',
        ].join(', ');
      case WorldKind.drought:
        final area = _number('areaKm2'), places = name.split(', ');
        return [
          if (area != null && area > 0) '${withCommas(area)} km² affected',
          if (places.length > 2) 'including ${places.take(3).join(', ')}',
        ].join(', ').ifEmpty('Crops and water affected');
      case WorldKind.fire:
        return hectares == null || hectares == 0 ? 'Burning' : '${withCommas(hectares!)} hectares burnt';
      case WorldKind.outage:
        final left = _number('left'), least = _number('least');
        if (till != null) return least == null ? 'Back again' : 'Back again. At worst ${least.round()}% was reachable';
        return left == null ? 'Much of it can’t be reached' : 'Only ${left.round()}% of its usual networks can be reached';
      case WorldKind.tsunami:
        return [
          if (magnitude case final m?) 'After a magnitude ${m.toStringAsFixed(1)} earthquake',
          // The centres' words where there are any, and never an all-clear
          // of our own: that is for the officials on that coast.
          switch (facts['ended']) {
            'cancelled' => 'Cancelled by the warning centre. Local officials say when it is safe to go back',
            'passed' => 'The warning centre says the threat has passed. Local officials say when it is safe to go back',
            'silent' => 'No newer word from the warning centre. Local officials know more',
            _ => switch (facts['says']) {
              final String says => says.endsWith('.') ? says.substring(0, says.length - 1) : says,
              _ => switch (_state) {
                'open' => 'The warning centre is still working out whether there is one',
                'watch' => 'The warning centre says one may come',
                _ => 'Dangerous waves are possible on coasts nearby',
              },
            },
          },
        ].join('. ');
      case WorldKind.solar:
        final felt = switch (solarLevel) {
          StormLevel.g5 || StormLevel.g4 => 'Power cuts are possible, and GPS and radio can fail',
          StormLevel.g3 => 'Lights may flicker, and GPS and radio may be less reliable',
          _ => 'Northern and southern lights, further from the poles than usual',
        };
        return till == null ? felt : 'Over. $felt while it lasted';
      case WorldKind.people:
        return switch (facts['said']) {
          final String said => said,
          _ => confirmed ? 'Confirmed by people nearby' : 'Reported by one person',
        };
    }
  }

  /// How long ago, or since when, seen from [now].
  String when(DateTime now) => switch (kind) {
    WorldKind.quake || WorldKind.people => ago(now.difference(from)),
    // Most last hours, so the day alone says little.
    WorldKind.tsunami || WorldKind.outage || WorldKind.nuclear => 'Began ${ago(now.difference(from)).toLowerCase()}',
    WorldKind.iceberg => 'Last seen ${dayAndMonth(at)}',
    WorldKind.eruption when sinceYear != null => 'Last confirmed ${dayAndMonth(at)}',
    // Since the picture begins, for all it can say.
    WorldKind.eruption when now.difference(from).inDays >= 6 => 'For a week or longer',
    _ => 'Since ${dayAndMonth(from)}',
  };

  /// How much it asks for attention, for the order of lists: the strong and
  /// the recent first.
  double rank(DateTime now) => switch (kind) {
    WorldKind.quake =>
      (magnitude ?? 0) * 13 + (level - 1) * 4 - math.max(0, now.difference(from).inMinutes) / 1440 * 8,
    WorldKind.tsunami => 85 + level * 12,
    WorldKind.nuclear => 80 + level * 12,
    WorldKind.storm => 70 + level * 8,
    WorldKind.eruption => sinceYear != null ? 36 : 50 + level * 10,
    WorldKind.drought => 40 + level * 5,
    // A river over its banks is not a country under water.
    WorldKind.flood => (alerts > 0 ? 26 : 35) + level * 12,
    WorldKind.outage => 44 + level * 12,
    WorldKind.fire => 38 + level * 6,
    WorldKind.weather => 30 + level * 9 + math.min(6, alerts / 8),
    WorldKind.solar => 34 + level * 12,
    // They are always there, and far from nearly everybody.
    WorldKind.iceberg => 8 + level * 4,
    WorldKind.people => 36 + level * 6 + (confirmed ? 4 : 0),
  };
}

/// Fires close enough together to be one mark on a globe.
class FireGroup {
  FireGroup(this.fires) : id = 'fires:${fires.map((f) => f.id).reduce((a, b) => a.compareTo(b) < 0 ? a : b)}';

  final List<WorldEvent> fires;
  final String id;

  /// The group as it was at [time]: one event for however many of its fires
  /// were burning, or null for none.
  WorldEvent? at(DateTime time) {
    final on = [for (final f in fires) if (f.showsAt(time)) f];
    if (on.length < 2) return on.firstOrNull;
    // Each country as often as it has fires, the most first.
    final countries = <String, int>{};
    for (final f in on.where((f) => f.hazard == null)) {
      final country = f.name.split(', ').first;
      countries[country] = (countries[country] ?? 0) + 1;
    }
    final most = (countries.entries.toList()..sort((a, b) => b.value - a.value)).take(3).map((e) => e.key).join(', ');
    final lon = on.first.lon;
    return _FireGroupEvent(
      id: id,
      count: on.length,
      countries: most,
      name: most,
      lat: on.fold(0.0, (sum, f) => sum + f.lat) / on.length,
      lon: lonFrom(lon + on.fold(0.0, (sum, f) => sum + lonFrom(f.lon, lon)) / on.length, 0),
      level: on.length > 9 ? 2 : on.map((f) => f.level).reduce(math.max),
      from: on.map((f) => f.from).reduce((a, b) => a.isBefore(b) ? a : b),
      at: on.map((f) => f.at).reduce((a, b) => a.isAfter(b) ? a : b),
      facts: {'hectares': on.fold<double>(0, (sum, f) => sum + (f.hectares ?? 0))},
      url: on.map((f) => f.url).nonNulls.firstOrNull,
      source: {for (final f in on) f.source}.join(', '),
    );
  }

  /// How close, in degrees.
  static const _near = 6.0;

  /// How close to an agency's fire, in degrees, one from the worldwide list
  /// is taken for the same fire seen by a satellite.
  static const _same = 0.25;

  /// Puts [fires] into groups, the thickest first. Those of [agencies] come
  /// before what the worldwide list has on the same spot.
  static List<FireGroup> of(List<WorldEvent> fires, {List<WorldEvent> agencies = const []}) {
    bool within(WorldEvent a, WorldEvent b, double degrees) =>
        (a.lat - b.lat).abs() < degrees && lonFrom(a.lon, b.lon).abs() < degrees;
    final left = {
      ...agencies,
      ...fires.where((f) => !agencies.any((a) => within(a, f, _same))),
    };
    final near = {for (final a in left) a: [for (final b in left) if (within(a, b, _near)) b]};
    final groups = <FireGroup>[];
    while (left.isNotEmpty) {
      var best = const <WorldEvent>[];
      for (final f in left) {
        if (near[f]!.length <= best.length) continue; // can't have more left than it had
        final here = near[f]!.where(left.contains).toList();
        near[f] = here;
        if (here.length > best.length) best = here;
      }
      left.removeAll(best);
      groups.add(FireGroup(best));
    }
    return groups;
  }
}

class _FireGroupEvent extends WorldEvent {
  const _FireGroupEvent({
    required super.id,
    required this.count,
    required this.countries,
    required super.name,
    required super.lat,
    required super.lon,
    required super.level,
    required super.from,
    required super.at,
    required super.facts,
    required super.url,
    required super.source,
  }) : super(kind: WorldKind.fire);

  @override
  final int count;
  final String countries;

  @override
  String get title => '$count large fires';

  @override
  String get detail => [
    if (countries.isNotEmpty) countries,
    if (hectares case final h? when h > 0) '${withCommas(h)} hectares burnt',
  ].join(', ');

  @override
  double rank(DateTime now) => 38 + math.min(28, count).toDouble();
}

const _compass = {
  'N': 'north', 'NNE': 'north-east', 'NE': 'north-east', 'ENE': 'north-east',
  'E': 'east', 'ESE': 'south-east', 'SE': 'south-east', 'SSE': 'south-east',
  'S': 'south', 'SSW': 'south-west', 'SW': 'south-west', 'WSW': 'south-west',
  'W': 'west', 'WNW': 'north-west', 'NW': 'north-west', 'NNW': 'north-west',
};

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "23 Dec", by the world's clock.
String dayAndMonth(DateTime at) => '${at.toUtc().day} ${_months[at.toUtc().month - 1]}';

/// "14:05", by the world's clock.
String utcClock(DateTime at) {
  final u = at.toUtc();
  return '${'${u.hour}'.padLeft(2, '0')}:${'${u.minute}'.padLeft(2, '0')}';
}

/// "12,345".
String withCommas(num n) =>
    n.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

String ago(Duration since) {
  String of(int n, String what) => '$n $what${n == 1 ? '' : 's'} ago';
  if (since.inMinutes < 1) return 'Just now';
  if (since.inMinutes < 60) return of(since.inMinutes, 'minute');
  if (since.inHours < 36) return of(since.inHours, 'hour');
  return of((since.inHours / 24).round(), 'day');
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
