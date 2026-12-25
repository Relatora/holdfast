/// What the signs along a road say: how fast you may go, and where you stop.
library;

/// A posted speed limit, in the unit of the sign itself.
class SpeedLimit {
  const SpeedLimit(this.kmh, {this.miles = false});

  /// As the packs hold it: a limit in miles an hour is rounded to whole
  /// kilometres, which still tells every one of them apart.
  final int kmh;

  /// The sign is in miles an hour.
  final bool miles;

  /// The number on the sign.
  int get number => speedNumber(kmh.toDouble(), miles: miles);

  /// Whether [speed] (km/h) is over it by more than GPS can be off.
  bool isBrokenBy(double speed) => speed > kmh + 3;

  @override
  bool operator ==(Object other) => other is SpeedLimit && other.kmh == kmh && other.miles == miles;

  @override
  int get hashCode => Object.hash(kmh, miles);

  @override
  String toString() => '$number ${miles ? 'mph' : 'km/h'}';
}

/// [kmh] as a whole number in the unit people drive by.
int speedNumber(double kmh, {required bool miles}) => (miles ? kmh / 1.609 : kmh).round();

/// What a car comes to at a junction, or before one.
enum RoadSign {
  stop('Stop sign'),
  light('Traffic light'),
  rail('Railway crossing');

  const RoadSign(this.label);
  final String label;

  /// Drivers are warned before they come to it. Of traffic lights they get no
  /// more than a nudge: those are hard to miss, and often green.
  bool get warns => this != light;
}

/// How a speed limit is posted, so that ours looks like the one outside.
enum LimitLook {
  /// Black on a white plate, as in the United States and Canada.
  plate,

  /// In a red ring, as nearly everywhere else.
  ring;

  /// The look of [limit] at a place. Everybody in the Americas north of
  /// Mexico who drives by miles has plates; so does Canada, in kilometres,
  /// and nobody else at its latitudes.
  static LimitLook at(SpeedLimit limit, double latitude, double longitude) {
    final america = longitude > -180 && longitude < -52;
    return america && (limit.miles || latitude > 41.6) ? plate : ring;
  }
}
