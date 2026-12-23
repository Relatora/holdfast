import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/hazards/reputation.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _t0 = DateTime.utc(2026, 12, 23, 12);
final _later = _t0.add(const Duration(hours: 1));

HazardVote _vote(String device, VoteKind kind, int minute) =>
    HazardVote(deviceId: device, kind: kind, at: _t0.add(Duration(minutes: minute)), distanceMeters: 100);

Hazard _fire(List<HazardVote> votes, {bool official = false, HazardType type = HazardType.fire}) => Hazard(
  id: 'h',
  type: type,
  severity: HazardSeverity.high,
  latitude: 42.97,
  longitude: -82.4,
  reportedBy: 'me',
  reportedAt: _t0,
  official: official,
  votes: votes,
);

HazardStatus _status(List<HazardVote> votes, {bool official = false}) =>
    assessHazard(_fire(votes, official: official), _later).status;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the rule', () {
    test('the reporter can take a report back, and put it back', () {
      expect(_status([_vote('me', VoteKind.clear, 1)]), HazardStatus.withdrawn);
      expect(_status([_vote('me', VoteKind.clear, 1), _vote('me', VoteKind.confirm, 2)]), HazardStatus.unverified);
      expect(HazardStatus.withdrawn.isActive, isFalse);
    });

    test('nobody else can: their vote only disputes it', () {
      expect(_status([_vote('x', VoteKind.clear, 1)]), HazardStatus.disputed);
    });

    test('anyone else who still sees it keeps it up, whichever came first', () {
      expect(_status([_vote('x', VoteKind.confirm, 1), _vote('me', VoteKind.clear, 2)]), HazardStatus.unverified);
      expect(_status([_vote('me', VoteKind.clear, 1), _vote('x', VoteKind.confirm, 2)]), HazardStatus.unverified);
      expect(
        _status([_vote('x', VoteKind.confirm, 1), _vote('y', VoteKind.confirm, 1), _vote('me', VoteKind.clear, 2)]),
        HazardStatus.verified,
      );
    });

    test('once they no longer see it either, it is gone', () {
      expect(
        _status([_vote('x', VoteKind.confirm, 1), _vote('me', VoteKind.clear, 2), _vote('x', VoteKind.clear, 3)]),
        HazardStatus.withdrawn,
      );
    });

    test('an official report is not one device\'s to take back', () {
      // But for what its feed keeps up to date: see onlyItsFeedDecides.
      final flood = _fire([_vote('me', VoteKind.clear, 1)], official: true, type: HazardType.flood);
      expect(assessHazard(flood, _later).status, HazardStatus.verified);
    });

    test('every phone agrees, in whatever order the events reach it', () {
      final events = [
        HazardEvent.report('r', _fire(const [])),
        HazardEvent.vote('b', 'h', _vote('me', VoteKind.clear, 1)),
        HazardEvent.vote('c', 'h', _vote('x', VoteKind.confirm, 2)),
        HazardEvent.vote('d', 'h', _vote('x', VoteKind.clear, 3)),
      ];
      HazardStatus after(Iterable<HazardEvent> e) => assessHazard(foldHazardEvents(e)['h']!, _later).status;
      expect(after(events), HazardStatus.withdrawn);
      expect(after(events.reversed), HazardStatus.withdrawn);
      expect(after(events.take(3)), HazardStatus.unverified);
      expect(after(events.take(3).toList().reversed), HazardStatus.unverified);
    });

    test('owning up costs nothing, but does not undo being voted away', () {
      final own = _vote('me', VoteKind.clear, 9);
      expect(outcomeOf(_fire([own]), _later), ReportOutcome.unknown);
      expect(outcomeOf(_fire([own, _vote('x', VoteKind.clear, 1)]), _later), ReportOutcome.unknown);
      final votedAway = _fire([
        own,
        for (final d in ['x', 'y', 'z']) _vote(d, VoteKind.clear, 1),
      ]);
      expect(outcomeOf(votedAway, _later), ReportOutcome.falseAlarm);
      expect(outcomeOf(votedAway, _t0.add(const Duration(days: 30))), ReportOutcome.falseAlarm);
    });
  });

  group('on your own report\'s page', () {
    late DateTime now;
    late HazardRepository repo;
    late AppSettings settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'batterySaver': true});
      settings = await AppSettings.load();
      now = _t0;
      repo = HazardRepository(deviceId: 'me', clock: () => now = now.add(const Duration(seconds: 1)));
    });
    tearDown(() => repo.dispose());

    Future<Hazard> open(WidgetTester tester, {List<HazardVote> votes = const []}) async {
      final mine = await repo.report(
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: 42.97,
        longitude: -82.4,
      );
      repo.receive([for (final (i, v) in votes.indexed) HazardEvent.vote('v$i', mine.id, v)]);
      now = _later;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: repo),
            ChangeNotifierProvider.value(value: settings),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showHazardDetailsSheet(context, mine.id),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return mine;
    }

    testWidgets('one tap takes it back, and Undo returns it', (tester) async {
      final mine = await open(tester);
      final button = find.text('Take back my report');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(button, findsNothing, reason: 'the page closes');
      expect(repo.shows(repo.byId(mine.id)!, showUnverified: true), isFalse);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(repo.shows(repo.byId(mine.id)!, showUnverified: false), isTrue);
    });

    testWidgets('once someone else has seen it, the page says why it stays', (tester) async {
      await open(tester, votes: [_vote('x', VoteKind.confirm, 5)]);
      expect(find.text('Take back my report'), findsNothing);
      expect(find.textContaining("You can't take it back now: someone else says it's still there"), findsOneWidget);
    });
  });
}
