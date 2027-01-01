import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_answer.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/navigation/drive_deck.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/pois/poi.dart' show formatDistance;
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../centre/centre_harness.dart' show loadAppFonts;
import '../photo.dart';
import '../routing/router_test.dart' show ne, routerFor, sw, town;

final _now = DateTime.utc(2026, 12, 22, 13);
String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

/// Smoke from [km] west of the town, blowing across it.
Hazard _smoke(double km) => Hazard(
  id: 'fire',
  type: HazardType.fire,
  severity: HazardSeverity.high,
  latitude: sw.latitude,
  longitude: sw.longitude - km / 78.7,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 10)),
);

void main() {
  setUpAll(loadAppFonts);

  final plan = routerFor(town()).plan(sw, ne, TravelMode.walk);
  final track = RouteTrack(plan);

  group('what the panel says on the way', () {
    Statement describe(List<Hazard> hazards, {double along = 0, DateTime? now, bool arrived = false}) => describeDrive(
      RoadCheck(track, hazards, now: now ?? _now),
      along: along,
      now: now ?? _now,
      destination: 'NE corner',
      arrived: arrived,
      clock: _clock,
      distance: formatDistance,
    );

    test('nothing about: when you arrive', () {
      final says = describe(const []);
      expect(says.state, OutlookState.clear);
      expect(says.headline, startsWith('Arrive 13:'));
      expect(says.detail, contains('to go'));
    });

    test('ahead of the smoke, and when it gets to this road', () {
      final says = describe([_smoke(15)]);
      expect(says.state, OutlookState.soon);
      expect(says.headline, 'You\'re ahead of the smoke');
      expect(says.detail, startsWith('It reaches this road at about 1'));
      expect(says.detail, contains('Arrive 13:'));
    });

    test('in it, and it says so plainly', () {
      final says = describe([_smoke(1)], now: _now.add(const Duration(hours: 1)));
      expect(says.state, OutlookState.now);
      expect(says.headline, 'You are in the smoke');
    });

    test('what lies on the road is on it, not on its way', () {
      final at = track.pointAt(track.length / 2);
      final wires = Hazard(
        id: 'w',
        type: HazardType.powerLines,
        severity: HazardSeverity.high,
        latitude: at.latitude,
        longitude: at.longitude,
        reportedBy: 'someone',
        reportedAt: _now,
      );
      expect(describe([wires]).headline, 'Downed power lines on this road');
      expect(describe([wires], along: track.length / 2).headline, 'Downed power lines where you are');
    });

    test('arrived', () {
      expect(describe(const [], along: track.length, arrived: true).headline, 'You\'ve arrived');
    });

    test('the rim runs from start to end without gaps', () {
      final rim = RoadCheck(track, [_smoke(15)], now: _now).rim(_now);
      expect(rim.first.from, 0);
      expect(rim.last.to, 1);
      for (var i = 1; i < rim.length; i++) {
        expect(rim[i].from, rim[i - 1].to);
      }
    });
  });

  group('the panel', () {
    late AppSettings settings;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
    });

    // About 350 m down the first road: near enough to ask a walker about.
    final flood = Hazard(
      id: 'h',
      type: HazardType.flood,
      severity: HazardSeverity.high,
      latitude: sw.latitude,
      longitude: sw.longitude + 0.0045,
      reportedBy: 'someone',
      reportedAt: DateTime.now().subtract(const Duration(minutes: 40)),
    );

    Future<({List<VoteKind?> votes, List<String> pressed})> show(
      WidgetTester tester,
      DriveController drive, {
      List<Hazard> hazards = const [],
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final votes = <VoteKind?>[];
      final pressed = <String>[];
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSettings>.value(
          value: settings,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: DriveDeck(
                  drive: drive,
                  destination: 'NE corner',
                  hazards: hazards,
                  onEnd: () => pressed.add('end'),
                  onAnswer: (alert, kind) {
                    votes.add(kind);
                    drive.answered(alert.hazard);
                  },
                  onReport: () => pressed.add('report'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (votes: votes, pressed: pressed);
    }

    testWidgets('live, a hazard near the road is a question; an answer brings the trip back', (tester) async {
      final drive = DriveController(locator: _StillLocator())..hazards = () => [flood];
      drive.start(plan);
      await tester.pump();
      final seen = await show(tester, drive, hazards: [flood]);
      expect(drive.alert, isNotNull);
      expect(find.text('Flood ahead. Still there?'), findsOneWidget);
      expect(find.textContaining('Reported 40 min ago'), findsOneWidget);
      await tester.tap(find.text('Gone'));
      await tester.pump();
      expect(seen.votes, [VoteKind.clear]);
      expect(find.textContaining('Still there?'), findsNothing);
      expect(find.text('Pause'), findsNothing, reason: 'you cannot pause a real road');
      await tester.tap(find.text('End'));
      await tester.tap(find.byTooltip('Report a hazard where you are'));
      expect(seen.pressed, ['end', 'report']);
      drive.dispose();
    });

    testWidgets('an official fire is news, not a question', (tester) async {
      final fire = Hazard(
        id: 'nifc:1',
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: flood.latitude,
        longitude: flood.longitude,
        reportedBy: 'nifc',
        reportedAt: DateTime.now().subtract(const Duration(hours: 9)),
        official: true,
        details: hazardDetails(wildfire: const FireDetails(name: 'Greene Mountain', hectares: 12)),
      );
      final drive = DriveController(locator: _StillLocator())..hazards = () => [fire];
      drive.start(plan);
      await tester.pump();
      final seen = await show(tester, drive, hazards: [fire]);
      expect(find.textContaining(RegExp(r'^Fire (ahead|here)$')), findsOneWidget);
      expect(find.textContaining('The Greene Mountain fire, about 12 ha.'), findsOneWidget);
      expect(find.text('Gone'), findsNothing);
      await tester.tap(find.text('Carry on'));
      expect(seen.votes, [null]);
      drive.dispose();
    });

    testWidgets('in the preview nobody is there to vote', (tester) async {
      final drive = DriveController(locator: _StillLocator())..hazards = () => [flood];
      drive.start(plan, source: DriveSource.preview);
      final seen = await show(tester, drive, hazards: [flood]);
      expect(find.text('Flood ahead'), findsOneWidget);
      expect(find.text('Still there'), findsNothing);
      await tester.tap(find.text('Carry on'));
      expect(seen.votes, [null]);
      drive.dispose();
    });

    testWidgets('the speed of a preview is set by the step, and the arrival follows', (tester) async {
      final drive = DriveController(locator: _StillLocator());
      final byCar = routerFor(town()).plan(sw, ne, TravelMode.car);
      drive.start(byCar, source: DriveSource.preview);
      await show(tester, drive);
      final road = drive.track!;
      String said() => tester.widget<Text>(find.textContaining('to go')).data!;
      final saidBefore = said();
      final planned = road.totalSeconds, first = road.speedOf(0), began = drive.now;
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.bySemanticsLabel('Slower'));
        await tester.pump();
      }
      expect(road.speedOf(0), lessThan(first));
      expect(road.totalSeconds, greaterThan(planned));
      expect(drive.progress!.remaining.inSeconds, closeTo(road.totalSeconds, 2));
      expect(drive.now.difference(began).inSeconds.abs(), lessThan(2), reason: 'the clock does not jump');
      expect(road.speeds.keys, [0]);
      expect(said(), isNot(saidBefore), reason: 'the card says when you are there now');
      expect(said(), contains('later than planned'));
      expect(drive.sooner.inSeconds, closeTo(planned - road.totalSeconds, 2));

      // Another step, from the list.
      await tester.tap(find.text('Steps'));
      await tester.pump();
      final next = find.textContaining('onto East Ave');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pump();
      expect(find.textContaining('Later: '), findsOneWidget);
      final slow = road.totalSeconds;
      final hold = await tester.startGesture(tester.getCenter(find.bySemanticsLabel('Faster')));
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 110));
      }
      await hold.up();
      await tester.pump();
      expect(road.speeds, hasLength(2));
      expect(road.speeds.values.last * 3.6, greaterThan(50), reason: 'a hold is many presses');
      expect(road.totalSeconds, lessThan(slow));
      await photo(tester, 'speed-steps');

      final same = find.textContaining('on every step');
      await tester.scrollUntilVisible(same, -60, scrollable: find.byType(Scrollable).last);
      await tester.tap(same);
      await tester.pump();
      expect(road.speeds.values.toSet(), hasLength(1));
      await tester.tap(find.text('Speeds as planned'));
      await tester.pump();
      expect(road.speeds, isEmpty);
      expect(road.totalSeconds, planned);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5)); // The camera is back from the step that was tapped.
      expect(said(), isNot(contains('than planned')));
      drive.dispose();
    });

    for (final (name, size, letters) in [
      ('phone', const Size(400, 860), 1.0),
      ('small', const Size(360, 640), 1.3),
      ('wide', const Size(1280, 760), 1.0),
    ]) {
      testWidgets('the speed fits: $name', (tester) async {
        final drive = DriveController(locator: _StillLocator())
          ..start(routerFor(town()).plan(sw, ne, TravelMode.car), source: DriveSource.preview);
        await show(tester, drive);
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = letters;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await photo(tester, 'speed-$name');
        await tester.tap(find.text('Steps'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await photo(tester, 'speed-$name-steps');
        await tester.ensureVisible(find.bySemanticsLabel('Faster'));
        await tester.pump();
        expect(find.bySemanticsLabel('Faster').hitTestable(), findsOneWidget);
        final road = find.descendant(of: find.byType(SpeedRow), matching: find.byType(Text)).first;
        expect(tester.getSize(road).width, greaterThan(100), reason: 'the name of the road can be read');
        drive.dispose();
      });
    }

    testWidgets('a real drive has no speed to set', (tester) async {
      final drive = DriveController(locator: _StillLocator())..start(plan);
      await tester.pump();
      await show(tester, drive);
      expect(find.byType(SpeedRow), findsNothing);
      drive.setSpeed(50);
      expect(drive.track!.speeds, isEmpty);

      // Nor does it take over what was tried in a preview before.
      final usual = drive.track!.totalSeconds;
      drive
        ..start(plan, source: DriveSource.preview)
        ..setSpeed(4);
      expect(drive.track!.totalSeconds, lessThan(usual));
      drive.start(plan);
      await tester.pump();
      expect(drive.track!.totalSeconds, usual);
      expect(drive.track!.speeds, isEmpty);
      expect(drive.sooner, Duration.zero);
      drive.dispose();
    });

    testWidgets('steps, pause, and looking ahead with the dial', (tester) async {
      final drive = DriveController(locator: _StillLocator());
      drive.start(plan, source: DriveSource.preview);
      await show(tester, drive);
      expect(find.textContaining('onto East Ave'), findsNothing);
      await tester.tap(find.text('Steps'));
      await tester.pump();
      expect(find.textContaining('onto East Ave'), findsOneWidget);

      await tester.tap(find.text('Pause'));
      await tester.pump();
      expect(drive.paused, isTrue);
      expect(find.text('Drive on'), findsOneWidget);

      drive.peek(track.length * 0.9);
      await tester.pump();
      expect(drive.following, isFalse);
      expect(find.textContaining('before the end. Let go to come back.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(drive.peekMeters, isNull, reason: 'the camera comes back to you by itself');
      expect(drive.following, isTrue);
      drive.dispose();
    });
  });
}

/// A device that stays at the start of the route.
class _StillLocator extends DeviceLocator {
  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) =>
      Stream.value(Fix(at: sw, accuracyMeters: 5, source: FixSource.gps, time: DateTime.now()));
}
