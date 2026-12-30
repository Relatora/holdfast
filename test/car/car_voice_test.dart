import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_frame.dart';
import 'package:holdfast/car/car_link.dart';
import 'package:holdfast/car/car_places.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/car/car_voice.dart';
import 'package:holdfast/voice/cues.dart' show DriveSound;
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/router.dart';
import 'package:latlong2/latlong.dart';

import '../routing/router_test.dart' show ne, routerFor, sw, town;

/// A phone that finds [found] and writes down what it is asked to do.
class _Host implements CarHost {
  List<CarPlace> found = [];
  final asked = <String>[];
  String? problem;
  CarScene now = CarScene(at: sw, known: true, says: lostForCar, hazards: const [], now: DateTime.utc(2026, 6, 1, 18));

  Future<String?> _did(String what) async {
    asked.add(what);
    return problem;
  }

  @override
  CarScene scene() => now;
  @override
  Future<({List<CarPlace> places, String? problem})> search(String query, {required bool finished, LatLng? near}) async {
    asked.add(near == null ? 'search $query' : 'search $query near ${near.latitude}');
    return (places: found, problem: null);
  }

  @override
  Future<String?> go(String placeId) => _did('go $placeId');
  @override
  Future<String?> addStop(String placeId) => _did('addStop $placeId');
  @override
  Future<String?> report(String kind) => _did('report $kind');
  @override
  Future<String?> sound([DriveSound? how]) => _did('sound ${how?.name}');
  @override
  Future<String?> end() => _did('end');
  @override
  Future<String?> pause() => _did('pause');
  @override
  Future<String?> detour({required bool go}) => _did('detour $go');
  @override
  Future<String?> closing({required bool go}) => _did('closing $go');
  @override
  Future<String?> takeWay(int way) => _did('takeWay $way');
  @override
  Future<({List<CarPlace> places, String? problem})> reportKinds() async => (
    places: [
      for (final type in [HazardType.crash, HazardType.police, HazardType.flood, HazardType.roadObject])
        (id: type.name, title: type.label, detail: '', icon: type.name),
    ],
    problem: null,
  );

