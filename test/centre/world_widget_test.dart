/// The home screen widget words and sorts the world's events by itself, in
/// Kotlin (android/.../world/WorldEvents.kt). This writes down what the app
/// makes of one answer of the server; WorldEventsTest.kt has to come to the
/// same. After a change of the words here, make that change there too, and
/// write it down anew:
///
///     flutter test test/centre/world_widget_test.dart --dart-define=WRITE=true
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';

const _folder = 'android/app/src/test/resources/world';

void main() {
  test('the widget is held to the words and the order of the app', () {
    final picture = WorldPicture.fromJson(jsonDecode(File('$_folder/picture.json').readAsStringSync()));
    final now = picture.now, fires = <WorldEvent>[], shown = <WorldEvent>[];
    for (final e in picture.events) {
      e.kind == WorldKind.fire ? fires.add(e) : (e.showsAt(now) ? shown.add(e) : null);
    }
    for (final group in FireGroup.of(fires)) {
      if (group.at(now) case final event?) shown.add(event);
    }
    double score(WorldEvent e) => e.rank(now) + (WorldKind.values.length - e.kind.index) * 1.5;
    // The same score is no order: the name decides, there as well.
    shown.sort((a, b) => switch (score(b).compareTo(score(a))) { 0 => a.id.compareTo(b.id), final by => by });
    final made = const JsonEncoder.withIndent(' ').convert([
      for (final e in shown)
        {
          'id': e.id,
          'kind': e.kind.name,
          'title': e.title,
          'detail': e.detail,
          'lat': double.parse(e.lat.toStringAsFixed(6)),
          'lon': double.parse(e.lon.toStringAsFixed(6)),
        },
    ]);
    final file = File('$_folder/expected.json');
    if (const bool.fromEnvironment('WRITE')) file.writeAsStringSync('$made\n');
    expect(jsonDecode(made), jsonDecode(file.readAsStringSync()), reason: 'See the top of this file');
  });

  test('and to its colours', () {
    final kotlin = File('android/app/src/main/kotlin/dev/holdfast/holdfast/world/WorldGlobe.kt').readAsStringSync();
    String hex(int argb) => '0x${argb.toRadixString(16).toUpperCase().padLeft(8, '0')}';
    for (final kind in WorldKind.values.where((k) => k != WorldKind.people)) {
      expect(
        kotlin,
        contains('"${kind.name}" to (c(${hex(kind.onDark.toARGB32())}) to c(${hex(kind.onLight.toARGB32())}))'),
      );
    }
    for (final look in GlobeLook.values) {
      for (final color in [look.sea, look.deep, look.land, look.coast, look.border, look.dark, look.air, look.halo]) {
        expect(kotlin, contains(hex(color.toARGB32())), reason: '$look');
      }
    }
  });
}
