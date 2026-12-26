import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/opening_hours.dart';

String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

void main() {
  // The 28th of December 2026 is a Monday. Of each: the hours, when, whether it
  // is open, and until when that stays so, where it matters.
  const cases = <(String, String, bool, String?)>[
    ('Mo-Fr 09:00-17:00', '2026-12-28 10:00', true, '2026-12-28T17:00'),
    ('Mo-Fr 09:00-17:00', '2026-12-28 17:00', false, '2026-12-29T09:00'),
    ('Mo-Fr 09:00-17:00', '2027-01-01 18:00', false, '2027-01-04T09:00'),
    ('24/7', '2026-12-28 03:00', true, null),
    ('Mo-Su,PH 00:00-24:00', '2026-12-28 23:59', true, null),
    ('Fr-Sa 18:00-02:00', '2026-12-26 01:30', true, '2026-12-26T02:00'),
    ('Fr-Sa 18:00-02:00', '2026-12-27 01:30', true, '2026-12-27T02:00'),
    ('Fr-Sa 18:00-02:00', '2026-12-28 01:30', false, '2027-01-01T18:00'),
    ('Fr 18:00-26:00', '2026-12-26 01:30', true, '2026-12-26T02:00'),
    ('Mo-Fr 09:00-12:00,13:00-17:00', '2026-12-28 12:30', false, '2026-12-28T13:00'),
    ('Mo-Sa 08:00-20:00; Su 10:00-18:00; PH off', '2026-12-27 09:00', false, '2026-12-27T10:00'),
    ('Mo-Su 09:00-17:00; We off', '2026-12-30 10:00', false, '2026-12-31T09:00'),
    ('Mo-Su 09:00-17:00; Dec 25 off', '2026-12-25 10:00', false, '2026-12-26T09:00'),
    ('Mo-Su 09:00-17:00; Dec 24-26 off', '2026-12-25 10:00', false, null),
    ('Nov-Mar Mo-Su 10:00-16:00; Apr-Oct Mo-Su 09:00-20:00', '2026-12-28 16:30', false, '2026-12-29T10:00'),
    ('Nov-Mar Mo-Su 10:00-16:00; Apr-Oct Mo-Su 09:00-20:00', '2026-07-01 16:30', true, '2026-07-01T20:00'),
    ('Mo-Su 09:00-17:00; 2026 Dec 20 - 2027 Jan 5 off', '2027-01-02 10:00', false, null),
    ('Mo 08:00-12:00, Tu 10:00-12:00', '2026-12-29 11:00', true, '2026-12-29T12:00'),
    ('Mo 08:00-12:00, Tu 10:00-12:00', '2026-12-28 09:00', true, '2026-12-28T12:00'),
    ('Mo,We,Fr 08:00-12:00', '2026-12-29 11:00', false, '2026-12-30T08:00'),
    ('Sa-Mo 08:00-12:00', '2026-12-27 11:00', true, null),
    ('Mo-Fr 17:00+', '2026-12-28 23:00', true, null),
    ('Mo-Fr 9:00 - 17:00', '2026-12-28 10:00', true, null),
    ('08:00-20:00', '2026-12-28 07:00', false, '2026-12-28T08:00'),
    ('Mo-Fr 08:00-17:00 "by appointment"', '2026-12-28 10:00', true, null),
    ('Mo-Fr,PH 08:00-17:00', '2026-12-28 10:00', true, null),
    ('PH,Mo-Fr 08:00-17:00', '2026-12-28 10:00', true, null),
    ('Mo-Fr 08:00-17:00; PH Mo-Fr 10:00-12:00', '2026-12-28 13:00', true, null),
    ('Mo-Fr 08:00-17:00; SH off', '2026-12-28 13:00', true, null),
    ('off', '2026-12-28 10:00', false, null),
    // The afternoon after a semicolon: not instead of the morning.
    ('Mo-Fr 06:00-11:00; Mo-Fr 15:00-22:00', '2026-12-28 10:00', true, '2026-12-28T11:00'),
    ('Mo-Fr 06:00-11:00; Mo-Fr 15:00-22:00', '2026-12-28 12:00', false, '2026-12-28T15:00'),
    // But a new time for one of the days is instead.
    ('Mo-Fr 09:00-17:00; We 09:00-12:00', '2026-12-30 14:00', false, '2026-12-31T09:00'),
    ('Mo-Fr 09:00-17:00; Mo-Fr 09:00-12:00', '2026-12-28 14:00', false, '2026-12-29T09:00'),
  ];
  for (final (hours, at, open, until) in cases) {
    test('$hours on $at', () {
      final state = OpeningHours.parse(hours)!.at(DateTime.parse(at));
      expect(state.open, open);
      if (until != null) expect(state.until, DateTime.parse(until));
    });
  }

  test('what it can\'t read in full it doesn\'t guess at', () {
    for (final hours in [
      'sunrise-sunset', 'Mo[1] 10:00-12:00', 'week 1-53/2 Mo 10:00-12:00', 'Mo-Fr', '', 'PH off', 'by request', //
      'Mo-Fr 09:00-17:00 closed', 'Easter off; Mo 10:00-12:00', 'Mo-Fr 25:00-26:00', 'SH Mo-Fr 10:00-12:00',
      'Mo-Fr 09:00-17:00; SH Mo-Fr 10:00-12:00', 'Hours vary', 'Mo-Fr 07:30-17:00; Sa "by appointment"',
      'Fr closed', 'Mo, Su off', 'Dec 24-26 off',
      // Is Saturday off in summer only, or always?
      'Mar-Oct: Mo-Fr 10:00-19:00; Sa off',
    ]) {
      expect(OpeningHours.parse(hours), isNull, reason: hours);
    }
    expect(OpeningHours.parse(null), isNull);
  });

  test('a list says it in a few words', () {
    String? says(String hours, String when, {double? longitude}) {
      final now = DateTime.parse(when);
      return openNow(hours, longitude: longitude ?? now.timeZoneOffset.inMinutes / 4, now: now, clock: _clock);
    }

    expect(says('Mo-Fr 09:00-17:00', '2026-12-28 10:00'), 'Open until 17:00');
    expect(says('Mo-Fr 09:00-17:00', '2026-12-28 08:00'), 'Closed, opens at 9:00');
    expect(says('Mo-Fr 09:00-17:00', '2026-12-28 18:00'), 'Closed, opens tomorrow at 9:00');
    expect(says('Mo-Fr 09:00-17:00', '2027-01-01 18:00'), 'Closed, opens Monday at 9:00');
    expect(says('24/7', '2026-12-28 18:00'), 'Open');
    expect(says('off', '2026-12-28 18:00'), 'Closed');
    expect(says('call us', '2026-12-28 18:00'), isNull);
    // What time is it there? Not what it is here.
    final here = DateTime.parse('2026-12-28 10:00').timeZoneOffset.inMinutes / 4;
    expect(says('Mo-Fr 09:00-17:00', '2026-12-28 10:00', longitude: here - 90), isNull);
    expect(says('Mo-Fr 09:00-17:00', '2026-12-28 10:00', longitude: here + 90), isNull);
  });
}
