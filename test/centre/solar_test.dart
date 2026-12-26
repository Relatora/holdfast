import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/globe/globe_painter.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_lines.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/weather/solar_storm.dart';
import 'package:material_ui/material_ui.dart';

import 'centre_harness.dart' show loadAppFonts;

final _now = DateTime.utc(2026, 12, 24, 20);

WorldPicture _picture(List<(int, int, int?)> storms, {bool looked = true}) => WorldPicture.fromJson({
  'now': _now.toIso8601String(),
  'from': _now.subtract(const Duration(days: 7)).toIso8601String(),
  'sources': [
    {
      'name': 'NOAA Space Weather Prediction Center',
      'kinds': ['solar'],
      if (looked) 'ok': _now.toIso8601String(),
    },
  ],
  'events': [
    for (final (g, began, over) in storms)
      {
        'id': 'swpc:$began',
        'kind': 'solar',
        'name': '',
        'lat': 80.8,
        'lon': -72.8,
        'level': g > 3 ? 3 : 1,
        'from': _now.subtract(Duration(hours: began)).toIso8601String(),
        if (over != null) 'till': _now.subtract(Duration(hours: over)).toIso8601String(),
        'at': _now.toIso8601String(),
        'facts': {'g': g},
      },
  ],
});

void main() {
  test('a place found from the magnetic pole is as far from it as asked', () {
    for (final latitude in [60.0, 45.0, -50.0, -60.0]) {
      for (var round = 0.0; round < 360; round += 30) {
        expect(geomagneticLatitude(placeAtGeomagnetic(latitude, round)), closeTo(latitude.abs(), 0.01));
      }
    }
    expect(placeAtGeomagnetic(-60, 0).latitude, isNegative);
  });

  test('a storm in words, going on and over', () {
    final [on, over] = eventsOf(_picture([(2, 29, 3), (4, 2, null)]), WorldKind.solar);
    expect((on.title, on.detail), ('Severe solar storm (G4)', 'Power cuts are possible, and GPS and radio can fail'));
    expect(on.isUrgent(_now), isTrue);
    expect(over.title, 'Moderate solar storm (G2)');
    expect(over.detail, startsWith('Over. Northern and southern lights'));
    expect(over.showsAt(_now), isFalse);
    expect(over.isPlace, isFalse, reason: 'there is no street to open');
  });

  group('on the globe', () {
    final outline = WorldOutline.decode(File('assets/world/outline.bin').readAsBytesSync().buffer.asByteData());
    const size = Size(800, 600);

    /// What is drawn seen from [lon], [lat], and the artist to ask.
    GlobeArtist draw(double lon, double lat, {double flat = 0, int g = 2}) {
      final artist = GlobeArtist(outline);
      final recorder = ui.PictureRecorder();
      artist.paint(
        Canvas(recorder),
        GlobeFrame(
          view: GlobeView(size: size, lon: lon, lat: lat, flat: flat),
          look: GlobeLook.dusk,
          layers: const GlobeLayers(),
          events: _picture([(g, 2, null)]).events,
          time: _now,
          seconds: 3,
        ),
      );
      recorder.endRecording().dispose();
      addTearDown(artist.dispose);
      return artist;
    }

    test('it is in sight from every side, though the pole itself is not', () {
      for (final (lon, lat, flat) in [
        (0.0, 0.0, 0.0), (120.0, 15.0, 0.0), (-80.0, 45.0, 0.0), (150.0, -40.0, 0.0), (0.0, 0.0, 0.5), (0.0, 0.0, 1.0), //
      ]) {
        expect(draw(lon, lat, flat: flat).drawn, hasLength(1), reason: 'from $lon, $lat, flat $flat');
      }
    });

    test('any part of the ring can be clicked, and what is inside it can too', () {
      final artist = draw(-72.8, 75);
      final view = GlobeView(size: size, lon: -72.8, lat: 75);
      for (var round = 0.0; round < 360; round += 90) {
        final on = placeAtGeomagnetic(58, round);
        final spot = view.spot(on.longitude, on.latitude);
        if (spot.facing > 0.5) expect(artist.eventAt(spot.at), isNotNull, reason: '$round round');
      }
      expect(artist.eventAt(view.spot(-72.8, 80.8).at), isNull);
    });
  });

  testWidgets('the page has the week, and what the grades mean', (tester) async {
    await tester.runAsync(loadAppFonts);
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> show(WorldPicture picture, DateTime now) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(1.3)),
            child: Scaffold(body: WorldSheet(kind: WorldKind.solar, picture: picture, now: now)),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }

    await show(_picture([(2, 29, 3)]), _now);
    expect(find.text('Moderate solar storm (G2)'), findsOneWidget);
    expect(find.textContaining('Since 23 Dec, until 24 Dec 17:00 UTC'), findsOneWidget);
    await show(_picture([]), _now.add(const Duration(hours: 5)));
    expect(find.text('No solar storm in the past week.'), findsOneWidget);
    expect(find.textContaining('This is how it was 5 hours ago'), findsOneWidget);
  });
}
