import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_repository.dart';

/// A report being written: everything the form asks, in one place.
///
/// The report sheet, the placing panel, the wind ring round the pin and the
/// forecast all read and write this same draft, so what is previewed on the
/// map is what gets reported.
class ReportDraft extends ChangeNotifier {
  ReportDraft({required this.at, HazardType? type, Wind? wind, bool tsunamiAtOrigin = false})
    : tsunamiOrigin = tsunamiAtOrigin {
    if (type != null) {
      _category = type.category;
      _type = type;
    }
    if (wind != null) _setWind(wind);
  }

  /// Where it is. Moves with the map while placing.
  LatLng at;

  HazardCategory _category = HazardCategory.fire;
  HazardType? _type;
  HazardSeverity severity = HazardSeverity.moderate;
  final note = TextEditingController();

  // Nuclear detonation.
  NuclearPreset? preset = NuclearPreset.hiroshima;
  final yieldText = TextEditingController();
  bool megatons = false;
  BurstType burst = BurstType.air;

  // Radiation.
  RadiationLevel radiation = RadiationLevel.elevated;
  final reading = TextEditingController();

  // Wind, for hazards that drift. Optional: a report without it still says
  // what and where.
  bool withWind = false;
  double windFrom = 270;
  double windKmh = 15;
  WindSource windSource = WindSource.manual;

  /// The reporter has had their say about the wind. A forecast that arrives
  /// later must not turn it back.
  bool windByHand = false;

  /// When a planned release happens (a controlled detonation or burn); null
  /// for something happening now.
  DateTime? _startsAt;

  // Tsunami: reported where the wave starts (with the depth its speed
  // depends on, for arrival rings) or where waves are hitting.
  bool tsunamiOrigin;
  TsunamiDepth tsunamiDepth = TsunamiDepth.deepOcean;

  /// How high a pulse came from; null when nobody knows, as is likely.
  BurstHeight? empHeight;

  bool _sending = false;

  HazardCategory get category => _category;
  HazardType? get type => _type;
  DateTime? get startsAt => _startsAt;
  bool get sending => _sending;

  /// Changes fields and tells everyone watching.
  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  void chooseCategory(HazardCategory category) => update(() {
    _category = category;
    if (_type?.category != category) _type = null;
  });

  void chooseType(HazardType? type) => update(() {
    _type = type;
    if (type != null) _category = type.category;
  });

  void plan(DateTime? time) => update(() {
    _startsAt = time;
    // A wind fetched for another time no longer applies.
    if (windSource == WindSource.forecast) windSource = WindSource.manual;
  });

  void _setWind(Wind wind) {
    withWind = true;
    windFrom = wind.fromDegrees;
    windKmh = wind.speedKmh.clamp(0, 100).toDouble();
    windSource = wind.source;
  }

  /// The reporter turned the wind to what they can see.
  void turnWind({double? from, double? kmh}) => update(() {
    withWind = true;
    windByHand = true;
    windSource = WindSource.manual;
    if (from != null) windFrom = from % 360;
    if (kmh != null) windKmh = kmh.clamp(0, 100).toDouble();
  });

  /// The forecast, which somebody asked for: it replaces what was there.
  void useWind(Wind wind) => update(() {
    _setWind(wind);
    windByHand = false;
  });

  /// The forecast, arriving by itself: only where nobody has set the wind.
  void offerWind(Wind wind) {
    if (!windByHand) update(() => _setWind(wind));
  }

  void switchWind(bool on) => update(() {
    withWind = on;
    windByHand = true;
  });

  Wind? get wind => (_type?.spreadsWithWind ?? false) && withWind
      ? Wind(fromDegrees: windFrom, speedKmh: windKmh, source: windSource)
      : null;

  static double? _number(TextEditingController text) => double.tryParse(text.text.trim().replaceAll(',', '.'));

  /// The yield in kt from the preset or the typed number, or null if the
  /// typed number isn't valid.
  double? get yieldKt {
    if (preset case final preset?) return preset.yieldKt;
    final typed = _number(yieldText);
    if (typed == null || typed <= 0) return null;
    return megatons ? typed * 1000 : typed;
  }

  bool get ready => _type != null && (_type != HazardType.nuclearDetonation || yieldKt != null);

  /// Severity the report carries: chosen by the reporter, except where the
  /// details already say how bad it is.
  HazardSeverity get reportedSeverity => switch (_type) {
    HazardType.nuclearDetonation => HazardSeverity.extreme,
    HazardType.radiation => radiation.severity,
    _ => severity,
  };

  Map<String, Object?> get _details => hazardDetails(
    wind: wind,
    radiation: _type == HazardType.radiation ? RadiationDetails(level: radiation, reading: _number(reading)) : null,
    nuclear: switch (yieldKt) {
      final kt? when _type == HazardType.nuclearDetonation => NuclearDetails(yieldKt: kt, preset: preset, burst: burst),
      _ => null,
    },
    startsAt: (_type?.spreadsWithWind ?? false) ? _startsAt : null,
    tsunami: _type == HazardType.tsunami && tsunamiOrigin ? TsunamiDetails(depth: tsunamiDepth) : null,
    emp: switch (empHeight) {
      final height? when _type == HazardType.emp => EmpDetails(height: height),
      _ => null,
    },
  );

  /// The hazard as it would be reported, for the map and the sentence. Null
  /// until there is a type.
  Hazard? preview(DateTime now) => switch (_type) {
    null => null,
    final type => Hazard(
      id: 'placing',
      type: type,
      severity: reportedSeverity,
      latitude: at.latitude,
      longitude: at.longitude,
      reportedBy: 'placing',
      reportedAt: now,
      details: _details,
    ),
  };

  /// Files the report. [from] is where the reporter is, when the device
  /// knows; only how far away that is goes with it. [road] is what is known
  /// of the road it is on.
  Future<Hazard?> submit(HazardRepository repo, {LatLng? from, Map<String, Object?> road = const {}}) async {
    final type = _type;
    if (type == null || !ready || _sending) return null;
    update(() => _sending = true);
    try {
      return await repo.report(
        type: type,
        severity: reportedSeverity,
        latitude: at.latitude,
        longitude: at.longitude,
        description: note.text,
        details: {..._details, ...road},
        distanceMeters: from == null ? null : const Distance().as(LengthUnit.Meter, from, at),
      );
    } finally {
      _sending = false;
      if (hasListeners) notifyListeners();
    }
  }

  @override
  void dispose() {
    note.dispose();
    yieldText.dispose();
    reading.dispose();
    super.dispose();
  }
}
