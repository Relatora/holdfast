import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/navigation/road_watch.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/lanes.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/voice/cues.dart';
import 'package:holdfast/voice/drive_voice.dart';
import 'package:holdfast/voice/speaker.dart';
import 'package:latlong2/latlong.dart';

const _far = Distance();

/// Two kilometres east: a turn 1500 m along, another 60 m after it.
RoutePlan _road({
  TravelMode mode = TravelMode.car,
  Map<double, RoadSign> signs = const {},
  List<LaneHint> lanes = const [],
}) {
  const a = LatLng(45, -75);
  LatLng at(double m) => _far.offset(a, m, 90);
  return RoutePlan(
    mode: mode,
    legs: [
      RouteLeg(
        kind: mode == TravelMode.car ? LegKind.car : LegKind.walk,
        points: [a, for (final m in signs.keys) at(m), at(2000)],
        signs: [for (final (i, sign) in signs.values.indexed) (i + 1, sign)],
        meters: 2000,
        duration: Duration(seconds: mode == TravelMode.car ? 130 : 1500),
        steps: [
          const RouteStep(instruction: 'Head east on Long Rd', meters: 1500, turn: Turn.start, at: a),
          RouteStep(instruction: 'Turn left onto Fork Rd', meters: 60, turn: Turn.left, at: at(1500), lanes: lanes),
          RouteStep(instruction: 'Turn right onto Last St', meters: 440, turn: Turn.right, at: at(1560)),
          RouteStep(instruction: 'Arrive at your destination', meters: 0, turn: Turn.arrive, at: at(2000)),
        ],
      ),
    ],
  );
}

/// Everything said while travelling the whole road at [pace], once a second.
List<(double, String)> _travel(RoutePlan plan, double pace, {List<Hazard> hazards = const []}) => [
  for (final (at, told) in _told(plan, pace, hazards: hazards))
    if (told.words case final words?) (at, words),
];

List<(double, Told)> _told(RoutePlan plan, double pace, {List<Hazard> hazards = const []}) {
  final signs = SignWatch();
  final track = RouteTrack(plan), tracker = NavTracker(track), voice = DriveVoice(track, destination: 'the shelter');
  final said = <(double, Told)>[];
  for (var along = 0.0; ; along += pace) {
    final p = tracker.update(track.pointAt(along.clamp(0, track.length)), hazards: hazards);
    final alert = p.hazards.where((h) => h.aheadMeters < 1500).firstOrNull;
    final told = voice.update(p, pace: pace, alert: alert, sign: signs.update(track, p, pace));
    if (told != null) said.add((along, told));
    if (along > track.length) return said;
  }
}

