/// Hazard data model: what people report, and the votes that verify or clear
/// a report.
///
/// This file is deliberately free of Flutter imports. The same rules have to
/// give the same answer on a phone, on a desktop and (later) on a mesh peer
/// with no server in reach, so the model is plain Dart that the test suite
/// can exercise with a fake clock.
library;

// Each needs the other: the typed views of a report's details are next door.
import 'hazard_details.dart';

/// How hazards are grouped, so a report starts with "what kind of thing"
/// and a map can be filtered down to what matters to you.
enum HazardCategory {
  fire('Fire & explosion'),
  water('Water & weather'),
  transport('Roads & buildings'),
  utilities('Utilities'),
  chemical('Chemical & radiological'),
  geological('Volcanic & geological'),
  people('People & security'),
  other('Other');

  const HazardCategory(this.label);
  final String label;

  List<HazardType> get types => [for (final t in HazardType.values) if (t.category == this) t];
}

/// The kinds of hazard people can report, each with a default lifetime.
///
/// The lifetime is how long a report stays on the map after the last sign of
/// life (the original report or the latest "still there" confirmation). A
/// roadblock is usually gone within hours; a lava flow for weeks; fallout
/// and radiation for longer than any of them.
///
/// The names are stored in synced events, so they never change; new types
/// are only ever added.
enum HazardType {
  fire('Fire', Duration(days: 7), HazardCategory.fire),
  flood('Flood', Duration(hours: 72), HazardCategory.water),
  roadBlocked('Road blocked', Duration(hours: 12), HazardCategory.transport),
  powerLines('Downed power lines', Duration(hours: 24), HazardCategory.utilities),
  gasLeak('Gas leak', Duration(hours: 12), HazardCategory.utilities),
  chemicalSpill('Chemical spill', Duration(hours: 48), HazardCategory.chemical),
  structuralCollapse('Structural collapse', Duration(days: 7), HazardCategory.transport),
  unrest('Unrest', Duration(hours: 6), HazardCategory.people),
  contaminatedWater('Contaminated water', Duration(days: 5), HazardCategory.water),
  police('Police activity', Duration(hours: 6), HazardCategory.people),
  peopleHurt('People hurt', Duration(hours: 6), HazardCategory.people),
  volcanicAsh('Volcanic ash', Duration(days: 3), HazardCategory.geological),

  /// An eruption at a vent: a danger zone around it (falling rock,
  /// pyroclastic flows) and an ash plume downwind. Ash reported away from
  /// the volcano stays [volcanicAsh].
  volcanicEruption('Volcanic eruption', Duration(days: 7), HazardCategory.geological),

  /// An event rather than a place: it never blocks a route, and stays up
  /// while aftershocks are most likely.
  earthquake('Earthquake', Duration(days: 3), HazardCategory.geological),
  lava('Lava flow', Duration(days: 14), HazardCategory.geological),
  tsunami('Tsunami', Duration(hours: 24), HazardCategory.water),
  nuclearDetonation('Nuclear detonation', Duration(days: 30), HazardCategory.chemical),
  radiation('Radiation', Duration(days: 14), HazardCategory.chemical),

  /// Lead dust from a detonation, fire or demolition: it settles downwind
  /// and stays in soil for decades. Shown for a month; soil samples (which
  /// last far longer) carry the long tail.
  leadDust('Lead dust', Duration(days: 30), HazardCategory.chemical),

  /// An electromagnetic pulse: gone in an instant, over a whole region, and
  /// what it leaves is no power, no phones and no pumps.
  emp('Electromagnetic pulse', Duration(days: 7), HazardCategory.utilities),

  /// Nothing to keep clear of, see [isDanger].
  /// Whoever reports it often can't send it until it is over, see
  /// `Hazard.backAt`.
  noInternet('No internet', Duration(hours: 12), HazardCategory.utilities),

  // What drivers tell each other about. See [isTraffic].
  trafficJam('Traffic jam', Duration(hours: 1), HazardCategory.transport),
  crash('Crash', Duration(hours: 2), HazardCategory.transport),
  stoppedVehicle('Stopped vehicle', Duration(hours: 2), HazardCategory.transport),
  roadObject('Object on the road', Duration(hours: 4), HazardCategory.transport),
  roadworks('Roadworks', Duration(days: 3), HazardCategory.transport),
  roadWeather('Bad road weather', Duration(hours: 3), HazardCategory.transport),

  /// A type this version of the app doesn't know (sent by a newer one).
  /// Shown as a generic hazard rather than mislabelled.
  other('Other hazard', Duration(hours: 12), HazardCategory.other);

  const HazardType(this.label, this.lifetime, this.category);

