import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../net/network_gate.dart';
import '../regions/region.dart';
import '../regions/region_files.dart' show SidePack;
import '../regions/region_store.dart';
import '../routing/routing_graph.dart';
import 'address_search.dart';
import 'typed_address.dart';

/// Finds streets, crossings and addresses for whoever asks: the search on the
/// map, the search for a stop, and the car's.
class AddressFinder {
  AddressFinder({required this.regions, this.network, this.client});

  final RegionStore regions;
  final NetworkGate? network;
  
  /// Answers instead of the internet, in tests.
  final http.Client? client;

  StreetIndex? _streets;
  String? _streetsOf;

  /// Streets and crossings of [map] called [query], the closest to [near]
  /// first. The street names of a city are read once.
  Future<List<AddressResult>> streets(String query, {required LatLng near, required Region? map}) async {
    if (map == null) return const [];
    try {
      if (await regions.streetsOf(map) case final area?) return await area.search(query, near: near);
      final key = regions.dataKey(map);
      if (_streetsOf != key) {
        final bytes = await regions.sidePack(map, SidePack.routing);
        _streets = bytes == null ? null : StreetIndex(RoutingGraph.decode(bytes));
        _streetsOf = key;
      }
    } on Exception {
      return const []; // Unreadable streets are said where a route is asked for.
    }
    final streets = _streets;
    if (streets == null) return const [];
    return [...streets.crossings(query, near: near), ...streets.streets(query, near: near)];
  }

  /// Whether house numbers can be looked up now.
  bool get online => network?.online ?? true;

  /// Full addresses, from OpenStreetMap by way of Photon. Only the words go
  /// out, with where you are (or home is) to about a kilometre, and nothing
  /// in offline mode.
  Future<List<AddressResult>> addresses(String query, {required LatLng near}) async =>
      online ? _photon.search(query, near: near) : const [];

  late final PhotonClient _photon = PhotonClient(
    client: client ?? switch (network) { final gate? => GatedClient(gate), null => http.Client() },
  );

  /// Whether [query] looks like an address somebody has finished typing:
  /// a number and a street, not "7-Eleven".
  static bool looksLikeAddress(String query) {
    final plain = TypedAddress(query).plain;
    return RegExp(r'^\s*\d+\s*[a-z]?\s+\p{L}{3,}', caseSensitive: false, unicode: true).hasMatch(plain) ||
        RegExp(r'\p{L}{3,}.*\s\d+\s*[a-z]?\s*(,|$)', caseSensitive: false, unicode: true).hasMatch(plain);
  }
}
