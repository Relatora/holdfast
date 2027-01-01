import 'package:flutter/foundation.dart' show compute, protected;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../borders/border_watch.dart';
import '../borders/borders.dart';
import '../net/network_gate.dart';
import '../pois/poi.dart';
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
  AddressFinder({required this.regions, this.network, this.client, this.borders, this.ownCountryFirst});

  final RegionStore regions;
  final NetworkGate? network;
  
  /// Answers instead of the internet, in tests.
  final http.Client? client;

  /// Where the borders run, to tell which places are across one.
  final BorderWatch? borders;

  /// Whether places in your own country come before closer ones in another
  /// (`SearchOrder`). When null, they don't.
  final bool Function()? ownCountryFirst;

  bool get _ownFirst => ownCountryFirst?.call() ?? false;

  /// How many to look at when some may be across a border, before the list is
  /// cut to what is shown.
  static const _wide = 120;

  /// Up to here borders are read finely: along a river a few hundred metres
  /// decide. The wider the piece of map, the coarser its lines.
  static const _close = 40000.0;

  /// Tells which of [places] are in another country than [near]. None of them
  /// are while the closest come first, or when the map can't say.
  Future<bool Function(LatLng)> _acrossFrom(LatLng near, Iterable<LatLng> places) async {
    final watch = borders;
    if (watch == null || !_ownFirst) return (_) => false;
    double away(LatLng at) => distanceMeters(near.latitude, near.longitude, at.latitude, at.longitude);
    var close = 0.0, far = 0.0;
    for (final place in places) {
      final meters = away(place);
      if (meters > _close) {
        if (meters > far) far = meters;
      } else if (meters > close) {
        close = meters;
      }
    }
    // Online, a piece of map may have to come from far. Nobody waits for it.
    Future<Borders> read(double reach) async => reach == 0
        ? Borders.none
        : await watch.around(near, reach).timeout(const Duration(seconds: 2), onTimeout: () => Borders.none);
    final (around, beyond) = await (read(close), read(far)).wait;
    return (at) => (away(at) > _close ? beyond : around).between(near, at);
  }

  /// The first [limit] of [found], those in your country before the others.
  Future<List<AddressResult>> _sorted(List<AddressResult> found, LatLng near, int limit) async {
    if (found.isEmpty || !_ownFirst) return found.take(limit).toList();
    final isAcross = await _acrossFrom(near, found.map((hit) => hit.point));
    final own = <AddressResult>[], others = <AddressResult>[];
    for (final hit in found) {
      if (own.length == limit) break;
      isAcross(hit.point) ? others.add(hit.across()) : own.add(hit);
    }
    return [...own, ...others].take(limit).toList();
  }

  /// Which of [places] are across a border and go last. None when the closest
  /// come first.
  Future<Set<Poi>> placesAcross(Iterable<Poi> places, LatLng near) async {
    if (places.isEmpty || !_ownFirst) return const {};
    LatLng spot(Poi poi) => LatLng(poi.latitude, poi.longitude);
    final isAcross = await _acrossFrom(near, places.map(spot));
    return {for (final poi in places) if (isAcross(spot(poi))) poi};
  }

  StreetIndex? _streets;
  String? _streetsOf;

  /// The doors, streets and crossings of [map] called [query], the closest to
  /// [near] first. The street names of a city are read once.
  Future<List<AddressResult>> streets(String query, {required LatLng near, required Region? map}) async {
    if (map == null) return const [];
    var (doors, house) = await _doors(query, near, map);
    var streets = await _streetsCalled(query, near, map, house);
    if (house == HouseNumber.missing) {
      // House numbers are listed under the local name of their street only.
      doors = await _doorsByLocalName(query, streets, near, map);
      if (doors.isNotEmpty) streets = await _streetsCalled(query, near, map, HouseNumber.found);
    }
    if (!_ownFirst || TypedAddress(query).saysWhere) return [...doors, ...streets];
    return [
      ...doors,
      ...await _sorted([for (final hit in streets) if (!hit.isStreet) hit], near, 4),
      ...await _sorted([for (final hit in streets) if (hit.isStreet) hit], near, 6),
    ];
  }

  /// The doors only, for those who have no use for a street without one. The
  /// streets of a map take long to read, and the search keeps one map's.
  Future<List<AddressResult>> doors(String query, {required LatLng near, required Region map}) async =>
      (await _doors(query, near, map)).$1;

  /// The doors for a [query] with the other name of one of [streets], such as
  /// "12 Talaat Harb Street".
  Future<List<AddressResult>> _doorsByLocalName(String query, List<AddressResult> streets, LatLng near, Region map) async {
    final address = TypedAddress(query);
    if (address.number == null) return const [];
    final names = {
      for (final hit in streets)
        if (hit.isStreet && !address.streetNames.any((n) => wordsMatch(normalizeWords(n.words), normalizeWords(hit.title)))) hit.title,
    };
    for (final name in names.take(3)) {
      final (doors, _) = await _doors('${address.number} $name', near, map);
      if (doors.isNotEmpty) return doors;
    }
    return const [];
  }

  /// The doors of [map] that [query] can mean.
  Future<(List<AddressResult>, HouseNumber)> _doors(String query, LatLng near, Region map) async {
    final address = TypedAddress(query);
    if (address.number == null && address.blocks.isEmpty) return (const <AddressResult>[], HouseNumber.unknown);
    try {
      final files = await regions.packSources(map, SidePack.addresses);
      if (files.isEmpty) return (const <AddressResult>[], HouseNumber.unknown);
      final found = await readDoors((files: files, query: query, near: near));
      final doors = address.saysWhere ? found.take(6).toList() : await _sorted(found, near, 6);
      return (doors, doors.isEmpty ? HouseNumber.missing : HouseNumber.found);
    } on Exception {
      return (const <AddressResult>[], HouseNumber.unknown);
    }
  }

  /// A big city has a million of them: not on the thread that draws.
  @protected
  Future<List<AddressResult>> readDoors(DoorQuestion ask) => compute(doorsFor, ask);

  static List<AddressResult> doorsFor(DoorQuestion ask) =>
      doorsIn(ask.files.map(readSource), ask.query, near: ask.near, limit: _wide);

  /// The shops, restaurants, offices and the like of [map] that go by [query]
  /// or are that kind of business. None when the map came without them.
  Future<List<AddressResult>> businesses(String query, {required LatLng near, required Region? map}) async {
    if (map == null || query.trim().length < 2) return const [];
    try {
      final files = await regions.packSources(map, SidePack.businesses);
      if (files.isEmpty) return const [];
      return await _sorted(await readBusinesses((files: files, query: query, near: near)), near, 20);
    } on Exception {
      return const [];
    }
  }

  /// When the business called [name] at [at] is open, as [map] says it. Null
  /// when it doesn't, or came without businesses.
  Future<String?> hoursOf(LatLng at, String name, {required Region? map}) async {
    if (map == null) return null;
    try {
      final files = await regions.packSources(map, SidePack.businesses);
      return files.isEmpty ? null : await readHours((files: files, query: name, near: at));
    } on Exception {
      return null;
    }
  }

  @protected
  Future<String?> readHours(DoorQuestion ask) => compute(hoursFor, ask);

  static String? hoursFor(DoorQuestion ask) =>
      ask.files.map(readSource).nonNulls.map((pack) => hoursIn(pack, ask.near, ask.query)).nonNulls.firstOrNull;

  /// Whether [map] is one from before there were businesses, which an update
  /// of it would bring.
  Future<bool> lacksBusinesses(Region? map) async =>
      map != null && regions.files.storesOffline && (await regions.packSources(map, SidePack.businesses)).isEmpty;

  @protected
  Future<List<AddressResult>> readBusinesses(DoorQuestion ask) => compute(businessesFor, ask);

  static List<AddressResult> businessesFor(DoorQuestion ask) =>
      businessesIn(ask.files.map(readSource), ask.query, near: ask.near, limit: _wide);

  Future<List<AddressResult>> _streetsCalled(String query, LatLng near, Region map, HouseNumber house) async {
    try {
      final more = _ownFirst ? 16 : null;
      if (await regions.streetsOf(map) case final area?) return await area.search(query, near: near, house: house, most: more);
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
    return streets.search(query, near: near, house: house, most: _ownFirst ? 16 : null);
  }

  /// Whether house numbers can be looked up now.
  bool get online => network?.online ?? true;

  /// Full addresses, from OpenStreetMap by way of Photon. Only the words go
  /// out, with where you are (or home is) to about a kilometre, and nothing
  /// in offline mode.
  Future<List<AddressResult>> addresses(String query, {required LatLng near}) async {
    if (!online) return const [];
    if (!_ownFirst) return _photon.search(query, near: near);
    // Only the side of what is close by is asked: of all others Photon says
    // the country.
    final edge = LatLng((near.latitude + 0.3).clamp(-90, 90), near.longitude);
    return _photon.search(query, near: near, across: await _acrossFrom(near, [edge]));
  }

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
