import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:latlong2/latlong.dart';

const _here = LatLng(42.97, -82.33);
final _now = DateTime(2026, 12, 23, 15);

String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

Hazard _hazard(String id, HazardType type, {double bearing = 270, double km = 2, Wind? wind, String by = 'someone'}) {
  final at = const Distance().offset(_here, km * 1000, bearing);
  return Hazard(
    id: id,
    type: type,
    severity: HazardSeverity.high,
    latitude: at.latitude,
    longitude: at.longitude,
    reportedBy: by,
    reportedAt: _now,
    details: hazardDetails(wind: wind),
  );
}

WeatherAlert _alert(AlertLevel level, {String key = 'a', String name = 'Special weather statement', int hours = 20}) =>
    WeatherAlert(
      key: key,
      source: AlertSource.canada,
      name: name,
      level: level,
      from: _now.subtract(const Duration(hours: 1)),
      until: _now.add(Duration(hours: hours)),
      text: 'Strong winds tonight. Loose objects may be tossed about.',
    );

List<Warning> _warnings(List<Hazard> hazards, [List<WeatherAlert> alerts = const [], bool confirmed = true]) =>
    warningsFor(
      outlookFor(_here, hazards, now: _now, confirmed: (_) => confirmed),
      alerts,
      isMine: (h) => h.reportedBy == 'me',
      direction: (_) => 'W',
      clock: _clock,
    );

