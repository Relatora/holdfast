import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_reports.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/signs/sign_reports.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

LatLng _at(double east, [double north = 0]) =>
    const Distance().offset(const Distance().offset(const LatLng(35.68, 139.76), east, 90), north, 0);

/// A road east with streets off it at 500 and 1000 metres.
RoutingGraph _town() {
  final b = PackBuilder();
  int v(double east, [double north = 0]) => b.vertex(_at(east, north).latitude, _at(east, north).longitude);
  final start = v(0), first = v(500), second = v(1000), end = v(1500);
  b
    ..edge(start, first, name: 'Chuo-dori')
    ..edge(first, second, name: 'Chuo-dori')
    ..edge(second, end, name: 'Chuo-dori')
    ..edge(first, v(500, 300), name: 'Edo-dori')
    ..edge(second, v(1000, 300), name: 'Kaji-dori');
  return RoutingGraph.decode(b.build());
}

void main() {
  final graph = _town();
  late HazardRepository repo;
  late CarReports reports;
  late RouteTrack track;
  double? along;

  setUp(() {
    repo = HazardRepository.sandbox(deviceId: 'me');
    track = RouteTrack(Router(graph).plan(_at(0), _at(1500), TravelMode.car));
    along = 540;
    reports = CarReports(
      file: (_, _) async => null,
      takeBack: (_, {doubles = false}) async {},
      signs: SignReports(repo: repo, streets: (_) async => graph),
      road: () => switch (along) {
        final along? => (track: track, along: along),
        null => null,
      },
    );
  });
  tearDown(() => repo.dispose());

  test('it goes where the page was opened, however far you have driven since', () async {
    reports.kinds(_at(540));
    expect(reports.missingSigns().map((s) => s.title), ['Traffic light', 'Stop sign']);
    along = 1010;
    final answer = await reports.addSign('light');
    expect(answer.says, 'Traffic light added at Chuo-dori and Edo-dori. Others get it once a second person adds it.');
    track.addSigns(repo.signs);
    expect(track.signs.single.alongMeters, closeTo(500, 2));
  });

  test('a page left open too long means where you are now', () async {
    reports.kinds(_at(540), now: DateTime(2026, 12, 30, 12));
    along = 1010;
    expect((await reports.addSign('stop', now: DateTime(2026, 12, 30, 12, 5))).says, contains('Kaji-dori'));
    expect(repo.signs.single.way, closeTo(90, 1));
  });

  test('undone at once, or later from the list', () async {
    await reports.addSign('light');
    await reports.undo();
    expect(repo.signs, isEmpty);

    await reports.addSign('light');
    final listed = reports.yours(_at(540), now: DateTime.now()).single;
    expect((listed.title, listed.icon), ('Traffic light', 'light'));
    expect(await reports.takeBackLater(listed.id), isTrue);
    expect(repo.signs, isEmpty);
    expect(await reports.takeBackLater(listed.id), isFalse);
  });

  test('twice is once', () async {
    await reports.addSign('light');
    final again = await reports.addSign('light');
    expect(again.done, isFalse);
    expect(again.says, contains('has it already'));
  });

  List<(String, String)> asked(SignAnswer answer) => [for (final c in answer.which) (c.junction.title, c.where)];

  test('parked before the first junction, it asks for which one it is', () async {
    along = 420;
    final answer = await reports.addSign('stop');
    expect(answer.done, isFalse);
    expect(repo.signs, isEmpty, reason: 'nothing is put anywhere until you say where');
    expect(asked(answer), [('Chuo-dori and Edo-dori', '80 m ahead')]);
    expect((await reports.addSignAt(0)).says, startsWith('Stop sign added at Chuo-dori and Edo-dori.'));
    expect(repo.signs.single.way, closeTo(90, 1), reason: 'for the way you come to it');
    await reports.undo();
    expect(repo.signs, isEmpty);
  });

  test('far past one and far before the next, both are offered, the nearer first', () async {
    along = 720;
    expect(asked(await reports.addSign('light')), [
      ('Chuo-dori and Edo-dori', '220 m back'),
      ('Chuo-dori and Kaji-dori', '280 m ahead'),
    ]);
    await reports.addSignAt(1);
    expect(repo.signs.single.at.longitude, closeTo(_at(1000).longitude, 1e-5));
  });

  test('off a trip too: lights by where they are, a stop sign also by its road', () async {
    along = null;
    expect(reports.missingSigns(), hasLength(2));
    final here = _at(560, 60);
    expect(asked(await reports.addSign('light', here: here)), [('Chuo-dori and Edo-dori', '80 m south-west')]);
    final stop = asked(await reports.addSign('stop', here: here));
    expect(stop, contains(('Chuo-dori and Edo-dori', 'Going south on Edo-dori, 80 m south-west')));
    final way = [for (final (_, where) in stop) where].indexWhere((w) => w.contains('Edo-dori'));
    await reports.addSignAt(way);
    expect(repo.signs.single.way, closeTo(180, 1));
    expect(asked(await reports.addSign('stop', here: here)).where((c) => c.$2.contains('Edo-dori')), isEmpty);
  });

  test('with no junction around, or for what is no such sign, nothing is put anywhere', () async {
    along = null;
    expect((await reports.addSign('light', here: _at(0, 3000))).says, 'There is no junction near here.');
    expect((await reports.addSign('light')).done, isFalse);
    expect((await reports.addSign('rail', here: _at(500))).done, isFalse);
    expect((await reports.addSignAt(0)).done, isFalse, reason: 'nothing was asked');
    expect(repo.signs, isEmpty);
  });
}
