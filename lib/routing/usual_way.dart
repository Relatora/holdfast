import 'router.dart' show TravelMode;

/// How trips start, from the settings: directions can be switched to another
/// way of travelling at any time, and the next trip starts with this one again.
///
/// It is never taken from the trip before. The walk from a car park to the
/// door used to turn the drive home into a walk, without limits or lights.
enum UsualWay {
  automatic('Automatic', 'By car. On foot when there is no internet, or offline mode is on.', null),
  car('Always by car', 'With speed limits, traffic lights and parking.', TravelMode.car),
  walk('Always on foot', 'Also along paths that cars can\'t take.', TravelMode.walk),
  bike('Always by bike', 'Along roads and cycle paths.', TravelMode.bike),
  train('Always by train', 'On foot to the station and from it. Only where the map has trains.', TravelMode.train);

  const UsualWay(this.label, this.description, this.mode);
  final String label, description;

  /// Null when it depends on the internet.
  final TravelMode? mode;

  /// The way to start with, [online] or not.
  TravelMode when({required bool online}) => mode ?? (online ? TravelMode.car : TravelMode.walk);

  static UsualWay parse(String? name) => values.asNameMap()[name] ?? automatic;
}
