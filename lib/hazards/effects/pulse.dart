/// How far an electromagnetic pulse (EMP) reaches, and for how long it is
/// worth speaking of.
///
/// Plain Dart. A nuclear weapon that goes off high above the air makes no
/// blast on the ground and drops no fallout below. Its gamma rays knock
/// electrons out of the air below, and those send a pulse of radio energy
/// down at everything in sight of the burst. In 1962 one test, Starfish
/// Prime, put out street lights in Hawaii from 1,400 km away.
///
/// Like an earthquake it is over at once and has no danger zone: nothing
/// here reaches the routes. What it leaves is a region without power.
///
/// No feed anywhere reports one. It comes from what people see, and from the
/// authorities' own emergency alerts (lib/weather/).
library;

import 'dart:math' as math;

import '../hazard.dart';
import '../hazard_details.dart';

const _earthMeters = 6371000.0;

/// How far from the point below it a burst [heightMeters] up is above the
/// horizon, along the ground. The pulse goes in straight lines, so nothing
/// beyond that is reached, and much within it may be spared.
double horizonMeters(double heightMeters) => _earthMeters * math.acos(_earthMeters / (_earthMeters + heightMeters));

/// How far around a report that doesn't say how high it was, or that nobody
/// has confirmed, it is taken to concern people. One person's word shouldn't
/// raise the alarm over half a continent.
const nearbyPulseMeters = 50000.0;

/// How long after it the panel speaks of it.
const pulseNews = Duration(hours: 24);

/// Until when the panel tells somebody [meters] from [hazard] about it, or
/// null if it isn't a pulse or didn't reach them.
DateTime? pulsedUntil(Hazard hazard, double meters, {required bool confirmed}) {
  if (hazard.type != HazardType.emp) return null;
  final reach = hazard.emp?.reachMeters;
  final concerns = reach == null || !confirmed ? nearbyPulseMeters : reach;
  return meters <= concerns ? hazard.reportedAt.add(pulseNews) : null;
}
