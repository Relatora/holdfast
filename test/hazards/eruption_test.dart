import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/effects/distant.dart';
import 'package:holdfast/hazards/effects/zones.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.utc(2026, 12, 24, 14);
const _volcano = LatLng(14.47, -90.87);

Hazard _eruption({
  double? ash = 4600,
  String? moves = 'N',
  String? alert,
  String name = 'Fuego',
  List<HazardVote> votes = const [],
}) => Hazard(
  id: 'volcano:${name.toLowerCase()}',
  type: HazardType.volcanicEruption,
  severity: HazardSeverity.high,
  latitude: _volcano.latitude,
  longitude: _volcano.longitude,
  description: 'Fuego volcano, ash up to 4600 m moving N',
  reportedBy: 'volcano',
  reportedAt: _now.subtract(const Duration(hours: 3)),
  official: true,
  votes: votes,
  details: {
    'eruption': EruptionDetails(name: name, ashTopMeters: ash, ashMoves: moves, alert: alert).toJson(),
    'source': {'name': 'Volcanic ash warnings to aircraft', 'url': 'https://aviationweather.gov/gfa/#isigmet'},
    revisionKey: 1,
  },
);

/// What somebody [km] from it, towards [bearing], is told.
Outlook _at(double km, double bearing, Hazard hazard) =>
    outlookFor(const Distance().offset(_volcano, km * 1000, bearing), [hazard], now: _now, confirmed: (_) => true);

String _say(Outlook outlook) {
  final said = describe(outlook, _now, here: true, clock: (_) => '3:00 PM');
  return '${said.headline}. ${said.detail}'.replaceAll('\u00a0', ' ');
}

