import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/signs/added_sign.dart';
import 'package:latlong2/latlong.dart';

const _corner = LatLng(45.42, -75.70);
final _start = DateTime.utc(2026, 12, 30, 12);
LatLng _off(double meters, double way) => const Distance().offset(_corner, meters, way);

var _n = 0;
HazardEvent _adds(String who, {RoadSign sign = RoadSign.light, LatLng at = _corner, int? way, int after = 0, String? id}) {
  final when = _start.add(Duration(minutes: after)), name = id ?? '$who-${_n++}';
  return HazardEvent.sign(
    'e-$name',
    signId: name,
    deviceId: who,
    at: when,
    payload: AddedSign(id: name, sign: sign, at: at, way: way, by: who, when: when).toJson(),
  );
}

HazardEvent _says(String who, String id, {required bool there, required int after}) => HazardEvent.vote(
  'v${_n++}',
  id,
  HazardVote(
    deviceId: who,
    kind: there ? VoteKind.confirm : VoteKind.clear,
    at: _start.add(Duration(minutes: after)),
  ),
);

List<SignSpot> _fold(List<HazardEvent> events) => foldSigns(events, now: _start.add(const Duration(days: 400)));

void main() {
  test('one person\'s sign is theirs alone, and a second makes it everybody\'s', () {
    final one = _fold([_adds('ann')]).single;
    expect((one.isFor('ann'), one.isFor('bob')), (true, false));

    // Added on their own, from another corner of the junction.
    final both = _fold([_adds('ann'), _adds('bob', at: _off(30, 45), after: 60)]).single;
    expect(both.people, 2);
    expect((both.isFor('ann'), both.isFor('bob'), both.isFor('cleo')), (true, true, true));
    expect(both.at, _corner, reason: 'it stays where it was');
  });

  test('one person twice is one person', () {
    final spot = _fold([_adds('ann'), _adds('ann', after: 5)]).single;
    expect((spot.people, spot.isShared), (1, false));
  });

  test('the next junction, another kind and another way in are signs of their own', () {
    expect(_fold([_adds('ann'), _adds('bob', at: _off(70, 90))]), hasLength(2));
    expect(_fold([_adds('ann'), _adds('bob', sign: RoadSign.stop, way: 90)]), hasLength(2));
    final ways = _fold([
      _adds('ann', sign: RoadSign.stop, way: 355),
      _adds('bob', sign: RoadSign.stop, way: 88),
      _adds('cleo', sign: RoadSign.stop, way: 10),
    ]);
    expect(ways.map((s) => s.people), [2, 1], reason: '355 and 10 degrees are one way in');
    expect(ways.first.first.isFor(180), isFalse);
  });

  test('a row of junctions does not grow into one', () {
    final row = _fold([for (var i = 0; i < 6; i++) _adds('p$i', at: _off(i * 40.0, 90), after: i)]);
    for (final spot in row) {
      expect(spot.people, lessThanOrEqualTo(2));
    }
  });

  test('taking it back is enough for your own, and leaves another\'s', () {
    final mine = _adds('ann', id: 'mine');
    expect(_fold([mine, _says('ann', 'mine', there: false, after: 1)]), isEmpty);
    final left = _fold([mine, _adds('bob', after: 2), _says('ann', 'mine', there: false, after: 3)]).single;
    expect((left.isFor('ann'), left.isFor('bob'), left.isShared), (false, true, false));
    // And putting it back.
    expect(
      _fold([mine, _says('ann', 'mine', there: false, after: 1), _says('ann', 'mine', there: true, after: 2)]).single.isFor('ann'),
      isTrue,
    );
  });

  test('it takes two others to take a sign away, and one to bring it back', () {
    final events = [_adds('ann', id: 'a'), _adds('bob', id: 'b', after: 1), _says('cleo', 'a', there: false, after: 10)];
    final doubted = _fold(events).single;
    expect((doubted.isFor('cleo'), doubted.isFor('dan')), (false, true));
    // Said of the other one's: it is the same sign.
    events.add(_says('dan', 'b', there: false, after: 11));
    final gone = _fold(events).single;
    expect(gone.isGone, isTrue);
    expect(gone.isFor('ann'), isFalse, reason: 'it was taken down since');
    events.add(_adds('eve', after: 20));
    expect(_fold(events).single.isFor('dan'), isFalse, reason: 'dan saw that it isn\'t');
    expect(_fold(events).single.isFor('finn'), isTrue);
  });

  test('the order the news comes in changes nothing', () {
    final events = [
      _adds('ann', id: 'a'),
      _adds('bob', id: 'b', at: _off(35, 90), after: 1),
      _adds('cleo', id: 'c', at: _off(60, 90), after: 2),
      _says('dan', 'b', there: false, after: 5),
      _says('ann', 'a', there: false, after: 6),
      _says('ann', 'a', there: true, after: 7),
      _adds('eve', id: 'e', sign: RoadSign.stop, way: 12, after: 3),
    ];
    String all(List<HazardEvent> events) =>
        [for (final s in _fold(events)) '${s.id} ${(s.ids.toList()..sort())} ${s.people} ${s.isGone}'].join('\n');
    final expected = all(events);
    for (var seed = 0; seed < 40; seed++) {
      expect(all([...events, events.first]..shuffle(math.Random(seed))), expected);
    }
  });

  test('what makes no sense is no sign', () {
    final good = AddedSign(id: 'a', sign: RoadSign.stop, at: _corner, way: 90, by: 'ann', when: _start).toJson();
    expect(AddedSign.tryFromJson(good)!.way, 90);
    for (final bad in [
      {'way': null},
      {'sign': 'rail'},
      {'sign': 'roundabout'},
      {'lat': 91},
      {'lat': 'x'},
      {'reportedAt': 'soon'},
      {'reportedBy': null},
    ]) {
      expect(AddedSign.tryFromJson({...good, ...bad}), isNull, reason: '$bad');
    }
    // A corner in another town would put lights there.
    final far = AddedSign.tryFromJson({
      ...good,
      'also': [
        [45.4201, -75.70],
        [46.0, -75.70],
        ['x', 3],
        7,
      ],
    });
    expect(far!.also, hasLength(1));
  });

  test('one from a clock that is years ahead waits', () {
    expect(foldSigns([_adds('ann', after: 60)], now: _start), isEmpty);
  });
}
