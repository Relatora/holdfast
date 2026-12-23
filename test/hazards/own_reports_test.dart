import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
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
}
