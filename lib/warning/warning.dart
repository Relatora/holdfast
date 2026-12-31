/// What deserves to fill the screen for a moment: an official weather alert
/// or a hazard that newly concerns the place where you are.
///
/// Plain Dart. The panel always has the answer, but only for someone who
/// looks at it. A warning is for the moment the answer changes: it is given
/// once, the gravest thing first, and then the panel has it.
library;

import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart' show sentenceCase;
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/poi.dart' show formatDistance;
import '../weather/weather_alert.dart';

/// How grave it is, and so how it looks.
enum WarningLevel {
  /// Good to know: a weather statement, a fire that doesn't reach you.
  notice,

  /// On its way.
  soon,

  /// You are in it.
  now,
}

class Warning {
  const Warning({
    required this.subject,
    required this.level,
    required this.headline,
    required this.detail,
    required this.forgetAfter,
    this.hazard,
    this.alert,
    this.others = const [],
  }) : assert((hazard == null) != (alert == null), 'about one thing');

  /// The same for as long as it is the same hazard or alert.
  final String subject;

  /// All it may be known by: a hazard several people reported has the name of
  /// the first report, and that can be taken back.
  Set<String> get subjects => {subject, for (final id in hazard?.reportIds ?? const <String>{}) _subjectOf(id)};

  static String _subjectOf(String hazardId) => 'hazard:$hazardId';
  final WarningLevel level;
  final String headline, detail;

  /// What it is about: one of the two.
  final Hazard? hazard;
  final WeatherAlert? alert;

  /// How long to remember that it was given.
  final DateTime forgetAfter;

  /// The headlines of what else came at the same time. One is shown, not a
  /// parade.
  final List<String> others;

  /// A word about those: which one, or how many.
  String get also => switch (others) {
    [] => '',
    [final one] => 'Also: $one.',
    _ => 'And ${others.length} more.',
  };

  String get key => '$subject/${level.name}';

  Warning besides(List<String> others) => Warning(
    subject: subject,
    level: level,
    headline: headline,
    detail: detail,
    forgetAfter: forgetAfter,
    hazard: hazard,
    alert: alert,
    others: others,
  );
}

/// Everything there is to warn about where you are, gravest first.
///
/// [outlook] has to be about your own position. [isMine] leaves out what you
/// reported yourself: you were there.
List<Warning> warningsFor(
  Outlook outlook,
  Iterable<WeatherAlert> alerts, {
  required bool Function(Hazard hazard) isMine,
  required String Function(Threat threat) direction,
  required String Function(DateTime) clock,
}) {
  final now = outlook.now;
  final found = [
    for (final threat in outlook.threats)
      if (!isMine(threat.hazard)) ?_aboutHazard(threat, now, direction, clock),
    for (final alert in alerts)
      // A weak solar storm is a nice evening for the northern lights, and a
      // missing person is somebody to look out for: a line on the panel.
      if (alert.until.isAfter(now) && !((alert.solar || alert.emergency) && !alert.level.turnsPanel))
        _aboutWeather(alert, now, clock),
  ];
  // The threats came soonest first and the alerts gravest first. Keep that
  // within a level, which sort() doesn't promise to.
  return [
    for (final level in WarningLevel.values.reversed)
      for (final w in found)
        if (w.level == level) w,
  ];
}

Warning? _aboutHazard(Threat threat, DateTime now, String Function(Threat) direction, String Function(DateTime) clock) {
  final hazard = threat.hazard;
  // The panel's own words, for this one alone.
  final alone = Outlook(now: now, threats: [threat]);
  final state = alone.stateAt(now);
  if (state == OutlookState.clear && !isNearby(threat)) return null;
  final String headline, detail;
  if (state == OutlookState.clear) {
    headline = '${hazard.kindLabel} ${formatDistance(threat.metersAway)} ${direction(threat)} of you';
    detail = !travels(hazard.type)
        ? 'Keep clear of it.'
        : staysClose(hazard)
        ? '${sentenceCase(driftInSentence(hazard.type))} is staying near it for now.'
        : 'Drifting clear of you for now.';
  } else {
    final says = describe(alone, now, here: true, clock: clock);
    headline = says.headline;
    detail = firstSentences(says.detail, room: _room);
  }
  return Warning(
    subject: Warning._subjectOf(hazard.id),
    level: switch (state) {
      OutlookState.clear => WarningLevel.notice,
      OutlookState.soon => WarningLevel.soon,
      OutlookState.now => WarningLevel.now,
    },
    headline: hazard.isDemo && !headline.startsWith('Demo') ? 'Demo: $headline' : headline,
    detail: threat.confirmed || hazard.isDemo || detail.contains('not confirmed')
        ? detail
        : '$detail Not confirmed yet.'.trim(),
    forgetAfter: now.add(const Duration(days: 2)),
    hazard: hazard,
  );
}

Warning _aboutWeather(WeatherAlert alert, DateTime now, String Function(DateTime) clock) => Warning(
  subject: 'weather:${alert.key}',
  level: switch (alertState(alert, now)) {
    OutlookState.clear => WarningLevel.notice,
    OutlookState.soon => WarningLevel.soon,
    OutlookState.now => WarningLevel.now,
  },
  headline: alert.name,
  detail: [
    '${sentenceCase(alertHours(alert, now, clock))}.',
    firstSentences(alert.advice.isNotEmpty ? alert.advice : alert.text, room: _room),
  ].join(' ').trim(),
  // The same code is used again for next week's storm.
  forgetAfter: alert.until.add(const Duration(hours: 1)),
  alert: alert,
);

/// Letters of advice that can be read in the time it is up.
const _room = 110;

/// Remembers which warnings were given, so that each is given once: not
/// again when the feed is read again, nor when the app is opened again.
class WarningLog {
  WarningLog([Map<String, DateTime> given = const {}, this._save]) : _given = {...given};

  final Map<String, DateTime> _given;
  final void Function(Map<String, DateTime>)? _save;

  /// The gravest of [current] that hasn't been given, with what else
  /// hasn't either. Doesn't count as given yet: this may be no moment for it.
  Warning? next(List<Warning> current) {
    final fresh = [
      for (final w in current)
        if (!w.subjects.any((s) => _given.containsKey('$s/${w.level.name}'))) w,
    ];
    return fresh.isEmpty ? null : fresh.first.besides([for (final w in fresh.skip(1)) w.headline]);
  }

  /// All of [current] is known from now on, at this level and those below:
  /// something that eases off is no news.
  void give(List<Warning> current, DateTime now) {
    _given.removeWhere((_, until) => until.isBefore(now));
    for (final w in current) {
      for (final level in WarningLevel.values) {
        if (level.index > w.level.index) continue;
        for (final subject in w.subjects) {
          _given['$subject/${level.name}'] = w.forgetAfter;
        }
      }
    }
    _save?.call(_given);
  }

  /// Keeps what is still going on from being forgotten while it lasts, also
  /// under the names of reports that have joined it since.
  void stillOn(List<Warning> current) {
    var changed = false;
    for (final w in current) {
      for (final level in WarningLevel.values) {
        final keys = [for (final subject in w.subjects) '$subject/${level.name}'];
        if (!keys.any(_given.containsKey)) continue;
        for (final key in keys) {
          final until = _given[key];
          // By the hour, to save writing it down every few seconds.
          if (until == null || w.forgetAfter.difference(until) > const Duration(hours: 1)) {
            _given[key] = w.forgetAfter;
            changed = true;
          }
        }
      }
    }
    if (changed) _save?.call(_given);
  }
}
