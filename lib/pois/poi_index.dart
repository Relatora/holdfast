import 'dart:convert';

import 'package:latlong2/latlong.dart';
import '../placement/letters.dart';
import 'parking.dart';
import 'poi.dart';

/// A place plus how far it is from the point that was asked about.
typedef PoiHit = ({Poi poi, double meters});

/// Closest first, with clinics for animals after everything else: a vet next
/// door is not the nearest medical help.
int byUse(PoiHit a, PoiHit b) => a.poi.forAnimals != b.poi.forAnimals
    ? (a.poi.forAnimals ? 1 : -1)
    : a.meters.compareTo(b.meters);

/// In-memory search over one region's POI pack.
///
/// A city pack holds a few thousand places, so a linear scan answers
/// "nearest" in well under a millisecond and keeps this class trivially
/// correct. Province-sized packs (tens of thousands of places) are where an
/// SQLite R-tree index takes over; that swap only has to keep this API.
class PoiIndex {
  PoiIndex(List<Poi> pois, {this._parking, this.knowsHotels = true}) : pois = List.unmodifiable(pois);

  /// Parses the JSON written by `tool/import_pois.py`.
  factory PoiIndex.fromPack(Map<String, Object?> pack) {
    final raw = (pack['pois'] as List<Object?>?) ?? const [];
    return PoiIndex([
      for (final item in raw) ?Poi.fromJson((item! as Map).cast<String, Object?>()),
    ], parking: switch (pack['parking']) { final List<Object?> lots => ParkingLots.fromPack(lots), _ => null }, knowsHotels: _knowsHotels(pack));
  }

  /// In format 3, "hotel" is one of the kinds. See tool/import_pois.py.
  static bool _knowsHotels(Map<String, Object?> pack) => switch (pack['format']) { final int format => format >= 3, _ => false };

  /// Several packs, still as text, as one: the squares of a saved area.
  factory PoiIndex.fromPacks(List<String> packs) {
    final pois = <Object?>[], parking = <Object?>[];
    // What one square doesn't know, the area doesn't.
    var hotels = packs.isNotEmpty;
    for (final pack in packs) {
      final read = jsonDecode(pack) as Map<String, Object?>;
      hotels = hotels && _knowsHotels(read);
      pois.addAll(read['pois'] as List<Object?>? ?? const []);
      parking.addAll(read['parking'] as List<Object?>? ?? const []);
    }
    return PoiIndex.fromPack({'format': hotels ? 3 : 2, 'pois': pois, 'parking': parking});
  }

  static final empty = PoiIndex(const []);

  /// What there is to live on. Parking is apart, in [parking].
  final List<Poi> pois;

  final ParkingLots? _parking;
  ParkingLots get parking => _parking ?? ParkingLots.none;

  /// Whether this map says where parking is. Those made before 0.19 don't.
  bool get knowsParking => _parking != null;

  /// Whether this map says where hotels are. Those made before 0.59 don't.
  final bool knowsHotels;

  bool get isEmpty => pois.isEmpty && parking.length == 0;

  /// Built on first use: only starred-place lookups need it.
  late final Map<String, Poi> _byId = {for (final poi in pois) poi.id: poi};

  /// The live copy of a place, or null when this region doesn't have it.
  Poi? byId(String id) => _byId[id];

  /// What each of [pois] can be found by, made once: a search goes through all
  /// of them at every letter.
  late final List<String> _texts = [for (final poi in pois) '${_names(poi)}\n${searchable(poi.tags['brand'] ?? '')}'];

  /// Its name here and the English one.
  static String _names(Poi poi) => searchable('${poi.title}\n${poi.english ?? ''}');

  /// Places of the given [categories] (all when empty) whose name contains
  /// [query], in either language and however it is accented, or that are what
  /// [query] asks for.
  List<Poi> filter({Set<PoiCategory> categories = const {}, String query = ''}) {
    final needles = needlesOf(query), needle = needles.first;
    return [
      for (final (i, poi) in pois.indexed)
        if ((categories.isEmpty || categories.contains(poi.category)) &&
            (needle.isEmpty || needles.any(_texts[i].contains) || poi.isKind(needle)))
          poi,
    ];
  }

