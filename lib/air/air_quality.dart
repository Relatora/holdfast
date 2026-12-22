/// How clean the air is, now and for the next day: the readings behind it,
/// what they mean, and what that makes of the panel's answer.
///
/// The figures come from Open-Meteo (air_service.dart). They are a
/// computer model's estimate for a wide area, not a sensor on your street:
/// they know about yesterday's wildfire haze, and nothing about the spill
/// around the corner. That is what reports are for.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';

/// The six bands of the US Air Quality Index, with what to do in each.
enum AirLevel {
  good(50, 'good', 'Fine for everybody.'),
  moderate(100, 'moderate', 'Fine for most people. Very sensitive people may notice it.'),
  sensitive(
    150,
    'unhealthy for some',
    'Children, older people and anyone with asthma or a heart condition should take it easy outside.',
  ),
  unhealthy(200, 'unhealthy', 'Keep time outside short, and wear a well-fitting mask if you have to work out there.'),
  veryUnhealthy(300, 'very unhealthy', 'Stay indoors with the windows shut. Wear a well-fitting mask outside.'),
  hazardous(
    1 << 30,
    'hazardous',
    'Stay indoors with the windows shut and filter the air if you can. Go out only if you must.',
  );

  const AirLevel(this.upTo, this.label, this.advice);

  /// The highest index in the band.
  final int upTo;
  final String label, advice;

  static AirLevel of(int index) => values.firstWhere((l) => index <= l.upTo);

  /// Bad enough that nobody should be told all is clear.
  bool get harmsEveryone => index >= AirLevel.unhealthy.index;
}

/// What the index is made of. [key] is Open-Meteo's name for it.
enum Pollutant {
  pm25('pm2_5', 'Fine particles (PM2.5)', 'smoke, exhaust'),
  pm10('pm10', 'Coarse particles (PM10)', 'dust, ash'),
  ozone('ozone', 'Ozone', 'sun on exhaust fumes'),
  nitrogenDioxide('nitrogen_dioxide', 'Nitrogen dioxide', 'traffic, burning'),
  sulphurDioxide('sulphur_dioxide', 'Sulphur dioxide', 'industry, volcanoes'),
  carbonMonoxide('carbon_monoxide', 'Carbon monoxide', 'fires, engines');

  const Pollutant(this.key, this.label, this.from);
  final String key, label, from;
}

/// The air in one hour.
class AirHour {
  const AirHour({required this.at, required this.index, this.amounts = const {}});

  final DateTime at;

  /// US Air Quality Index: 0 is clean, 500 is as bad as it is drawn.
  final int index;

  /// Micrograms in a cubic metre of air.
  final Map<Pollutant, double> amounts;

  AirLevel get level => AirLevel.of(index);
}

/// A day of hours for one place, as fetched. Kept on the device, so it goes
/// on answering for the rest of that day after the network is gone.
class AirForecast {
  const AirForecast({required this.place, required this.fetchedAt, required this.hours});

  final LatLng place;
  final DateTime fetchedAt;

  /// In order, an hour apart.
  final List<AirHour> hours;

  /// The hour that covers [time], or null outside the forecast.
  AirHour? at(DateTime time) {
    for (final h in hours.reversed) {
      if (!h.at.isAfter(time)) return time.difference(h.at) < const Duration(hours: 1) ? h : null;
    }
    return null;
  }

  /// Near enough to speak for [other]: the model's own squares are 11 to 45
  /// kilometres across.
  bool covers(LatLng other) => const Distance().as(LengthUnit.Kilometer, place, other) <= 30;

  Map<String, Object?> toJson() => {
    'lat': place.latitude,
    'lng': place.longitude,
    'fetched': fetchedAt.millisecondsSinceEpoch,
    'hours': [
      for (final h in hours)
        {
          'at': h.at.millisecondsSinceEpoch,
          'index': h.index,
          for (final MapEntry(:key, :value) in h.amounts.entries) key.key: value,
        },
    ],
  };

  static AirForecast? fromJson(Object? json) {
    if (json case {
      'lat': final num lat,
      'lng': final num lng,
      'fetched': final int fetched,
      'hours': final List hours,
    }) {
      return AirForecast(
        place: LatLng(lat.toDouble(), lng.toDouble()),
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(fetched),
        hours: [
          for (final h in hours)
            if (h case {'at': final int at, 'index': final num index})
              AirHour(
                at: DateTime.fromMillisecondsSinceEpoch(at),
                index: index.round(),
                amounts: {
                  for (final p in Pollutant.values)
                    if (h[p.key] case final num amount) p: amount.toDouble(),
                },
              ),
        ],
      );
    }
    return null;
  }
}

/// The panel's answer with the air taken into account. Air that harms
/// everybody is never "all clear"; a hazard on its way still comes first,
/// because it is the more urgent of the two.
Statement withAir(Statement says, AirHour? air, {required bool here}) {
  if (air == null || says.state != OutlookState.clear || !air.level.harmsEveryone) return says;
  return Statement(
    'The air is ${air.level.label} ${here ? 'around you' : 'around this spot'}',
    air.level.advice,
    air.level == AirLevel.hazardous ? OutlookState.now : OutlookState.soon,
  );
}

/// The worst the air gets between [from] and [to], or null when unknown.
AirHour? worstAir(AirForecast forecast, DateTime from, DateTime to) {
  AirHour? worst;
  for (final h in forecast.hours) {
    if (h.at.isAfter(to) || !h.at.add(const Duration(hours: 1)).isAfter(from)) continue;
    if (worst == null || h.index > worst.index) worst = h;
  }
  return worst;
}

/// How tall to draw [index] on a bar chart, 0 to 1: the scale stretches the
/// bands people live in, and squeezes the ones they rarely see.
double airBar(int index) => (math.sqrt(index.clamp(0, 400)) / 20).clamp(0.12, 1.0);
