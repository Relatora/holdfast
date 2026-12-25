import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/voice/announcer.dart';
import 'package:holdfast/voice/cues.dart';
import 'package:latlong2/latlong.dart';

import '../navigation/bypass.dart' show TestRoad;
import '../routing/pack_builder.dart';

LatLng _at(double meters) => const Distance().offset(const LatLng(45, -75), meters, 90);

void main() {
  // Lights at 600 m, on a road of 1.5 km.
  final b = PackBuilder();
  final v = [for (final m in [0.0, 600.0, 1500.0]) b.vertex(_at(m).latitude, _at(m).longitude)];
  b
    ..edge(v[0], v[1], name: 'Long Rd', flags: EdgeFlags.lightAtEnd)
    ..edge(v[1], v[2], name: 'Long Rd');
  final plan = Router(RoutingGraph.decode(b.build())).plan(_at(0), _at(1500), TravelMode.car);

  /// What the device was asked to do while driving past the lights.
  Future<List<MethodCall>> heard(WidgetTester tester, DriveSound sound, {bool nudge = true}) async {
    final asked = <MethodCall>[];
    const channel = MethodChannel('holdfast/voice');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final road = TestRoad();
    final drive = DriveController(locator: road)..nudgeAtLights = (() => nudge);
    final announcer = Announcer(drive: drive, destination: () => 'home', sound: () => sound);
    drive.start(plan);
    for (var m = 0.0; m <= 800; m += 10) {
      road.go(_at(m));
      await tester.pump();
    }
    announcer.dispose();
    drive.dispose();
    return asked;
  }

  final note = cueSound(Cue.light);
  int notes(List<MethodCall> asked) => asked.where((c) => c.method == 'play' && listEquals(c.arguments, note)).length;

  testWidgets('traffic lights are one note, with the voice on as well as with sounds only', (tester) async {
    final voice = await heard(tester, DriveSound.voice);
    expect(notes(voice), 1);
    expect(voice.where((c) => '${c.arguments}'.toLowerCase().contains('light')), isEmpty, reason: 'and no words');
    expect(notes(await heard(tester, DriveSound.tones)), 1);
    expect(notes(await heard(tester, DriveSound.off)), 0);
    expect(notes(await heard(tester, DriveSound.voice, nudge: false)), 0, reason: 'switched off in Settings');
  });
}
