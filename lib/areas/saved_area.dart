import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../regions/region.dart';

/// A circle somebody chose to keep on the device, anywhere on Earth.
///
/// It is a [Region] like the named ones, so everything that works with a
/// downloaded map works with it. Its files are different: those of every
/// square of the grid the circle touches, which other areas may share.
class SavedArea extends Region {
  SavedArea({
    required super.id,
    required super.name,
    required this.center,
    required this.km,
    this.squares = const [],
    this.wanted = true,
    this.upTo,
    this.hasStreets = false,
    super.approxBytes = 0,
  }) : super(
         level: RegionLevel.area,
         south: math.max(-85, center.latitude - km / _kmPerDegree),
         north: math.min(85, center.latitude + km / _kmPerDegree),
         west: _west(center, km),
         east: _west(center, km) + 2 * _aside(center, km),
       );

  static const _kmPerDegree = 111.32;

  /// The sizes there are to choose from, as the server knows them.
  static const sizes = [25, 50, 100];

  /// How many degrees of longitude the circle reaches to either side.
  static double _aside(LatLng center, int km) =>
      math.min(180, km / (_kmPerDegree * math.max(0.05, math.cos(center.latitudeInRad))));

  /// The western edge, from -180 up to 180. The eastern one is past 180 for
  /// an area on the date line.
  static double _west(LatLng center, int km) => (center.longitude - _aside(center, km) + 180) % 360 - 180;

  @override
  final LatLng center;
  final int km;

  /// The squares it is made of, as the server lists them. Empty until it has
  /// answered once.
  final List<String> squares;

  /// Whether to go on getting it, also after the app was closed. False once
  /// somebody stops it.
  final bool wanted;

  /// The most it may download without asking again; null when they said yes
  /// to whatever it is.
  final int? upTo;

  /// Whether the streets of all its squares are here. An area saved before
  /// they came with it has none, until it is updated.
  @override
  final bool hasStreets;

  @override
  bool contains(double latitude, double longitude) => _distance(center, LatLng(latitude, longitude)) <= km * 1000;

  static const _distance = Distance(roundResult: false);

  /// The circle, to draw. Longitudes go on past 180 instead of jumping to
  /// the other side of the map.
  List<LatLng> get outline => [
    for (var i = 0; i < 72; i++)
      () {
        final p = _distance.offset(center, km * 1000, i * 5);
        final turn = ((p.longitude - center.longitude) / 360).round() * 360;
        return LatLng(p.latitude, p.longitude - turn);
      }(),
  ];

  SavedArea copyWith({List<String>? squares, bool? wanted, int? Function()? upTo, int? approxBytes, bool? hasStreets}) => SavedArea(
    id: id,
    name: name,
    center: center,
    km: km,
    squares: squares ?? this.squares,
    wanted: wanted ?? this.wanted,
    upTo: upTo == null ? this.upTo : upTo(),
    approxBytes: approxBytes ?? this.approxBytes,
    hasStreets: hasStreets ?? this.hasStreets,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'lat': center.latitude,
    'lon': center.longitude,
    'km': km,
    'squares': squares,
    'wanted': wanted,
    'upTo': ?upTo,
    'bytes': approxBytes,
  };

  factory SavedArea.fromJson(Map<String, Object?> json) => SavedArea(
    id: json['id']! as String,
    name: json['name']! as String,
    center: LatLng((json['lat']! as num).toDouble(), (json['lon']! as num).toDouble()),
    km: (json['km']! as num).toInt(),
    squares: (json['squares'] as List? ?? const []).cast<String>(),
    wanted: json['wanted'] as bool? ?? false,
    upTo: (json['upTo'] as num?)?.toInt(),
    approxBytes: (json['bytes'] as num? ?? 0).toInt(),
  );
}