  /// Places matching [query] for the search bar, the likeliest first: what is
  /// that kind of place, whatever its name, then a name with a word that
  /// starts that way, then one that only has it somewhere inside. Of those
  /// the closest to [near]. Clinics for animals come
  /// last, unless they are what was asked for: whoever looks up "hospital"
  /// in a hurry has a person to take there.
  List<Poi> search(String query, {LatLng? near, int limit = 30}) {
    final needles = needlesOf(query), needle = needles.first;
    final word = RegExp('(^|[^\\p{L}\\p{N}])(${needles.map(RegExp.escape).join('|')})', unicode: true);
    final forAnimals = _animalQuery.hasMatch(needle);
    final park = needle.length >= 4 && 'parking'.startsWith(needle);
    final lots = [
      if (park && near != null) for (final hit in parking.near(near.latitude, near.longitude, limit: limit)) hit.poi,
      if (needle.isNotEmpty) ...parking.named(needle),
    ];
    final seen = <String>{};
    final found = [
      for (final (order, poi) in filter(query: query).followedBy(lots.where((lot) => seen.add(lot.id))).indexed)
        (
          poi: poi,
          order: order,
          rank:
              (poi.forAnimals && !forAnimals ? 3 : 0) +
              // "Hos" is a hospital before it is the hostel next door.
              (poi.isKind(needle)
                  ? (poi.category == PoiCategory.lodging ? 1 : 0)
                  : word.hasMatch(_names(poi))
                  ? 1
                  : 2),
          meters: near == null
              ? 0.0
              : distanceMeters(near.latitude, near.longitude, poi.latitude, poi.longitude),
        ),
    ]..sort((a, b) {
      if (a.rank != b.rank) return a.rank - b.rank;
      final nearer = a.meters.compareTo(b.meters);
      return nearer != 0 ? nearer : a.order - b.order;
    });
    return [for (final hit in found.take(limit)) hit.poi];
  }

  static final _animalQuery = RegExp(r'^(v[eé]t|anim|pet)');

  /// The [limit] closest places to a point, nearest first. [where] is only
  /// asked about places close enough to make the list. See [byUse].
  List<PoiHit> nearest(
    double latitude,
    double longitude, {
    int limit = 10,
    Set<PoiCategory> categories = const {},
    bool Function(Poi)? where,
  }) {
    final hits = [
      for (final poi in pois)
        if (categories.isEmpty || categories.contains(poi.category))
          (poi: poi, meters: distanceMeters(latitude, longitude, poi.latitude, poi.longitude)),
      if (categories.contains(PoiCategory.parking))
        ...parking.near(latitude, longitude, limit: limit, where: where),
    ]..sort(byUse);
    return (where == null ? hits : hits.where((hit) => where(hit.poi))).take(limit).toList();
  }

  /// The single closest place in each category: the "what's nearest of
  /// everything" summary the radar shows.
  List<PoiHit> nearestPerCategory(double latitude, double longitude, {bool Function(Poi)? where}) {
    if (where != null) {
      final found = <PoiCategory>{};
      return [
        for (final hit in nearest(latitude, longitude, limit: pois.length))
          if (!found.contains(hit.poi.category) && where(hit.poi) && found.add(hit.poi.category)) hit,
      ]..sort((a, b) => a.meters.compareTo(b.meters));
    }
    final best = <PoiCategory, PoiHit>{};
    for (final poi in pois) {
      final meters = distanceMeters(latitude, longitude, poi.latitude, poi.longitude);
      final current = best[poi.category];
      if (current == null || byUse((poi: poi, meters: meters), current) < 0) {
        best[poi.category] = (poi: poi, meters: meters);
      }
    }
    return best.values.toList()..sort((a, b) => a.meters.compareTo(b.meters));
  }
}
