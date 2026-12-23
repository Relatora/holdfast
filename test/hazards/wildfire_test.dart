import 'package:flutter_map/flutter_map.dart';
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
import 'package:holdfast/hazards/hazards_sheet.dart';
import 'package:holdfast/map/fire_dots.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.utc(2026, 12, 23, 20);
const _here = LatLng(36.0, -82.8);

/// A fire that began [km] north of here, from an agency's list unless told
/// otherwise.
Hazard _fire({
  double km = 0,
  double hectares = 12,
  double? contained,
  bool held = false,
  bool official = true,
  Duration ago = const Duration(hours: 14),
  int revision = 1,
  String name = 'Greene Mountain',
  String id = 'nifc:2026-TNCNF-000448',
}) {
  final at = const Distance().offset(_here, km * 1000, 0);
  return Hazard(
    id: id,
    type: HazardType.fire,
    severity: HazardSeverity.moderate,
    latitude: at.latitude,
    longitude: at.longitude,
    description: official ? 'Greene Mountain, about 12 ha: Greene, TN' : '',
    reportedBy: official ? 'nifc' : 'someone',
    reportedAt: _now.subtract(ago),
    official: official,
    details: {
      if (official) ...{
        ...hazardDetails(
          wildfire: FireDetails(name: name, hectares: hectares, place: 'Greene, TN', contained: contained, held: held),
          source: ReportSource(name: 'National Interagency Fire Center', url: Uri.parse('https://www.nifc.gov/x')),
        ),
        revisionKey: revision,
      },
    },
  );
}

HazardVote _vote(String device, VoteKind kind, {int minutesAgo = 5}) => HazardVote(
  deviceId: device,
  kind: kind,
  at: _now.subtract(Duration(minutes: minutesAgo)),
  distanceMeters: 100,
);

Outlook _outlook(List<Hazard> hazards) => outlookFor(_here, hazards, now: _now, confirmed: (_) => true);

Statement _says(List<Hazard> hazards) => describe(_outlook(hazards), _now, here: true, clock: (t) => '${t.hour}:00');

List<Warning> _warnings(List<Hazard> hazards) => warningsFor(
  _outlook(hazards),
  const [],
  isMine: (_) => false,
  direction: (_) => 'north',
  clock: (t) => '${t.hour}:00',
);

