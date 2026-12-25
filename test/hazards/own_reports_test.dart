import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('your own report shows at once; someone else\'s waits to be confirmed', () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.utc(2026, 12, 22, 12);
    final repo = HazardRepository(deviceId: 'me', clock: () => now);
    addTearDown(repo.dispose);
    final mine = await repo.report(
      type: HazardType.fire,
      severity: HazardSeverity.high,
      latitude: 42.97,
      longitude: -82.4,
    );
    final theirs = Hazard(
      id: 'theirs',
      type: HazardType.fire,
      severity: HazardSeverity.high,
      latitude: 42.97,
      longitude: -82.4,
      reportedBy: 'a stranger',
      reportedAt: now,
    );

    expect(repo.isMine(mine), isTrue);
    expect(repo.shows(mine, showUnverified: false), isTrue);
    expect(repo.shows(theirs, showUnverified: false), isFalse);
    expect(repo.shows(theirs, showUnverified: true), isTrue);
  });

  group('reported twice on one spot', () {
    late HazardRepository repo;
    late DateTime now;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      now = DateTime.utc(2026, 12, 22, 12);
      repo = HazardRepository(deviceId: 'me', clock: () => now = now.add(const Duration(seconds: 1)));
    });
    tearDown(() => repo.dispose());

    Future<Hazard> report(HazardType type, {double latitude = -33.86, double longitude = 151.2}) =>
        repo.report(type: type, severity: HazardSeverity.moderate, latitude: latitude, longitude: longitude);
    List<String> live() => [for (final h in repo.myLiveReports) h.id];

    test('both go when one is taken back, and Undo returns both', () async {
      final first = await report(HazardType.police);
      final again = await report(HazardType.police, latitude: -33.86004);
      expect(live(), [again.id], reason: 'it is one thing, reported twice');
      await repo.takeBack(again.id, doubles: true);
      expect(live(), isEmpty);
      await repo.putBack(again.id);
      expect(live(), [again.id]);
      expect(repo.byId(again.id)!.reports.map((r) => r.id), [first.id, again.id]);
    });

    test('something else, or somewhere else, stays', () async {
      final police = await report(HazardType.police);
      final crash = await report(HazardType.crash);
      final other = await report(HazardType.police, latitude: -33.87);
      await repo.takeBack(police.id, doubles: true);
      expect(live(), unorderedEquals([crash.id, other.id]));
    });

    test('undoing a slip leaves the earlier one', () async {
      final meant = await report(HazardType.police);
      final slip = await report(HazardType.police);
      await repo.takeBack(slip.id);
      expect(live(), [meant.id]);
    });

    test('Undo leaves alone what had been taken back before', () async {
      final first = await report(HazardType.police);
      await repo.takeBack(first.id);
      final again = await report(HazardType.police);
      await repo.takeBack(again.id, doubles: true);
      await repo.putBack(again.id);
      expect(live(), [again.id]);
    });

    test('one that somebody else saw stays up', () async {
      final seen = await report(HazardType.police);
      repo.receive([
        HazardEvent.vote('v', seen.id, HazardVote(deviceId: 'x', kind: VoteKind.confirm, at: now, distanceMeters: 100)),
      ]);
      final again = await report(HazardType.police);
      expect(repo.canTakeBack(again), isFalse, reason: 'it would stay, and look as if nothing had happened');
      await repo.takeBack(again.id, doubles: true);
      expect(live(), [seen.id]);
    });
  });
}
