/// When a place is open, from what OpenStreetMap says: "Mo-Fr 09:00-17:00;
/// Sa 10:00-14:00; PH off".
///
/// Reads what nearly all places have, and nothing by half: of hours that it
/// doesn't understand in full (sunset, every second Tuesday) it says that it
/// doesn't know. A wrong "closed" is worse than none.
library;

import 'package:flutter/foundation.dart';

/// Open or closed at some moment, and when that changes: null when it doesn't
/// within a week.
typedef OpenState = ({bool open, DateTime? until});

class OpeningHours {
  OpeningHours._(this._rules, {this.byAppointment = false});

  final List<_Rule> _rules;

  /// Somebody has to have made an appointment, or called first.
  final bool byAppointment;

  /// Null when [text] can't be read, or says nothing.
  static OpeningHours? parse(String? text) {
    if (text == null || text.trim().isEmpty || text.length > 400) return null;
    var plain = text.toLowerCase().replaceAll('–', '-').replaceAll('—', '-').trim();
    final byAppointment = plain.contains('appointment');
    plain = plain.replaceAll(RegExp('"[^"]*"'), ' ').trim();
    // "or else": what comes after it is only for when nobody knows.
    plain = plain.split('||').first;
    final rules = <_Rule>[];
    for (final (i, part) in _parts(plain).indexed) {
      switch (_Rule.parse(part.text, adds: part.adds)) {
        case final _Rule rule:
          rules.add(rule);
        case _Unread.holiday:
          continue; // Which days are holidays isn't known here.
        case _Unread.empty when i > 0 || plain.endsWith(';'):
          continue;
        default:
          return null;
      }
    }
    if (rules.isEmpty) return null;
    // "Fr closed" and nothing else: when it is open, nobody has said.
    if (rules.every((r) => r.spans.isEmpty) && !rules.any((r) => r.days == null && r.dates == null)) return null;
    for (final (i, rule) in rules.indexed.skip(1)) {
      // "Mar-Oct: Mo-Fr 10:00-19:00; Sa off": the months of the one before may
      // be meant for this one too, or not.
      if (rule.dates == null && rules[i - 1].dates != null && rules[i - 1].spans.isNotEmpty) return null;
    }
    return OpeningHours._(rules, byAppointment: byAppointment);
  }

  /// The rules one by one. Between two of them is a semicolon, or a comma
  /// before a day: "Mo 08:00-12:00, Tu 10:00-12:00".
  static Iterable<({String text, bool adds})> _parts(String text) sync* {
    for (final rule in text.split(';')) {
      final pieces = rule.split(',');
      var whole = pieces.first;
      var adds = false;
      for (final piece in pieces.skip(1)) {
        // After a time, a day begins something new. After a day it is one more.
        if (_endsInTime.hasMatch(whole) && _beginsWithDay.hasMatch(piece)) {
          yield (text: whole.trim(), adds: adds);
          whole = piece;
          adds = true;
        } else {
          whole = '$whole,$piece';
        }
      }
      yield (text: whole.trim(), adds: adds);
    }
  }

  static final _endsInTime = RegExp(r'(\d{1,2}:\d{2}\+?|24/7|off|closed)\s*$');
  static final _beginsWithDay = RegExp(r'^\s*(mo|tu|we|th|fr|sa|su|ph|sh|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)\b');

  /// The minutes of [day] in which it is open, from its midnight on: after
  /// 24 × 60 they are in the night that follows.
  List<_Span> _spansOf(DateTime day) {
    var spans = const <_Span>[];
    _Rule? last;
    for (final rule in _rules) {
      if (!rule.isOn(day)) continue;
      // A later rule takes the place of an earlier one, for its days. But one
      // for the very same days is the afternoon, after a semicolon that was
      // meant to be a comma.
      spans = rule.adds || last != null && rule.goesOnAfter(last) ? [...spans, ...rule.spans] : rule.spans;
      last = rule;
    }
    return spans;
  }

  bool _isOpen(DateTime at) {
    final today = DateTime.utc(at.year, at.month, at.day), minute = at.hour * 60 + at.minute;
    return _spansOf(today).any((s) => minute >= s.from && minute < s.to) ||
        _spansOf(today.subtract(const Duration(days: 1))).any((s) => minute + 1440 >= s.from && minute + 1440 < s.to);
  }

