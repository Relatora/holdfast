/// Downloadable map regions, from a single city up to the whole planet.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:latlong2/latlong.dart';

/// How big a region is. People pick a level first, then a region in it.
enum RegionLevel {
  city('Cities', 'City', kIsWeb ? 'A metro area.' : 'A metro area. Quick to download.'),
  province('Provinces & states', 'Province/state', 'Good for a road trip or evacuation.'),
  country('Countries', 'Country', 'Plan for several gigabytes.'),
  continent('Continents', 'Continent', 'Tens of gigabytes. Desktop or large phones.'),
  world('Whole world', 'Whole world', 'The full planet. Over 100 GB.'),

  /// Not in the catalog: a circle around any point. See `SavedArea`.
  area('Saved areas', 'Saved area', 'Any place on Earth.');

  /// Those the catalog has regions of.
  static const catalog = [city, province, country, continent, world];

  const RegionLevel(this.label, this.singular, this.hint);

  /// Tab title.
  final String label;

  /// Names one region in a mixed list: "City in Ontario".
  final String singular;
  final String hint;
}

/// One entry of `assets/regions/catalog.json`.
class Region {
  const Region({
    required this.id,
    required this.name,
    required this.level,
    required this.west,
    required this.south,
    required this.east,
    required this.north,
    required this.approxBytes,
    this.parentId,
    this.remoteUrl,
    this.sources = const [],
  });

  final String id;
  final String name;
  final RegionLevel level;

  /// Bounding box in degrees. On the date line [east] is past 180.
  final double west, south, east, north;

  /// Planning estimate shown before the server reports the real size.
  final int approxBytes;

  /// The containing region (a city's province, a province's country).
  final String? parentId;

  /// An absolute basemap URL that overrides the region server. Only the
  /// whole-world entry uses it, pointing at the daily Protomaps planet build.
  final String? remoteUrl;

  /// The country files the server takes the streets and places of a map larger
  /// than a city from. Without any it is a map alone.
  final List<String> sources;

  LatLng get center => LatLng((south + north) / 2, (west + east) / 2);

  /// Zoom level at which the box roughly fills a phone-width screen.
  ///
  /// At zoom z one 256 px tile spans 360 / 2^z degrees, and a phone screen
  /// is about 1.5 tiles wide, so z = log2(360 * 1.5 / span).
  double get fitZoom {
    final span = (east - west).abs().clamp(0.01, 360.0);
    return (math.log(360 * 1.5 / span) / math.ln2).clamp(1.0, 14.0);
  }

  /// Whether this map comes with streets to find a way on.
  bool get hasStreets => level == RegionLevel.city || sources.isNotEmpty;

  bool contains(double latitude, double longitude) =>
      latitude >= south && latitude <= north && longitude >= west && longitude <= east;

  factory Region.fromJson(Map<String, Object?> json) {
    final bbox = (json['bbox']! as List).cast<num>();
    return Region(
      id: json['id']! as String,
      name: json['name']! as String,
      level: RegionLevel.values.byName(json['level']! as String),
      west: bbox[0].toDouble(),
      south: bbox[1].toDouble(),
      east: bbox[2].toDouble(),
      north: bbox[3].toDouble(),
      approxBytes: (json['approxBytes']! as num).toInt(),
      parentId: json['parent'] as String?,
      remoteUrl: json['remoteUrl'] as String?,
      sources: [...?(json['sources'] as List?)?.cast<String>()],
    );
  }
}

/// Human-readable byte size: "21 MB", "1.8 GB", "140 GB".
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = value >= 10 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// A map build's date in the reader's local time: "20 Nov 2026". Spelled
/// out rather than numeric, since 11/12 reads as a different day in
/// different countries.
String formatDate(DateTime time) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final local = time.toLocal();
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}
