import 'package:flutter/foundation.dart' show compute, protected;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../net/network_gate.dart';
import '../regions/region.dart';
import '../regions/region_files.dart' show SidePack, readSource;
import '../regions/region_store.dart';
import '../routing/routing_graph.dart';
import 'address_book.dart';
import 'address_search.dart';
import 'business_book.dart';
import 'typed_address.dart';

/// Which doors or businesses are asked for, and the files they may be in.
typedef DoorQuestion = ({List<String> files, String query, LatLng near});

/// Finds streets, crossings, addresses and businesses for whoever asks: the
/// search on the map, the search for a stop, and the car's.
class AddressFinder {
  AddressFinder({required this.regions, this.network, this.client});

  final RegionStore regions;
  final NetworkGate? network;
  
  /// Answers instead of the internet, in tests.
  final http.Client? client;

  StreetIndex? _streets;
  String? _streetsOf;

  /// The doors, streets and crossings of [map] called [query], the closest to
  /// [near] first. The street names of a city are read once.
  Future<List<AddressResult>> streets(String query, {required LatLng near, required Region? map}) async {
    if (map == null) return const [];
    final (doors, house) = await _doors(query, near, map);
    return [...doors, ...await _streetsCalled(query, near, map, house)];
  }

  /// The doors only, for those who have no use for a street without one. The
  /// streets of a map take long to read, and the search keeps one map's.
  Future<List<AddressResult>> doors(String query, {required LatLng near, required Region map}) async =>
      (await _doors(query, near, map)).$1;

  /// The doors of [map] that [query] can mean.
  Future<(List<AddressResult>, HouseNumber)> _doors(String query, LatLng near, Region map) async {
    final address = TypedAddress(query);
    if (address.number == null && address.blocks.isEmpty) return (const <AddressResult>[], HouseNumber.unknown);
    try {
      final files = await regions.packSources(map, SidePack.addresses);
      if (files.isEmpty) return (const <AddressResult>[], HouseNumber.unknown);
      final doors = await readDoors((files: files, query: query, near: near));
      return (doors, doors.isEmpty ? HouseNumber.missing : HouseNumber.found);
    } on Exception {
      return (const <AddressResult>[], HouseNumber.unknown);
    }
  }

  /// A big city has a million of them: not on the thread that draws.
  @protected
  Future<List<AddressResult>> readDoors(DoorQuestion ask) => compute(doorsFor, ask);

  static List<AddressResult> doorsFor(DoorQuestion ask) =>
      doorsIn(ask.files.map(readSource), ask.query, near: ask.near);

  /// The shops, restaurants, offices and the like of [map] that go by [query]
  /// or are that kind of business. None when the map came without them.
  Future<List<AddressResult>> businesses(String query, {required LatLng near, required Region? map}) async {
    if (map == null || query.trim().length < 2) return const [];
    try {
      final files = await regions.packSources(map, SidePack.businesses);
      return files.isEmpty ? const [] : await readBusinesses((files: files, query: query, near: near));
    } on Exception {
      return const [];
    }
  }

  /// Whether [map] is one from before there were businesses, which an update
  /// of it would bring.
  Future<bool> lacksBusinesses(Region? map) async =>
      map != null && regions.files.storesOffline && (await regions.packSources(map, SidePack.businesses)).isEmpty;

  @protected
  Future<List<AddressResult>> readBusinesses(DoorQuestion ask) => compute(businessesFor, ask);

  static List<AddressResult> businessesFor(DoorQuestion ask) =>
      businessesIn(ask.files.map(readSource), ask.query, near: ask.near);

  Future<List<AddressResult>> _streetsCalled(String query, LatLng near, Region map, HouseNumber house) async {
    try {
      if (await regions.streetsOf(map) case final area?) return await area.search(query, near: near, house: house);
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
    return [...streets.crossings(query, near: near), ...streets.streets(query, near: near, house: house)];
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