void main() {
  group('what the agency says', () {
    test('survives the trip through a report', () {
      final read = Hazard.fromJson(_fire(contained: 20, held: true).toJson()).wildfire!;
      expect(
        (read.name, read.hectares, read.place, read.contained, read.held),
        ('Greene Mountain', 12.0, 'Greene, TN', 20.0, true),
      );
      expect(_fire(official: false).wildfire, isNull);
    });

    test('nonsense is not a fire', () {
      expect(FireDetails.fromJson({'name': 'x'}), isNull);
      expect(FireDetails.fromJson({'name': 'x', 'hectares': -1}), isNull);
      expect(FireDetails.fromJson({'name': 7, 'hectares': 5, 'contained': 900})?.contained, isNull);
    });

    test('reads like a sentence', () {
      String label(String name) => FireDetails(name: name, hectares: 1).label;
      expect(label('Greene Mountain'), 'Greene Mountain fire');
      expect(label('Wonderland Complex'), 'Wonderland Complex');
      expect(label('Fire 26LA-BOURNE'), 'Fire 26LA-BOURNE');
      expect(label(''), 'Wildfire');
      expect(const FireDetails(name: '', hectares: 41000).size, 'about 41,000 ha');
      expect(const FireDetails(name: '', hectares: 310000).size, 'about 310,000 ha');
      expect(const FireDetails(name: '', hectares: 1, contained: 85, held: true).control, '85% contained');
      expect(const FireDetails(name: '', hectares: 1).control, isNull);
    });
  });

  group('who decides', () {
    HazardStatus status(List<HazardVote> votes, {bool official = true, Duration ago = const Duration(hours: 14)}) =>
        assessHazard(votes.fold(_fire(official: official, ago: ago), (h, v) => h.withVote(v)), _now).status;

    test('people who see no flames cannot clear an official fire', () {
      final gone = [_vote('a', VoteKind.clear), _vote('b', VoteKind.clear), _vote('c', VoteKind.clear)];
      expect(status(gone), HazardStatus.verified);
      expect(status(gone, official: false), HazardStatus.cleared);
    });

    test('the agency can, and can bring it back', () {
      expect(status([_vote('nifc', VoteKind.clear)]), HazardStatus.withdrawn);
      expect(status([_vote('nifc', VoteKind.clear), _vote('a', VoteKind.confirm)]), HazardStatus.withdrawn);
      expect(
        status([_vote('nifc', VoteKind.clear, minutesAgo: 60), _vote('nifc', VoteKind.confirm)]),
        HazardStatus.verified,
      );
    });

    test('a week without news and it leaves by itself; news keeps it', () {
      expect(status([], ago: const Duration(days: 8)), HazardStatus.expired);
      final old = _fire(ago: const Duration(days: 8)), news = _fire(ago: const Duration(days: 1), revision: 2);
      final folded = foldHazardEvents([HazardEvent.report('b', news), HazardEvent.report('a', old)]);
      expect(assessHazard(folded.values.single, _now).status, HazardStatus.verified);
    });
  });

  group('the ground it covers', () {
    test('is a circle as large as what burned, and never less than any fire gets', () {
      expect(dangerZoneMeters(_fire(hectares: 12)), 500);
      expect(dangerZoneMeters(_fire(official: false)), 500);
      expect(dangerZoneMeters(_fire(hectares: 41000)), closeTo(11424, 5));
      expect(zoneRings(_fire(hectares: 41000)).single.label, 'Burned: about 41,000 ha');
      expect(zoneRings(_fire(official: false)), isEmpty);
    });

    test('is kept out of by directions', () {
      expect(avoidAreas([_fire(hectares: 41000)], now: _now).first.radiusMeters, closeTo(11424, 5));
    });
  });

  group('where you are', () {
    test('at the spot where it began', () {
      expect(_says([_fire()]).headline, 'Fire where you are');
    });

    test('inside the circle it may be, and nobody pretends to know', () {
      final says = _says([_fire(km: 8, hectares: 41000, contained: 20)]);
      expect(says.state, OutlookState.now);
      expect(says.headline, 'A wildfire may be where you are');
      expect(
        says.detail,
        startsWith('The Greene Mountain fire, about 41,000 ha, 20% contained. Its edge isn\'t known'),
      );
      final car = describeForCar(_outlook([_fire(km: 8, hectares: 41000)]), clock: (t) => '');
      expect(car.headline, 'Wildfire may be here');
    });

    test('near by, its smoke could come; counted from its edge', () {
      final says = _says([_fire(km: 12)]);
      expect(says.state, OutlookState.soon);
      expect(says.headline, 'Smoke could reach you');
      expect(says.detail, startsWith('The Greene Mountain fire, about 12 ha, began 12 km away.'));
      expect(_says([_fire(km: 24)]).state, OutlookState.clear);
      expect(_says([_fire(km: 24, hectares: 41000)]).state, OutlookState.soon);
    });

    test('a warning for one close by, none for one that is not', () {
      expect(_warnings([_fire(km: 8, hectares: 41000)]).single.level, WarningLevel.now);
      expect(_warnings([_fire(km: 12)]).single.level, WarningLevel.soon);
      expect(_warnings([_fire(km: 40)]), isEmpty);
    });

    test('one far away is only on the map', () {
      bool distant(Hazard h) => isDistant(h, _here.latitude, _here.longitude);
      expect(distant(_fire(km: 190)), isFalse);
      expect(distant(_fire(km: 210)), isTrue);
      expect(distant(_fire(km: 210, hectares: 310000)), isFalse, reason: 'its edge is nearer');
      expect(distant(_fire(km: 900, official: false)), isFalse, reason: 'somebody meant to tell you');
      expect(_outlook([_fire(km: 210)]).threats, isEmpty);
    });
  });

  test('fires that would hide each other are dots; one on its own, or reported by someone, never is', () {
    final crowd = [_fire(id: 'a'), _fire(id: 'b', km: 20), _fire(id: 'far', km: 900), _fire(id: 'me', official: false)];
    expect(fireDotIds(crowd, 5), {'a', 'b'});
    expect(fireDotIds(crowd, fireMarkerZoom), isEmpty);
    expect(fireDotIds(crowd, 2), {'a', 'b', 'far'}, reason: 'from space, 900 km is close');
    expect(fireDotSize(0.5, 7), 7);
    expect(fireDotSize(1000, 7), closeTo(12, 0.01));
    expect(fireDotSize(310000, 7), lessThan(17));
    expect(fireDotSize(310000, 3), lessThan(8), reason: 'a speck at the size of a continent');
  });

  testWidgets('a dot says which fire it is, and opens it', (tester) async {
    Hazard? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: FlutterMap(
          options: const MapOptions(initialCenter: _here, initialZoom: 5),
          children: [
            Builder(builder: (context) => fireDotLayer(context, [_fire()], zoom: 5, onTap: (fire) => opened = fire)),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(RegExp('Greene Mountain fire, about 12 ha')));
    // The map waits to see whether a second tap follows.
    await tester.pump(const Duration(milliseconds: 400));
    expect(opened?.wildfire?.name, 'Greene Mountain');
  });

  group('screens', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<HazardRepository> pump(WidgetTester tester, List<Hazard> hazards, void Function(BuildContext) open) async {
      tester.view.physicalSize = const Size(1000, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final repo = HazardRepository(deviceId: 'me', persist: false, clock: () => _now);
      final settings = await AppSettings.load();
      addTearDown(repo.dispose);
      repo.receive([for (final h in hazards) HazardEvent.report('${h.id}:1', h)]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<HazardRepository>.value(value: repo),
            ChangeNotifierProvider<AppSettings>.value(value: settings),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(onPressed: () => open(context), child: const Text('open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('its page has the figures and the source, and nothing to vote on', (tester) async {
      final fire = _fire(contained: 20);
      await pump(tester, [fire], (context) => showHazardDetailsSheet(context, fire.id));
      expect(find.text('Greene Mountain fire'), findsOneWidget);
      expect(find.text('About 12 ha, 20% contained'), findsOneWidget);
      expect(find.text('Greene, TN'), findsOneWidget);
      expect(find.textContaining('last word 14 h ago'), findsOneWidget);
      expect(find.textContaining('National Interagency Fire Center'), findsOneWidget);
      expect(find.textContaining('Leaves the map when it is under control'), findsOneWidget);
      expect(find.text("It's gone"), findsNothing);
      expect(find.text('Still there'), findsNothing);
    });

    testWidgets('a fire somebody reported is still voted on', (tester) async {
      final fire = _fire(official: false, id: 'someones');
      await pump(tester, [fire], (context) => showHazardDetailsSheet(context, fire.id));
      expect(find.text("It's gone"), findsOneWidget);
    });

    testWidgets('the list names it, and keeps distant ones behind a switch', (tester) async {
      await pump(tester, [
        _fire(km: 20, contained: 50),
        _fire(km: 900, id: 'nifc:far', name: 'Marsh 2'),
      ], (context) => showHazardsSheet(context, from: _here));
      expect(find.text('Hazards (1)'), findsOneWidget);
      expect(find.text('Greene Mountain fire'), findsOneWidget);
      expect(find.text('about 12 ha · 50% contained · official'), findsOneWidget);
      await tester.tap(find.text('1 distant fire'));
      await tester.pumpAndSettle();
      expect(find.text('Marsh 2 fire'), findsOneWidget);
    });
  });
}
