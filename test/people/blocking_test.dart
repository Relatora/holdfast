import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/contamination/contaminants.dart';
import 'package:holdfast/contamination/sample.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _t0 = DateTime.utc(2026, 12, 28, 12);

HazardEvent _report(String id, String by, {bool official = false, double lat = 10}) => HazardEvent.report(
  'e-$id',
  Hazard(
    id: id,
    type: HazardType.fire,
    severity: HazardSeverity.high,
    latitude: lat,
    longitude: 20,
    reportedBy: by,
    reportedAt: _t0,
    official: official,
  ),
);

HazardEvent _vote(String on, String by, {VoteKind kind = VoteKind.confirm}) => HazardEvent.vote(
  'v-$on-$by',
  on,
  HazardVote(deviceId: by, kind: kind, at: _t0.add(const Duration(minutes: 1)), distanceMeters: 100),
);

HazardEvent _sample(String id, String by) {
  final sample = Sample(
    id: id,
    contaminant: Contaminant.values.first,
    value: 1,
    method: SampleMethod.values.first,
    latitude: 10,
    longitude: 20,
    reportedBy: by,
    reportedAt: _t0,
  );
  return HazardEvent.sample('s-$id', sampleId: id, deviceId: by, at: _t0, payload: sample.toJson());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = _t0.add(const Duration(minutes: 5));
  });

  Future<HazardRepository> start() async {
    final repo = HazardRepository(deviceId: 'me', clock: () => now);
    addTearDown(repo.dispose);
    await repo.load();
    return repo;
  }

  test('what a blocked person reported is gone, and back when let in again', () async {
    final repo = await start();
    repo.receive([_report('a', 'liar'), _sample('soil', 'liar'), _report('b', 'neighbour', lat: 11)]);
    await repo.block('liar', about: 'Fire');
    expect(repo.hazards.map((h) => h.id), ['b']);
    expect(repo.samples, isEmpty);
    expect(repo.blockedPeople.single.about, 'Fire');

    await repo.unblock('liar');
    expect(repo.hazards.map((h) => h.id), unorderedEquals(['a', 'b']));
    expect(repo.samples, hasLength(1));
    expect(repo.blockedPeople, isEmpty);
  });

  test('others confirming it does not keep it, others reporting it does', () async {
    final repo = await start();
    repo.receive([_report('a', 'liar'), _vote('a', 'x'), _vote('a', 'y')]);
    await repo.block('liar', about: 'Fire');
    expect(repo.hazards, isEmpty);

    repo.receive([_report('a2', 'neighbour')]);
    expect(repo.hazards.single.reportedBy, 'neighbour');
  });

  test('their votes count for nothing', () async {
    final repo = await start();
    repo.receive([
      _report('b', 'neighbour'),
      for (final by in ['liar1', 'liar2', 'liar3']) _vote('b', by, kind: VoteKind.clear),
    ]);
    expect(repo.assess(repo.byId('b')!).clearWeight, greaterThan(0));
    for (final by in ['liar1', 'liar2', 'liar3']) {
      await repo.block(by, about: 'Fire');
    }
    expect(repo.assess(repo.byId('b')!).clearWeight, 0);
  });

  test('it lasts over a restart, and letting in again still brings all back', () async {
    final first = await start();
    first.receive([_report('a', 'liar'), _vote('a', 'x')]);
    await first.block('liar', about: 'Fire');
    // Anything recorded saves the log, without what is blocked if we got it wrong.
    await first.report(type: HazardType.flood, severity: HazardSeverity.low, latitude: 1, longitude: 1);

    final second = await start();
    expect(second.hazards.map((h) => h.type), [HazardType.flood]);
    await second.unblock('liar');
    expect(second.byId('a')!.votes, hasLength(1));
  });

  test('after 60 days theirs is forgotten, and nobody else\'s', () async {
    final first = await start();
    first.receive([_report('a', 'liar'), _vote('a', 'x'), _sample('soil', 'neighbour'), _vote('soil', 'liar')]);
    await first.block('liar', about: 'Fire');
    now = _t0.add(const Duration(days: 61));
    await first.report(type: HazardType.flood, severity: HazardSeverity.low, latitude: 1, longitude: 1);

    final second = await start();
    await second.unblock('liar');
    expect(second.byId('a'), isNull);
    expect(second.sampleById('soil'), isNotNull, reason: 'the neighbour measured it');
  });

  test('neither yourself nor an agency can be blocked', () async {
    final repo = await start();
    await repo.block('me', about: 'Fire');
    expect(repo.blockedPeople, isEmpty);

    // Anybody can put an agency's name under a report of their own.
    repo.receive([_report('q', 'usgs', official: true), _report('fake', 'usgs', lat: 12)]);
    await repo.block('usgs', about: 'Fire');
    expect(repo.hazards.map((h) => h.id), ['q']);

    repo.receive([_sample('soil', 'liar'), _sample('soil2', 'liar')..payload['official'] = true]);
    await repo.block('liar', about: 'Lead reading');
    expect(repo.samples, isEmpty, reason: 'a reading is never official, whatever it says');
  });
}