  final String label;
  final Duration lifetime;
  final HazardCategory category;

  /// A matter for whoever drives there and nobody else: told of on the way
  /// up to it, and never a reason to stay in, leave or take another road.
  /// What closes a road is [roadBlocked].
  bool get isTraffic => switch (this) {
        HazardType.trafficJam ||
        HazardType.crash ||
        HazardType.stoppedVehicle ||
        HazardType.roadObject ||
        HazardType.roadworks ||
        HazardType.roadWeather =>
          true,
        _ => false,
      };

  /// Something to be told of where you are or on your way. Being offline
  /// harms nobody by itself: it is on the map and in the list, and must never
  /// be the nearest hazard that a fire further off is hidden behind.
  bool get isDanger => this != HazardType.noInternet;

  /// Hazards whose danger drifts with the wind, for which a report can
  /// include wind and the map can draw a spread pattern.
  bool get spreadsWithWind => switch (this) {
        HazardType.fire ||
        HazardType.gasLeak ||
        HazardType.chemicalSpill ||
        HazardType.volcanicAsh ||
        HazardType.volcanicEruption ||
        HazardType.nuclearDetonation ||
        HazardType.radiation ||
        HazardType.leadDust =>
          true,
        _ => false,
      };

  static HazardType parse(String name) =>
      HazardType.values.firstWhere((t) => t.name == name, orElse: () => HazardType.other);
}

/// How dangerous the reporter judged the hazard to be. Drives marker size,
/// colour and pulse speed.
enum HazardSeverity {
  low('Low'),
  moderate('Moderate'),
  high('High'),
  extreme('Extreme');

  const HazardSeverity(this.label);
  final String label;

  static HazardSeverity parse(String name) =>
      HazardSeverity.values.firstWhere((s) => s.name == name, orElse: () => HazardSeverity.moderate);
}

/// What a vote says about a hazard.
enum VoteKind {
  /// "Still there." Counts towards verification and restarts the lifetime.
  confirm,

  /// "It's gone." Enough of these clear the hazard before it expires.
  clear,
}

/// One device's opinion of a hazard at a point in time.
class HazardVote {
  const HazardVote({
    required this.deviceId,
    required this.kind,
    required this.at,
    this.distanceMeters,
  });

  /// The voting install. Only a device's latest vote counts.
  final String deviceId;
  final VoteKind kind;
  final DateTime at;

  /// How far the voter was from the hazard when voting, if known. Someone
  /// standing next to a flood is better evidence than someone 30 km away.
  final double? distanceMeters;

  Map<String, Object?> toJson() => {
        'deviceId': deviceId,
        'kind': kind.name,
        'at': at.toUtc().toIso8601String(),
        if (distanceMeters != null) 'distanceMeters': distanceMeters,
      };

  factory HazardVote.fromJson(Map<String, Object?> json) => HazardVote(
        deviceId: json['deviceId']! as String,
        kind: VoteKind.values.byName(json['kind']! as String),
        at: DateTime.parse(json['at']! as String),
        distanceMeters: (json['distanceMeters'] as num?)?.toDouble(),
      );
}

/// A reported hazard plus every vote it has received.
///
/// Instances are immutable; [withVote] returns a copy. The lifecycle status
/// is *not* stored here: it depends on the current time, so it is computed
/// on demand by `assessHazard` in `hazard_engine.dart`.
class Hazard {
  /// Who the demo hazards come from, with a number after it.
  static const demoReporter = 'demo-reporter-';

  const Hazard({
    required this.id,
    required this.type,
    required this.severity,
    required this.latitude,
    required this.longitude,
    required this.reportedBy,
    required this.reportedAt,
    this.description = '',
    this.official = false,
    this.votes = const [],
    this.details = const {},
    this.others = const [],
    this.alsoAt = const [],
  });

  final String id;
  final HazardType type;
  final HazardSeverity severity;
  final double latitude;
  final double longitude;
  final String description;

  /// The later reports of the same event, each as it was sent. They already
  /// count among the [votes]: see `joinReports`, which puts them here.
  final List<Hazard> others;

  /// Those of the [others] that are somewhere else than the mark. That is in
  /// one place; what to keep clear of is [everywhere].
  final List<Hazard> alsoAt;

  /// Every report of it, the first one first.
  List<Hazard> get reports => [this, ...others];

  /// The ids of all its reports. [id] is the first one's, and that can change
  /// while the event stays the same: somebody takes the first report back, or
  /// an earlier one arrives late. Whatever has to be remembered of a hazard,
  /// such as that it was warned of, is remembered under all of these.
  Set<String> get reportIds => {id, for (final r in others) r.id};

