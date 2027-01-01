/// "Hey Google, take me to…": what was asked for by voice in the car.
///
/// The assistant turns the words into a link (see geo_link.dart) and the car
/// hands it over as it is. Everything is decided here; the car shows what
/// comes back.
library;

import 'package:latlong2/latlong.dart';

import '../links/geo_link.dart';
import '../voice/cues.dart' show DriveSound;
import '../voice/drive_voice.dart' show spokenDistance;
import '../voice/sayable.dart';
import 'car_link.dart';
import 'car_places.dart';

/// A page of the car's screen.
enum CarPage {
  /// The map, following you.
  map,

  /// The search, with [CarHeard.words] looked up.
  search,

  /// The same, for a stop on the trip that is on.
  addStop,

  /// The way to the place with the id [CarHeard.words], to be looked at first.
  plan,
  trip,
  report,

  /// One page back.
  back,
}

/// What the car shows for it: a page, and a line of words.
class CarHeard {
  const CarHeard({this.page, this.words = '', this.says, this.reported, this.kind});

  final CarPage? page;
  final String words;
  final String? says;

  /// What has been put on the map, to be taken back if it was misheard.
  final String? reported;

  /// Which kind that is, for its picture.
  final String? kind;

  Map<String, Object?> get values => {
    'page': ?page?.name,
    if (words.isNotEmpty) 'words': words,
    'says': ?says,
    'reported': ?reported,
    'kind': ?kind,
  };
}

class CarVoice {
  CarVoice(this.host, {required this.offer, required this.clock, required this.say});

  final CarHost host;

  /// Makes a position one that [host] can go to, and gives its id.
  final String Function(LatLng at, String name) offer;
  final String Function(DateTime) clock;

  /// Says something out loud. Whoever asks a question is looking at the road.
  final void Function(String) say;

  /// [search] is what the assistant calls it when nobody said to go there.
  Future<CarHeard> hear(String link, {bool search = false}) async {
    if (GeoLink.action(link) case (:final act, :final fields)) return _act(act, fields);
    final place = GeoLink.parse(link, search: search);
    if (place == null) return _tell(_cannot);
    return _go(place);
  }

  static const _cannot = "Holdfast can't do that yet.";

  CarHeard _tell(String words) {
    say(words);
    return CarHeard(says: words);
  }

  // --- Going somewhere

  Future<CarHeard> _go(GeoLink link) async {
    final words = searchWords(link.words);
    // A trip that is on ends only when somebody asks to go elsewhere, not for
    // a look at another place.
    final onTrip = host.scene().track != null;
    final looking = link.wish == GeoWish.look;
    if (onTrip && looking) {
      return words.isEmpty ? _tell('Ask to add it as a stop, or end the trip first.') : CarHeard(page: CarPage.addStop, words: words);
    }
    final String id, title;
    if (link.at case final at?) {
      title = words.isEmpty ? 'The place you asked for' : words;
      id = offer(at, title);
    } else {
      final (:places, problem: _) = await host.search(words, finished: true, near: link.near);
      final sure = theOne(words, places);
      if (sure == null) {
        // Not on this map: whoever sent it may have known where it is. To be
        // looked at, because it could also be no more than the area.
        if (link.near case final near? when places.isEmpty && !onTrip && _elsewhere(near)) {
          return CarHeard(page: CarPage.plan, words: offer(near, words));
        }
        // It might be another one of that name: to be picked, not guessed.
        final stop = onTrip && link.wish == GeoWish.addStop;
        return CarHeard(page: stop ? CarPage.addStop : CarPage.search, words: words);
      }
      (id: id, title: title, detail: _, icon: _) = sure;
    }
    switch (link.wish) {
      case GeoWish.look:
        return CarHeard(page: CarPage.plan, words: id);
      case GeoWish.addStop:
        final problem = await host.addStop(id);
        return _tell(problem ?? '$title is on your way now.');
      case GeoWish.go:
        final problem = await host.go(id);
        if (problem != null) return _tell(problem);
        final avoid = [
          if (link.avoid.contains('t')) 'tolls',
          if (link.avoid.contains('h')) 'highways',
          if (link.avoid.contains('f')) 'ferries',
        ].join(' or ');
        if (avoid.isEmpty) return const CarHeard(page: CarPage.map);
        // Shown only: the directions are being said already.
        return CarHeard(page: CarPage.map, says: "Holdfast can't avoid $avoid yet. Check the way before you follow it.");
    }
  }

  /// Not simply where you are.
  bool _elsewhere(LatLng at) {
    return const Distance().distance(host.scene().at, at) > 300;
  }

  /// "Restaurants nearby" is a search for restaurants: near is where it looks.
  static String searchWords(String asked) =>
      asked.replaceFirst(RegExp(r'\s+(nearby|near me|near here|close by|around here)\s*$', caseSensitive: false), '').trim();