  @override
  Listenable get changes => throw UnimplementedError();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

CarPlace _place(String id, String title, {String detail = '1 km', String icon = 'address'}) =>
    (id: id, title: title, detail: detail, icon: icon);

void main() {
  late _Host host;
  late List<String> said;
  late CarVoice voice;

  setUp(() {
    host = _Host();
    said = [];
    voice = CarVoice(
      host,
      offer: (at, name) => 'at:${at.latitude}|$name',
      clock: (t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
      say: said.add,
    );
  });

  test('"take me home" sets off', () async {
    host.found = [_place('home', 'Home', icon: 'home'), _place('x', 'Home Depot'), _place('y', 'Home', icon: 'hardware')];
    final heard = await voice.hear('geo:0,0?q=home');
    expect(host.asked, ['search home', 'go home']);
    expect(heard.values, {'page': 'map'});
    expect(said, isEmpty, reason: 'the directions speak for themselves');
  });

  test('a name that several places have is picked, not guessed', () async {
    host.found = [_place('a', 'Main Street', detail: 'Sarnia'), _place('b', 'Main Street', detail: 'Corunna')];
    final heard = await voice.hear('geo:0,0?q=Main+Street');
    expect(host.asked, ['search Main Street']);
    expect(heard.values, {'page': 'search', 'words': 'Main Street'});
    await voice.hear('geo:0,0?q=Main+Street,+Corunna');
    expect(host.asked.last, 'go b');
  });

  test('a place in another town is not the one that was meant', () async {
    host.found = [_place('a', 'Walmart', detail: 'Big store, 2 km')];
    expect((await voice.hear('geo:0,0?q=Walmart,+Toronto')).page, CarPage.search);
    expect(CarVoice.theOne("Tim Horton's", [_place('t', 'Tim Hortons')])?.id, 't');
    expect(CarVoice.theOne('Tim', [_place('t', 'Tim Hortons')]), isNull);
    expect(CarVoice.theOne('Nowhere', const []), isNull);
  });

  test('a position needs no search', () async {
    await voice.hear('geo:0,0?q=45.1,-75.2(Cabin)');
    expect(host.asked, ['go at:45.1|Cabin']);
    expect((await voice.hear('geo:45.1,-75.2?intent=directions')).page, CarPage.plan);
    expect(host.asked, hasLength(1), reason: 'only looked at');
  });

  test('a position with words is where to look, not where to go', () async {
    final here = '${sw.latitude},${sw.longitude}';
    host.found = [_place('a', 'Starbucks', detail: '1 km'), _place('b', 'Starbucks', detail: '2 km')];
    expect((await voice.hear('geo:$here?q=Starbucks')).values, {'page': 'search', 'words': 'Starbucks'});
    expect(host.asked, ['search Starbucks near ${sw.latitude}']);
    host.found = [_place('home', 'Home', icon: 'home')];
    await voice.hear('geo:$here?q=Home');
    expect(host.asked.last, 'go home');
    // Nothing of that name on this map: never off to where you already are.
    host.found = [];
    expect((await voice.hear('geo:$here?q=Cabin')).page, CarPage.search);
    // Somewhere else it may be the place itself: shown, not driven to.
    expect((await voice.hear('geo:45.1,-75.2?q=Cabin')).values, {'page': 'plan', 'words': 'at:45.1|Cabin'});
    expect(host.asked.where((a) => a.startsWith('go')), ['go home']);
  });

  test('a trip that is on goes on while another place is looked for', () async {
    final track = RouteTrack(routerFor(town()).plan(sw, ne, TravelMode.car));
    host.now = CarScene(at: sw, known: true, says: lostForCar, hazards: const [], now: DateTime.utc(2026), track: track);
    host.found = [_place('a', 'Shell'), _place('b', 'Shell')];
    const asStop = {'page': 'addStop', 'words': 'Shell'};
    expect((await voice.hear('geo:0,0?q=Shell', search: true)).values, asStop);
    expect((await voice.hear('geo:0,0?q=Shell&intent=add_a_stop')).values, asStop);
    expect((await voice.hear('geo:45.1,-75.2?intent=directions')).says, contains('end the trip first'));
    // Asking to go there is another matter.
    expect((await voice.hear('geo:0,0?q=Shell')).page, CarPage.search);
  });

  test('a search shows the one place it finds, and does not set off', () async {
    host.found = [_place('c', 'Clinic')];
    expect((await voice.hear('geo:0,0?q=Clinic', search: true)).values, {'page': 'plan', 'words': 'c'});
    expect(host.asked, ['search Clinic']);
  });

  test('"restaurants nearby" is a search', () async {
    final heard = await voice.hear('geo:0,0?q=restaurants+nearby');
    expect(heard.values, {'page': 'search', 'words': 'restaurants'});
  });

  test('a stop is added, and what goes wrong is told', () async {
    host.found = [_place('s', 'Shell')];
    expect((await voice.hear('geo:0,0?q=Shell&intent=add_a_stop')).says, 'Shell is on your way now.');
    expect(host.asked.last, 'addStop s');
    host.problem = 'There is no way there.';
    expect((await voice.hear('geo:0,0?q=Shell')).says, 'There is no way there.');
    expect(said.last, 'There is no way there.');
    host.problem = null;
    expect((await voice.hear('geo:0,0?q=Shell&avoid=th')).says, contains('tolls or highways'));
  });

  test('a crash is reported, and can be taken back', () async {
    final heard = await voice.hear('geo.action:?act=report_crash&accident_type=major');
    expect(host.asked, ['report crash']);
    expect(heard.reported, HazardType.crash.label);
    await voice.hear('geo.action:?act=report_hazard&hazard_type=flooding');
    expect(host.asked.last, 'report flood');
    final pothole = await voice.hear('geo.action:?act=report_hazard&hazard_type=pothole');
    expect(pothole.values, {'page': 'report'}, reason: 'no kind of its own');
    expect(host.asked, hasLength(2));
  });

  test('answers about the trip, out loud', () async {
    expect((await voice.hear('geo.action:?act=eta')).says, 'No trip is on.');
    final track = RouteTrack(routerFor(town()).plan(sw, ne, TravelMode.car));
    final progress = NavTracker(track).update(track.pointAt(0));
    host.now = CarScene(
      at: sw,
      known: true,
      says: lostForCar,
      hazards: const [],
      now: DateTime.utc(2026, 6, 1, 18),
      track: track,
      progress: progress,
      destination: 'Clinic',
    );
    expect((await voice.hear('geo.action:?act=eta')).says, matches(RegExp(r'^You get to Clinic at 18:\d\d, in \d+ minutes?\.$')));
    expect((await voice.hear('geo.action:?act=query_destination')).says, 'You are going to Clinic.');
    expect((await voice.hear('geo.action:?act=distance_to_destination')).says, endsWith('metres to Clinic.'));
    expect((await voice.hear('geo.action:?act=query_next_turn')).says, contains(progress.next!.step.instruction));
    expect(said, hasLength(5));
  });

  test('every action Google names gets an answer', () async {
    const all = [
      'allow_ferries', 'allow_highways', 'allow_tolls', 'avoid_ferries', 'avoid_highways', 'avoid_tolls',
      'distance_to_destination', 'distance_to_next_turn', 'eta', 'exit_navigation', 'follow_mode', 'go_back',
      'hide_satellite', 'hide_traffic', 'mute', 'query_current_road', 'query_destination', 'query_next_turn',
      'report_crash', 'report_hazard', 'report_police', 'report_road_closure', 'report_traffic', 'route_overview',
      'show_alternates', 'show_directions_list', 'show_satellite', 'show_traffic', 'time_to_destination',
      'time_to_next_turn', 'unmute', 'something_new',
    ];
    for (final act in all) {
      expect((await voice.hear('geo.action:?act=$act')).values, isNotEmpty, reason: act);
    }
    expect((await voice.hear('nonsense')).says, isNotNull);
    expect(host.asked, containsAll(['end', 'sound off', 'sound voice']));
  });

  test('time is said the way people say it', () {
    expect(spokenTime(const Duration(seconds: 20)), '1 minute');
    expect(spokenTime(const Duration(minutes: 65)), '1 hour 5 minutes');
    expect(spokenTime(const Duration(hours: 2)), '2 hours');
  });
}
