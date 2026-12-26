/// What the server says about an area: `/v1/areas`, see `server/areas.go`.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config.dart';
import '../regions/region_files.dart' show SidePack;

/// How far the server is with one square.
enum SquareState { ready, waiting, preparing, failed, missing }

class SquareStatus {
  const SquareStatus({
    required this.id,
    required this.state,
    this.mapBytes = 0,
    this.placesBytes = 0,
    this.packBytes = const {},
    this.builtAt,
    this.error,
  });

  final String id;
  final SquareState state;

  final int mapBytes, placesBytes;

  /// The size of each pack that it has. An older server has fewer.
  final Map<SidePack, int> packBytes;

  /// The packs that squares come with, by what the server calls them.
  static const packs = {
    SidePack.routing: 'streets',
    SidePack.addresses: 'addresses',
    SidePack.businesses: 'businesses',
  };

  /// What of it the app downloads.
  int get bytes => packBytes.values.fold(mapBytes + placesBytes, (sum, b) => sum + b);
  final DateTime? builtAt;
  final String? error;

  factory SquareStatus.fromJson(Map<String, Object?> json) {
    final bytes = (json['bytes'] as Map?) ?? const {};
    return SquareStatus(
      id: json['id']! as String,
      state: SquareState.values.asNameMap()[json['state']] ?? SquareState.missing,
      mapBytes: (bytes['map'] as num? ?? 0).toInt(),
      placesBytes: (bytes['places'] as num? ?? 0).toInt(),
      packBytes: {
        for (final MapEntry(key: pack, value: name) in packs.entries)
          if (bytes[name] case final num size when size > 0) pack: size.toInt(),
      },
      builtAt: DateTime.tryParse(json['builtAt'] as String? ?? ''),
      error: json['error'] as String?,
    );
  }
}

class AreaStatus {
  const AreaStatus({required this.squares, this.worldBytes = 0, this.ahead = 0});

  final List<SquareStatus> squares;

  /// The world at low zoom, which every area shares; 0 when the server has
  /// none yet.
  final int worldBytes;

  /// How many squares are prepared before the last one of this area.
  final int ahead;

  int get readySquares => squares.where((s) => s.state == SquareState.ready).length;
  bool get ready => squares.isNotEmpty && readySquares == squares.length;

  /// The size of the squares that are ready.
  int get bytes => squares.fold(0, (sum, s) => sum + (s.state == SquareState.ready ? s.bytes : 0));

  factory AreaStatus.fromJson(Map<String, Object?> json) => AreaStatus(
    squares: [
      for (final item in (json['squares'] as List?) ?? const [])
        SquareStatus.fromJson((item as Map).cast<String, Object?>()),
    ],
    worldBytes: (json['world'] as num? ?? 0).toInt(),
    ahead: (json['ahead'] as num? ?? 0).toInt(),
  );
}

/// The server answered, and it is no. Asking again at once won't change it.
class AreaRefused implements Exception {
  const AreaRefused(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// Asks the server about the area [km] around [center]. With [prepare] it
/// also starts preparing what it doesn't have; without, it only looks.
///
/// Throws [AreaRefused] when the server says no, and whatever the client
/// throws when there is no answer.
Future<AreaStatus> askAboutArea(http.Client client, LatLng center, int km, {bool prepare = false}) async {
  final url = Uri.parse('${Config.serverUrl}/v1/areas').replace(
    queryParameters: {
      // Some ten metres: the same area again is then the same question.
      'lat': center.latitude.toStringAsFixed(4),
      'lon': center.longitude.toStringAsFixed(4),
      'km': '$km',
    },
  );
  final answer = await (prepare ? client.post(url) : client.get(url)).timeout(const Duration(seconds: 15));
  if (answer.statusCode == 200) {
    return AreaStatus.fromJson((jsonDecode(answer.body) as Map).cast<String, Object?>());
  }
  if (answer.statusCode >= 500) throw http.ClientException('HTTP ${answer.statusCode}', url);
  // An older server knows no areas and says so without JSON.
  if (answer.statusCode == 404) throw const AreaRefused("This map server can't prepare areas");
  String? said;
  try {
    said = (jsonDecode(answer.body) as Map)['error'] as String?;
  } on Object {
    said = null;
  }
  throw AreaRefused(said == null || said.isEmpty ? 'HTTP ${answer.statusCode}' : said[0].toUpperCase() + said.substring(1));
}
