import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/voice/drive_voice.dart';
import 'package:holdfast/voice/speaker.dart';
import 'package:latlong2/latlong.dart';

const _far = Distance();

/// Two kilometres east: a turn 1500 m along, another 60 m after it.
RoutePlan _road({TravelMode mode = TravelMode.car}) {
  const a = LatLng(45, -75);
  LatLng at(double m) => _far.offset(a, m, 90);
  return RoutePlan(
    mode: mode,
    legs: [
      RouteLeg(
        kind: mode == TravelMode.car ? LegKind.car : LegKind.walk,
        points: [a, at(2000)],
        meters: 2000,
        duration: Duration(seconds: mode == TravelMode.car ? 130 : 1500),
        steps: [
          const RouteStep(instruction: 'Head east on Long Rd', meters: 1500, turn: Turn.start, at: a),
          RouteStep(instruction: 'Turn left onto Fork Rd', meters: 60, turn: Turn.left, at: at(1500)),
          RouteStep(instruction: 'Turn right onto Last St', meters: 440, turn: Turn.right, at: at(1560)),
          RouteStep(instruction: 'Arrive at your destination', meters: 0, turn: Turn.arrive, at: at(2000)),
        ],
      ),
    ],
  );
}

/// Everything said while travelling the whole road at [pace], once a second.
List<(double, String)> _travel(RoutePlan plan, double pace, {List<Hazard> hazards = const []}) {
  final track = RouteTrack(plan), tracker = NavTracker(track), voice = DriveVoice(track, destination: 'the shelter');
  final said = <(double, String)>[];
  for (var along = 0.0; ; along += pace) {
    final p = tracker.update(track.pointAt(along.clamp(0, track.length)), hazards: hazards);
    final alert = p.hazards.where((h) => h.aheadMeters < 1500).firstOrNull;
    final words = voice.update(p, pace: pace, alert: alert);
    if (words != null) said.add((along, words));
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
    expect(voice.update(lost, pace: 15), 'You are off the route.');
    expect(voice.update(lost, pace: 15), isNull);
    expect(voice.update(lost, pace: 15, rerouteFailed: true), startsWith('No other way'));
    final next = RouteTrack(_road());
    voice.replan(next);
    expect(voice.update(NavTracker(next).update(next.pointAt(0)), pace: 15), startsWith('New route.'));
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
  });
}