  /// Whether it is open at [at], by the clock on its wall: only the year, day
  /// and time of it count, not the zone.
  OpenState at(DateTime at) {
    final then = DateTime.utc(at.year, at.month, at.day, at.hour, at.minute);
    final open = _isOpen(then);
    // It can only change where a span of one of these days begins or ends.
    final edges = <DateTime>[
      for (var d = -1; d <= 7; d++)
        if (DateTime.utc(at.year, at.month, at.day + d) case final day)
          for (final s in _spansOf(day)) ...[
            day.add(Duration(minutes: s.from)),
            day.add(Duration(minutes: s.to)),
          ],
      // Or at midnight, when another rule takes over.
      for (var d = 1; d <= 7; d++) DateTime.utc(at.year, at.month, at.day + d),
    ]..sort();
    for (final edge in edges) {
      if (edge.isAfter(then) && _isOpen(edge) != open) {
        return (open: open, until: DateTime(edge.year, edge.month, edge.day, edge.hour, edge.minute));
      }
    }
    return (open: open, until: null);
  }
}

/// "at 9:00 AM", "tomorrow at 9:00 AM" or "Monday at 9:00 AM", for a time
/// within a week of [now].
String openingTime(DateTime when, {required DateTime now, required String Function(DateTime) clock}) {
  final days = DateTime.utc(when.year, when.month, when.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  return switch (days) {
    <= 0 => 'at ${clock(when)}',
    1 => 'tomorrow at ${clock(when)}',
    _ => '${_weekdays[when.weekday - 1]} at ${clock(when)}',
  };
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// "Open until 5:00 PM" or "Closed, opens tomorrow at 9:00 AM", for a list of
/// places. Null when [hours] can't be read, and for a place so far to the east
/// or the west ([longitude]) that the clocks there say something else.
String? openNow(
  String? hours, {
  required double longitude,
  required DateTime now,
  required String Function(DateTime) clock,
}) {
  // Clocks run up to two and a half hours ahead of the sun, and little behind.
  final ahead = now.timeZoneOffset.inMinutes / 60 - longitude / 15;
  if (hours == null || ahead < -1 || ahead > 2.5) return null;
  final state = OpeningHours.parse(hours)?.at(now);
  return switch (state) {
    null => null,
    (open: true, until: null) => 'Open',
    (open: true, :final until?) => until.difference(now) < const Duration(hours: 24) ? 'Open until ${clock(until)}' : 'Open',
    (open: false, until: null) => 'Closed',
    (open: false, :final until?) => 'Closed, opens ${openingTime(until, now: now, clock: clock)}',
  };
}

typedef _Span = ({int from, int to});

enum _Unread { holiday, empty, unknown }

/// "Mo-Fr 09:00-12:00,13:00-17:00", or "Dec 25 off".
class _Rule {
  _Rule(this.days, this.dates, this.spans, {required this.adds});

  /// Monday is 1. Null is every day.
  final Set<int>? days;
  final List<_Dates>? dates;

  /// None: it is closed on those days.
  final List<_Span> spans;
  final bool adds;

  bool isOn(DateTime day) =>
      (days == null || days!.contains(day.weekday)) && (dates == null || dates!.any((d) => d.holds(day)));

  /// Whether this is for the same days as [other], and for other hours.
  bool goesOnAfter(_Rule other) =>
      dates == null &&
      other.dates == null &&
      setEquals(days, other.days) &&
      spans.isNotEmpty &&
      other.spans.isNotEmpty &&
      !spans.any((s) => other.spans.any((o) => s.from < o.to && o.from < s.to));

  static const _dayNames = ['mo', 'tu', 'we', 'th', 'fr', 'sa', 'su'];
  static const _monthNames = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

  static final _day = RegExp(r'^(mo|tu|we|th|fr|sa|su|ph|sh)(?:\s*-\s*(mo|tu|we|th|fr|sa|su))?(?=[\s,:]|$)');
  static final _date = RegExp(
    r'^(?:(\d{4})\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?:\s+(\d{1,2})(?!\d|:))?'
    r'(?:\s*-\s*(?:(\d{4})\s+)?(?:(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?:\s+(\d{1,2})(?!\d|:))?|(\d{1,2})(?!\d|:)))?(?=[\s,:]|$)',
  );
  static final _time = RegExp(r'^(\d{1,2}):(\d{2})\s*(?:-\s*(\d{1,2}):(\d{2})\s*(\+)?|(\+))');

  /// A [_Rule], or why it is none.
  static Object parse(String text, {required bool adds}) {
    var rest = text.trim();
    if (rest.isEmpty) return _Unread.empty;
    if (rest.startsWith('24/7')) {
      return rest == '24/7' ? _Rule(null, null, const [(from: 0, to: 1440)], adds: adds) : _Unread.unknown;
    }

    List<_Dates>? dates;
    for (var m = _date.firstMatch(rest); m != null; m = _date.firstMatch(rest)) {
      final year = int.tryParse(m[1] ?? ''), lastYear = int.tryParse(m[4] ?? '');
      final from = _monthNames.indexOf(m[2]!) + 1;
      final to = m[5] == null ? from : _monthNames.indexOf(m[5]!) + 1;
      final firstDay = int.tryParse(m[3] ?? ''), lastDay = int.tryParse(m[6] ?? m[7] ?? '');
      final isRange = m[5] != null || m[7] != null;
      (dates ??= []).add(_Dates(
        year,
        lastYear ?? year,
        from * 100 + (firstDay ?? 1),
        to * 100 + (lastDay ?? (isRange || firstDay == null ? 31 : firstDay)),
      ));
      rest = _next(rest.substring(m.end));
    }

    Set<int>? days;
    var holiday = false, school = false;
    for (var m = _day.firstMatch(rest); m != null; m = _day.firstMatch(rest)) {
      final first = _dayNames.indexOf(m[1]!);
      if (first < 0) {
        holiday = true;
        school |= m[1] == 'sh';
        // "PH,Mo" is both; "PH Mo" is a Monday that is a holiday.
        if (RegExp(r'^\s+\w').hasMatch(rest.substring(m.end)) && _day.hasMatch(rest.substring(m.end).trimLeft())) {
          return school && !rest.endsWith('off') && !rest.endsWith('closed') ? _Unread.unknown : _Unread.holiday;
        }
      } else {
        final last = m[2] == null ? first : _dayNames.indexOf(m[2]!);
        days ??= {};
        for (var d = first; ; d = (d + 1) % 7) {
          days.add(d + 1);
          if (d == last) break;
        }
      }
      rest = _next(rest.substring(m.end));
    }

    final spans = <_Span>[];
    if (rest == 'off' || rest == 'closed') {
      rest = '';
    } else if (rest == '24/7') {
      spans.add((from: 0, to: 1440));
      rest = '';
    } else {
      for (var m = _time.firstMatch(rest); m != null; m = _time.firstMatch(rest)) {
        final from = int.parse(m[1]!) * 60 + int.parse(m[2]!);
        // "17:00+" is until nobody knows when: into the small hours.
        var to = m[3] == null ? 29 * 60 : int.parse(m[3]!) * 60 + int.parse(m[4]!);
        if (m[5] != null) to = to <= from ? to + 1440 + 120 : to + 120;
        if (from > 1440 || to > 48 * 60) return _Unread.unknown;
        if (to <= from) to += 1440;
        spans.add((from: from, to: to));
        rest = _next(rest.substring(m.end), only: ',');
      }
      if (spans.isEmpty) return _Unread.unknown;
      // Hours for school holidays only. Nobody here knows when those are.
      if (school && days == null) return _Unread.unknown;
    }
    if (rest.isNotEmpty) return _Unread.unknown;
    // Only for holidays, and it isn't known which days those are.
    if (holiday && days == null) return _Unread.holiday;
    return _Rule(days, dates, spans, adds: adds);
  }

  /// What comes after one item of a list.
  static String _next(String text, {String only = ',:'}) {
    final rest = text.trimLeft();
    return rest.isNotEmpty && only.contains(rest[0]) ? rest.substring(1).trimLeft() : rest;
  }
}

/// From one day of the year to another, as month × 100 + day. It may go over
/// new year.
class _Dates {
  _Dates(this.firstYear, this.lastYear, this.from, this.to);
  final int? firstYear, lastYear;
  final int from, to;

  bool holds(DateTime day) {
    final d = day.month * 100 + day.day;
    if (firstYear case final first?) {
      final at = day.year * 10000 + d;
      final last = lastYear! == first && to < from ? first + 1 : lastYear!;
      return at >= first * 10000 + from && at <= last * 10000 + to;
    }
    return from <= to ? d >= from && d <= to : d >= from || d <= to;
  }
}

/// The hours as the map writes them, with a line for each rule.
String hoursByLine(String hours) => hours.split(';').map((rule) => rule.trim()).where((rule) => rule.isNotEmpty).join('\n');