void main() {
  test('a missing person in Canada is a line on the panel, and a chemical cloud a warning', () {
    WeatherAlert canadian(String name, AlertLevel level) => WeatherAlert(
      key: name,
      source: AlertSource.alertReady,
      name: name,
      level: level,
      from: _now,
      until: _now.add(const Duration(hours: 5)),
    );
    final warnings = _warnings(const [], [
      canadian('Chemical hazard', AlertLevel.act),
      canadian('Silver alert', AlertLevel.note),
    ]);
    expect(warnings.single.headline, 'Chemical hazard');
    expect(warnings.single.level, WarningLevel.now);
  });

  const west = Wind(fromDegrees: 270, speedKmh: 12), east = Wind(fromDegrees: 90, speedKmh: 12);

  test('every weather alert is worth one, a mere statement too', () {
    final w = _warnings(const [], [_alert(AlertLevel.note)]).single;
    expect(w.level, WarningLevel.notice);
    expect(w.headline, 'Special weather statement');
    expect(w.detail, startsWith('Until 11:00 Thursday. Strong winds tonight.'));
    expect(_warnings(const [], [_alert(AlertLevel.serious)]).single.level, WarningLevel.soon);
    expect(_warnings(const [], [_alert(AlertLevel.act)]).single.level, WarningLevel.now);
  });

  test('a hazard that reaches you uses the words of the panel', () {
    final hazard = _hazard('dust', HazardType.leadDust, km: 6, wind: west);
    final w = _warnings([hazard]).single;
    final says = describe(outlookFor(_here, [hazard], now: _now), _now, here: true, clock: _clock);
    expect(w.headline, says.headline);
    expect(w.level, WarningLevel.soon);
    expect(_warnings([_hazard('wire', HazardType.powerLines, km: 0)]).single.level, WarningLevel.now);
  });

  test('one nearby that does not reach you is a notice, and one far off is nothing', () {
    final near = _warnings([_hazard('fire', HazardType.fire, km: 6, wind: east)]).single;
    expect(near.level, WarningLevel.notice);
    expect(near.headline, 'Fire 6.0 km W of you');
    expect(near.detail, 'Drifting clear of you for now.');
    expect(_warnings([_hazard('fire', HazardType.fire, km: 14, wind: east)]), isEmpty);
    expect(_warnings([_hazard('road', HazardType.roadBlocked, km: 2)]).single.level, WarningLevel.notice);
    expect(_warnings([_hazard('road', HazardType.roadBlocked, km: 4)]), isEmpty);
  });

  test('in still air it stays near where it is, and is not said to drift clear', () {
    const still = Wind(fromDegrees: 90, speedKmh: 2);
    String panel(Hazard hazard) =>
        describe(outlookFor(_here, [hazard], now: _now), _now, here: true, clock: _clock).detail;

    final fire = _hazard('fire', HazardType.fire, km: 6, wind: still);
    expect(_warnings([fire]).single.detail, 'The smoke is staying near it for now.');
    expect(panel(fire), 'Nearest: fire, 6.0 km away. The air there is nearly still, so the smoke stays near it.');
    expect(panel(_hazard('fire', HazardType.fire, km: 6, wind: east)), contains('drifting clear of you'));
    // What lies where it is goes nowhere in any wind.
    expect(panel(_hazard('road', HazardType.roadBlocked, km: 2, wind: still)), 'Nearest: road blocked, 2.0 km away.');
  });

  test('the panel does not call it all clear around you then', () {
    String says(double km) => describe(
      outlookFor(_here, [_hazard('road', HazardType.roadBlocked, km: km)], now: _now),
      _now,
      here: true,
      clock: _clock,
    ).headline;
    expect(says(2), 'Clear where you are');
    expect(says(4), 'All clear around you');
  });

  test('what one person says is said to be that, and your own is no news', () {
    expect(
      _warnings([_hazard('w', HazardType.powerLines, km: 1)], const [], false).single.detail,
      'Keep clear of it. Not confirmed yet.',
    );
    expect(_warnings([_hazard('w', HazardType.powerLines, km: 0, by: 'me')]), isEmpty);
  });

  group('each is given once', () {
    final storm = _alert(AlertLevel.serious, key: 'storm', name: 'Snow squall warning');
    final statement = _alert(AlertLevel.note);

    test('the gravest, saying how many came with it', () {
      final log = WarningLog();
      final current = _warnings([_hazard('wire', HazardType.powerLines, km: 0)], [storm, statement]);
      final first = log.next(current)!;
      expect((first.level, first.also), (WarningLevel.now, 'And 2 more.'));
      expect(WarningLog().next(_warnings(const [], [storm, statement]))!.also, 'Also: Special weather statement.');
      expect(log.next(current)!.subject, first.subject, reason: 'asking is not giving');
      log.give(current, _now);
      expect(log.next(current), isNull);
    });

    test('again when it gets worse, not when it eases off', () {
      final log = WarningLog();
      final coming = _warnings([_hazard('dust', HazardType.leadDust, km: 6, wind: west)]);
      final there = _warnings([_hazard('dust', HazardType.leadDust, km: 0, wind: west)]);
      log.give(coming, _now);
      expect(log.next(there)!.level, WarningLevel.now);
      final other = WarningLog()..give(there, _now);
      expect(other.next(coming), isNull);
    });

    test('and not after the app was closed, until the next storm', () {
      var saved = <String, DateTime>{};
      WarningLog({}, (g) => saved = {...g}).give(_warnings(const [], [storm]), _now);
      expect(WarningLog(saved).next(_warnings(const [], [storm])), isNull);
      // Its code is used again: long after it ended it is news.
      final later = WarningLog(saved)..give(const [], _now.add(const Duration(days: 2)));
      expect(later.next(_warnings(const [], [storm])), isNotNull);
    });

    test('one that goes on is remembered for as long as it does', () {
      var saves = 0;
      final log = WarningLog({}, (_) => saves++)..give(_warnings(const [], [_alert(AlertLevel.note, hours: 3)]), _now);
      final longer = _warnings(const [], [_alert(AlertLevel.note, hours: 30)]);
      log
        ..stillOn(longer)
        ..stillOn(longer);
      expect(saves, 2, reason: 'written down once');
      log.give(const [], _now.add(const Duration(hours: 10)));
      expect(log.next(longer), isNull);
    });
  });
}