  /// The place that is certainly meant, if one is: the only one that goes by
  /// just that name, in the town that was said.
  static CarPlace? theOne(String asked, List<CarPlace> found) {
    String plain(String s) => s.toLowerCase().replaceAll(RegExp(r"['’.]"), '').trim();
    final [name, ...rest] = plain(asked).split(',');
    final town = rest.firstOrNull?.trim() ?? '';
    final named = [
      for (final place in found)
        if (plain(place.title) == plain(asked) ||
            (plain(place.title) == name.trim() && town.isNotEmpty && plain(place.detail).contains(town)))
          place,
    ];
    // Your own Home comes before a shop called Home.
    for (final place in named) {
      if (place.icon == 'home' || place.icon == 'work' || place.icon == 'other') return place;
    }
    return named.length == 1 ? named.single : null;
  }

  // --- Everything else

  Future<CarHeard> _act(String act, Map<String, String> fields) async {
    if (act.startsWith('report_')) return _report(_reported(act, fields['hazard_type']));
    if (act.startsWith('avoid_') || act.startsWith('allow_')) {
      return _tell("Holdfast can't choose roads by tolls, ferries or highways yet.");
    }
    if (act.endsWith('_satellite')) return _tell('Holdfast has no satellite pictures.');
    if (act.endsWith('_traffic')) return _tell('Holdfast shows the traffic jams that people report, and nothing else.');
    switch (act) {
      case 'exit_navigation':
        await host.end();
        return const CarHeard(page: CarPage.map);
      case 'mute':
        await host.sound(DriveSound.off);
        return const CarHeard(says: 'Spoken directions are off.');
      case 'unmute':
        await host.sound(DriveSound.voice);
        return _tell('Spoken directions are on.');
      case 'follow_mode':
        return const CarHeard(page: CarPage.map);
      case 'go_back':
        return const CarHeard(page: CarPage.back);
      case 'show_alternates':
        return _tell('Holdfast shows one way: the quickest that keeps clear of hazards.');
      case 'route_overview':
        return host.scene().trip == null ? _tell(_noTrip) : const CarHeard(page: CarPage.trip);
      case 'eta' ||
          'time_to_destination' ||
          'distance_to_destination' ||
          'query_destination' ||
          'query_next_turn' ||
          'show_directions_list' ||
          'time_to_next_turn' ||
          'distance_to_next_turn':
        return _tell(_aboutTrip(act));
    }
    return _tell(_cannot);
  }

  static const _noTrip = 'No trip is on.';

  String _aboutTrip(String act) {
    final scene = host.scene(), progress = scene.progress;
    if (progress == null || scene.track == null) return _noTrip;
    final to = sayable(scene.destination) ?? 'the end';
    switch (act) {
      case 'query_destination':
        return 'You are going to $to.';
      case 'distance_to_destination':
        return '${spokenDistance(progress.remainingMeters)} to $to.';
      case 'eta' || 'time_to_destination':
        return 'You get to $to at ${clock(scene.now.add(progress.remaining))}, in ${spokenTime(progress.remaining)}.';
    }
    final next = progress.next;
    return next == null ? 'No more turns.' : 'In ${spokenDistance(progress.toNextMeters)}: ${next.step.spoken}.';
  }

  /// The kind of hazard that is meant (its name in [HazardType]), or null when
  /// Holdfast has none like it.
  static String? _reported(String act, String? type) => switch ((act, type)) {
    ('report_crash', _) => 'crash',
    ('report_police', _) => 'police',
    ('report_traffic', _) => 'trafficJam',
    ('report_road_closure', _) => 'roadBlocked',
    ('report_hazard', 'construction') => 'roadworks',
    ('report_hazard', 'flooding') => 'flood',
    ('report_hazard', 'fog' || 'hail' || 'ice' || 'snow' || 'weather') => 'roadWeather',
    ('report_hazard', 'animal' || 'object_on_road' || 'roadkill') => 'roadObject',
    ('report_hazard', 'vehicle') => 'stoppedVehicle',
    _ => null,
  };

  Future<CarHeard> _report(String? kind) async {
    final (:places, :problem) = await host.reportKinds();
    if (problem != null) return _tell(problem);
    final meant = [for (final place in places) if (place.id == kind) place].firstOrNull;
    // Something without a kind of its own: the driver picks the nearest to it.
    if (meant == null) return const CarHeard(page: CarPage.report);
    final failed = await host.report(meant.id);
    if (failed != null) return _tell(failed);
    say('${meant.title} reported.');
    return CarHeard(reported: meant.title, kind: meant.id);
  }
}

/// "12 minutes", "1 hour 5 minutes".
String spokenTime(Duration time) {
  final minutes = (time.inSeconds / 60).ceil().clamp(1, 1 << 30);
  String count(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';
  return [
    if (minutes >= 60) count(minutes ~/ 60, 'hour'),
    if (minutes % 60 > 0) count(minutes % 60, 'minute'),
  ].join(' ');
}