void main() {
  test('a car hears each turn ahead, close by and at the turn, then the arrival', () {
    final said = _travel(_road(), 15);
    final words = [for (final (_, s) in said) s];
    expect(words.first, 'Head east on Long Rd.');
    expect(words[1], matches(r'^In (650|700) metres, turn left onto Fork Rd\.$'));
    expect(words[2], 'In 200 metres, turn left onto Fork Rd.');
    expect(words[3], 'Turn left onto Fork Rd, then turn right onto Last St.');
    expect(words.last, 'You have arrived at the shelter.');
    expect(words.where((w) => w.contains('Arrive at your')), isEmpty, reason: 'the arrival is said once');
    expect(words.toSet(), hasLength(words.length), reason: 'nothing is said twice');
  });

  test('on foot the warning comes much later', () {
    final said = _travel(_road(mode: TravelMode.walk), 1.4);
    final (at, words) = said[1];
    expect(words, 'In 150 metres, turn left onto Fork Rd.');
    expect(at, closeTo(1350, 5));
  });

  test('a hazard ahead is told once', () {
    final flood = Hazard(
      id: 'f',
      type: HazardType.flood,
      severity: HazardSeverity.high,
      latitude: 45,
      longitude: _far.offset(const LatLng(45, -75), 900, 90).longitude,
      reportedBy: 'someone',
      reportedAt: DateTime.utc(2026, 12, 23),
    );
    final about = [
      for (final (_, s) in _travel(_road(), 15, hazards: [flood]))
        if (s.startsWith('Flood')) s,
    ];
    expect(about, hasLength(1));
    expect(about.single, contains('on the route in'));
  });

  test('says when you are off the route, and when there is a new one', () {
    final track = RouteTrack(_road()), tracker = NavTracker(track);
    final voice = DriveVoice(track, destination: 'home');
    voice.update(tracker.update(track.pointAt(0)), pace: 15);
    final away = _far.offset(track.pointAt(300), 400, 0);
    NavProgress lost = tracker.update(away);
    for (var i = 0; i < 6; i++) {
      lost = tracker.update(away);
    }
    expect(lost.state, NavState.offRoute);
    expect(voice.update(lost, pace: 15)?.words, 'You are off the route.');
    expect(voice.update(lost, pace: 15), isNull);
    expect(voice.update(lost, pace: 15, rerouteFailed: true)?.words, startsWith('No other way'));
    final next = RouteTrack(_road());
    voice.replan(next);
    expect(voice.update(NavTracker(next).update(next.pointAt(0)), pace: 15)?.words, startsWith('New route.'));
  });

  test('short sounds say the same with less', () {
    final told = [for (final (_, t) in _told(_road(), 15)) t];
    expect(told[1].cue, isNull, reason: 'well ahead there is nothing to do yet');
    expect([for (final t in told) ?t.cue], [
      Cue.route,
      Cue.left,
      Cue.left,
      Cue.right,
      Cue.right,
      Cue.arrived,
    ]);
  });

  test('a railway crossing and a stop sign are told in time, and wait for the sentence before', () {
    final said = _told(_road(signs: {500: RoadSign.rail, 1000: RoadSign.stop}), 15);
    final (rail, crossing) = said.firstWhere((s) => s.$2.words == 'Railway crossing ahead.');
    expect(500 - rail, inInclusiveRange(90, 125), reason: 'seven or eight seconds');
    expect([crossing.cue, crossing.after], [Cue.railway, true]);
    final (stop, _) = said.firstWhere((s) => s.$2.words == 'Stop sign ahead.');
    expect(1000 - stop, inInclusiveRange(90, 125));
  });

  test('a stop sign right before a turn is told with it, and not again', () {
    final words = [for (final (_, s) in _travel(_road(signs: {1490: RoadSign.stop}), 15)) s];
    expect(words, contains('In 200 metres, at the stop sign, turn left onto Fork Rd.'));
    expect(words.where((w) => w.contains('top sign')), hasLength(1));
    final lights = [for (final (_, s) in _travel(_road(signs: {1500: RoadSign.light}), 15)) s];
    expect(lights, contains('In 200 metres, at the traffic lights, turn left onto Fork Rd.'));
  });

  test('where there is one on every corner, the rest are a knock', () {
    final said = _told(_road(signs: {300: RoadSign.stop, 500: RoadSign.stop, 700: RoadSign.stop}), 12);
    final stops = [for (final (_, t) in said) if (t.cue == Cue.stopSign) t.words];
    expect(stops, ['Stop sign ahead.', null, null]);
  });

  test('traffic lights are one soft note, and not at each in a street full of them', () {
    final said = _told(_road(signs: {400: RoadSign.light, 520: RoadSign.light, 800: RoadSign.light}), 14);
    final notes = said.where((s) => s.$2.cue == Cue.light).toList();
    expect(notes, hasLength(2));
    expect(notes.map((s) => s.$2.words), everyElement(isNull));
    expect(400 - notes.first.$1, inInclusiveRange(60, 100), reason: 'about six seconds');
    // Told with the turn, they need no note as well.
    final turn = _told(_road(signs: {1495: RoadSign.light}), 14);
    expect(turn.where((s) => s.$2.cue == Cue.light), isEmpty);
  });

  test('nobody needs telling in a queue that crawls up to the sign', () {
    final said = _told(_road(signs: {300: RoadSign.stop}), 2);
    expect(said.where((s) => s.$2.cue == Cue.stopSign), isEmpty);
  });

  test('distances are rounded the way people say them', () {
    expect(spokenDistance(43), '40 metres');
    expect(spokenDistance(210), '200 metres');
    expect(spokenDistance(1020), '1 kilometre');
    expect(spokenDistance(1540), '1.5 kilometres');
    expect(spokenDistance(12300), '12 kilometres');
  });

  test('no voice on the device is not an error', () async {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    expect(await const Speaker().say('Turn left.'), isFalse);
    final said = <Object?>[];
    messenger.setMockMethodCallHandler(const MethodChannel('holdfast/voice'), (call) async {
      said.add(call.arguments);
      return true;
    });
    expect(await const Speaker().say('Turn left.'), isTrue);
    expect(said, ['Turn left.']);
    expect(await const Speaker().say('Stop sign ahead.', after: true), isTrue);
    expect(await const Speaker().play(Cue.left), isTrue);
    expect(said.last, cueSound(Cue.left));
  });

  test('says which lane to be in while there is time to change over, not at the turn', () {
    const left = LaneArrow.left, ahead = LaneArrow.through;
    final said = _travel(_road(lanes: const [LaneHint(left, left), LaneHint(left, left), LaneHint(ahead, 0)]), 15)
        .map((s) => s.$2)
        .where((words) => words.toLowerCase().contains('turn left onto fork rd'))
        .toList();
    expect(said, hasLength(3));
    expect(said.take(2), everyElement(endsWith('turn left onto Fork Rd. Use the two left lanes.')));
    expect(said.last, isNot(contains('lane')));
    expect(_travel(_road(), 15).map((s) => s.$2).join(), isNot(contains('lane')));
  });
}