void main() {
  test('its numbers are read with care', () {
    final fuego = _eruption().eruption!;
    expect(fuego.label, 'Fuego eruption');
    expect(fuego.ash, 'ash up to 4,600 m, moving north');
    expect(EruptionDetails.fromJson({'name': 'X', 'ashMoves': 'NNW', 'ashTopM': 9000})!.ash, contains('north'));
    final odd = EruptionDetails.fromJson({'name': ' X ', 'ashTopM': -3, 'ashMoves': 'UP', 'alert': 'plaid'})!;
    expect((odd.name, odd.ashTopMeters, odd.ashMoves, odd.alert), ('X', null, null, null));
    expect(EruptionDetails.fromJson({'ashTopM': 3}), isNull);
    expect(_eruption(ash: null, moves: null, alert: 'orange', name: 'Great Sitkin').label, 'Great Sitkin volcano');
  });

  group('what people near it are told', () {
    test('close by: how far it is, and to leave', () {
      final outlook = _at(5, 180, _eruption());
      expect(outlook.stateAt(_now), OutlookState.now);
      expect(_say(outlook), startsWith('Fuego eruption, 5.0 km away. Ash up to 4,600 m, moving north. Leave the area now'));
      // The map right on it, for whoever only looks at it.
      expect(_say(_at(0, 0, _eruption())), startsWith('Fuego eruption. Ash up to 4,600 m'));
      expect(describeForCar(outlook, clock: (_) => '3:00').headline.length, lessThanOrEqualTo(carLineLength));
    });

    test('downwind: that ash could come, and never at what time', () {
      final outlook = _at(16, 20, _eruption());
      expect(outlook.stateAt(_now), OutlookState.soon);
      expect(outlook.first, isNull);
      expect(_say(outlook), startsWith('Ash could reach you. Fuego eruption, 16 km away: ash up to 4,600 m, moving north'));
    });

    test('on the other side, or further off: all clear', () {
      expect(_at(16, 180, _eruption()).stateAt(_now), OutlookState.clear);
      expect(_at(40, 0, _eruption()).stateAt(_now), OutlookState.clear);
      expect(_say(_at(40, 0, _eruption())), contains('Nearest: volcanic eruption, 40 km away.'));
    });

    test('a column as tall as Pinatubo\'s reaches much further', () {
      final tall = _eruption(ash: 18000, moves: 'NNW');
      expect(_at(150, 340, tall).stateAt(_now), OutlookState.soon);
      expect(_at(150, 160, tall).stateAt(_now), OutlookState.clear);
      expect(_at(250, 340, tall).stateAt(_now), OutlookState.clear);
      // 340° and 20° are both near north.
      expect(_at(150, 20, tall).stateAt(_now), OutlookState.soon);
    });

    test('one that is only restless closes less ground, and nobody is told to flee', () {
      final restless = _eruption(ash: null, moves: null, alert: 'orange', name: 'Kilauea');
      expect(dangerZoneMeters(restless), 3000);
      expect(zoneRings(restless).single.label, 'Danger zone: 3 km');
      expect(_at(5, 0, restless).stateAt(_now), OutlookState.clear);
      expect(_say(_at(2, 0, restless)), 'Kilauea volcano, 2.0 km away. It is restless and could erupt. '
          'Do what local officials say, and be ready to leave.');
      expect(dangerZoneMeters(_eruption(ash: null, moves: null, alert: 'red')), 10000);
    });

    test('from 300 km it is news of somewhere else', () {
      bool far(double km) {
        final at = const Distance().offset(_volcano, km * 1000, 90);
        return isDistant(_eruption(), at.latitude, at.longitude);
      }

      expect(far(290), isFalse);
      expect(far(310), isTrue);
      expect(_at(310, 90, _eruption()).threats, isEmpty);
    });

    test('it fills the screen once, however often it is revised', () {
      List<Warning> warnings(Hazard h) => warningsFor(
        _at(5, 180, h),
        const [],
        isMine: (_) => false,
        direction: (_) => 'south',
        clock: (_) => '3:00 PM',
      );
      final first = warnings(_eruption()).single;
      expect(first.level, WarningLevel.now);
      expect(warnings(_eruption(ash: 5200, moves: 'S')).single.key, first.key);
    });
  });

  test('only the feed itself can take it away', () {
    HazardVote vote(String device) =>
        HazardVote(deviceId: device, kind: VoteKind.clear, at: _now.subtract(const Duration(minutes: 5)), distanceMeters: 1);
    expect(
      assessHazard(_eruption(votes: [vote('a'), vote('b'), vote('c')]), _now).status,
      HazardStatus.verified,
    );
    expect(assessHazard(_eruption(votes: [vote('volcano')]), _now).status, HazardStatus.withdrawn);
  });

  test('distant ones are counted by kind', () {
    Hazard of(HazardType type) => Hazard(
      id: type.name, type: type, severity: HazardSeverity.low, latitude: 0, longitude: 0, //
      reportedBy: 'x', reportedAt: _now, official: true,
    );
    final quake = of(HazardType.earthquake), fire = of(HazardType.fire);
    expect(describeDistant([quake]), '1 distant earthquake');
    expect(describeDistant([quake, quake, fire]), '2 distant earthquakes and 1 distant fire');
    expect(describeDistant([quake, _eruption(), _eruption(), fire]), '1 distant earthquake, 2 distant eruptions and 1 distant fire');
    expect(describeDistantRule([_eruption()]), 'Eruptions over 300 km away. They are on the map either way.');
  });

  testWidgets('its page has the figures and the source, and nothing to vote on', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final repo = HazardRepository(deviceId: 'me', persist: false, clock: () => _now)
      ..receive([HazardEvent.report('volcano:fuego:1', _eruption(alert: 'red'))]);
    addTearDown(repo.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: repo),
        ],
        child: MaterialApp(
          builder: (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => showHazardDetailsSheet(context, 'volcano:fuego'), child: const Text('open')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Fuego eruption'), findsOneWidget);
    expect(find.text('Ash up to 4,600 m, moving north'), findsOneWidget);
    expect(find.text('USGS alert: red'), findsOneWidget);
    expect(find.text('Stay out of the 10 km danger zone'), findsOneWidget);
    expect(find.textContaining('4600 m moving N'), findsNothing, reason: 'those words are for older apps');
    expect(find.text("It's gone"), findsNothing);
  });
}