  /// Whether [other] is this event, perhaps with other reports by now.
  bool isSameEventAs(Hazard other) => reportIds.any(other.reportIds.contains);

  /// It, at each place it was reported: the same event, there.
  List<Hazard> get everywhere => alsoAt.isEmpty
      ? [this]
      : [
          this,
          for (final place in alsoAt)
            copyWith(
              latitude: place.latitude,
              longitude: place.longitude,
              details: place.details,
              alsoAt: const [],
            ),
        ];

  /// Device that filed the report. Its own confirmations never count.
  final String reportedBy;
  final DateTime reportedAt;

  /// True when the hazard came from an official feed (weather service,
  /// earthquake service, road authority). Official hazards are verified
  /// from the start.
  final bool official;

  final List<HazardVote> votes;

  /// Type-specific extras: a nuclear detonation's yield, a radiation
  /// level, the wind. Kept as JSON here and read through the typed views in
  /// `hazard_details.dart`, so unknown keys from newer apps survive a sync.
  final Map<String, Object?> details;

  /// One of the pretend hazards from Settings: only on this device, and
  /// never a reason to worry.
  bool get isDemo => reportedBy.startsWith(demoReporter);

  /// What it is, and always whether it is a demo.
  String get kindLabel => isDemo ? 'Demo ${type.label.toLowerCase()}' : backAt != null ? 'Internet was out' : type.label;

  /// For a report of no internet that couldn't be sent for want of it: when
  /// the device that made it had a connection again. Kept in [details].
  DateTime? get backAt => switch (details[backAtKey]) {
        final String raw when type == HazardType.noInternet => DateTime.tryParse(raw),
        _ => null,
      };
  static const backAtKey = 'backAt';

  Hazard withVote(HazardVote vote) => copyWith(votes: [...votes, vote]);

  /// It with any estimated wind taken off, at every place it was reported.
  Hazard get withoutEstimates {
    Hazard bare(Hazard h) => h.wind?.source == WindSource.estimate
        ? h.copyWith(details: {...h.details}..remove('wind'))
        : h;
    return bare(this).copyWith(alsoAt: [for (final place in alsoAt) bare(place)]);
  }

  Hazard copyWith({
    String? id,
    HazardSeverity? severity,
    double? latitude,
    double? longitude,
    String? description,
    List<HazardVote>? votes,
    Map<String, Object?>? details,
    List<Hazard>? others,
    List<Hazard>? alsoAt,
  }) => Hazard(
        id: id ?? this.id,
        type: type,
        severity: severity ?? this.severity,
        latitude: latitude ?? this.latitude,
        longitude: longitude ?? this.longitude,
        description: description ?? this.description,
        reportedBy: reportedBy,
        reportedAt: reportedAt,
        official: official,
        votes: votes ?? this.votes,
        details: details ?? this.details,
        others: others ?? this.others,
        alsoAt: alsoAt ?? this.alsoAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        'severity': severity.name,
        'lat': latitude,
        'lon': longitude,
        'description': description,
        'reportedBy': reportedBy,
        'reportedAt': reportedAt.toUtc().toIso8601String(),
        'official': official,
        if (details.isNotEmpty) 'details': details,
        'votes': [for (final v in votes) v.toJson()],
      };

  factory Hazard.fromJson(Map<String, Object?> json) => Hazard(
        id: json['id']! as String,
        type: HazardType.parse(json['type']! as String),
        severity: HazardSeverity.parse(json['severity']! as String),
        latitude: (json['lat']! as num).toDouble(),
        longitude: (json['lon']! as num).toDouble(),
        description: (json['description'] as String?) ?? '',
        reportedBy: json['reportedBy']! as String,
        reportedAt: DateTime.parse(json['reportedAt']! as String),
        official: (json['official'] as bool?) ?? false,
        details: ((json['details'] as Map?) ?? const {}).cast<String, Object?>(),
        votes: [
          for (final v in (json['votes'] as List<Object?>?) ?? const [])
            HazardVote.fromJson((v! as Map).cast<String, Object?>()),
        ],
      );
}

extension RealHazards on Iterable<Hazard> {
  /// Without the demos. Those are drawn, listed and warned of as what they
  /// are, but must not decide anything real: which hospital is still in reach,
  /// when to leave, or whether an airport is open.
  Iterable<Hazard> get real => where((h) => !h.isDemo);

  /// What may take a choice away from somebody: hiding a hospital, ruling
  /// out a way to safety or calling a trip too late.
  ///
  /// The demos are left out, and so is any cloud drawn from a wind the app
  /// only estimated: the fire itself still counts, but a forecast alone is
  /// too thin to send somebody away from help on.
  Iterable<Hazard> get firm => real.map((h) => h.withoutEstimates);
}
