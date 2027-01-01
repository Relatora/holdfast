/// What the car can search and pick a place from.
///
/// It is the same search as the phone's (lib/places/place_finder.dart),
/// without its widgets: the car draws its own lists and may be all there is.
library;

import 'package:latlong2/latlong.dart';

import '../favorites/favorites_store.dart';
import '../placement/address_finder.dart';
import '../placement/typed_address.dart';
import '../placement/address_search.dart';
import '../placement/business_book.dart';
import '../places/recent_places.dart';
import '../places/saved_places.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../regions/region.dart';
import '../routing/trip_stops.dart';

/// A place as a car's list shows it. [icon] names the picture (CarIcons.kt).
typedef CarPlace = ({String id, String title, String detail, String icon});

class CarPlaces {
  CarPlaces({required this.pois, this.saved, this.recent, this.favorites, this.finder, this.map = _none});

  final PoiIndex Function() pois;
  final SavedPlaces? saved;
  final RecentPlaces? recent;
  final FavoritesStore? favorites;
  final AddressFinder? finder;

  /// The map to look for streets on.
  final Region? Function() map;
  static Region? _none() => null;

  /// What the car was last shown, so that a pick needs only an id.
  final _offered = <String, TripStop>{};

  /// More than a car's list has room for, whatever the car.
  static const _most = 12;

  /// Where [id], out of a list the car was given, is.
  TripStop? find(String id) => _offered[id] ?? switch (pois().byId(id)) {
    final poi? => TripStop(poi.wayIn, poi.title),
    null => null,
  };

  CarPlace offer(String id, TripStop stop, {required String detail, required String icon}) {
    if (_offered.length > 300) _offered.clear();
    _offered[id] = stop;
    return (id: id, title: stop.label, detail: detail, icon: icon);
  }

  CarPlace _saved(SavedPlace place, LatLng near) => offer(
    place.kind == PlaceKind.other ? 'saved:${place.name}' : place.kind.name,
    TripStop(place.at, place.name),
    detail: _with(place.address == place.name ? '' : place.address, place.at, near),
    icon: place.kind.name,
  );

  CarPlace _poi(Poi poi, LatLng near, {bool isAcross = false}) => offer(
    poi.id,
    TripStop(poi.wayIn, poi.title),
    detail: _with([?poi.english, poi.shortKind].join(', '), poi.wayIn, near, isAcross: isAcross),
    icon: poi.category.id,
  );

  /// "Grocery, 2.1 km"
  static String _with(String what, LatLng at, LatLng near, {bool isAcross = false}) {
    final meters = distanceMeters(near.latitude, near.longitude, at.latitude, at.longitude);
    return [if (what.isNotEmpty) what, if (isAcross) 'across the border', formatDistance(meters)].join(', ');
  }

  static const _recentId = 'recent:';

  CarPlace _lately(TripStop place, LatLng near) => offer(
    '$_recentId${place.at.latitude},${place.at.longitude}',
    place,
    detail: _with('', place.at, near),
    icon: 'recent',
  );

  /// Where you navigated to lately, newest first.
  List<CarPlace> lately(LatLng near) => [
    for (final place in recent?.besides(saved).take(_most) ?? const <TripStop>[]) _lately(place, near),
  ];

  /// So many of them start the search. A car may list no more than six, and
  /// home and work belong among those.
  static const _fewRecent = 4;

  /// Takes the place [id] of [lately] off that list, or without one all of them.
  void forget(String? id) {
    if (id == null) return recent?.clear();
    if (_offered[id] case final place? when id.startsWith(_recentId)) recent?.remove(place);
  }

  /// Home, work, the places you gave a name, then those you starred.
  List<CarPlace> shortcuts(LatLng near) => [
    for (final place in saved?.all ?? const <SavedPlace>[]) _saved(place, near),
    for (final poi in favorites?.places ?? const <Poi>[]) _poi(poi, near),
  ].take(_most).toList();

  /// What [query] could mean: your own places, places on the map, businesses,
  /// streets.
  /// Every letter typed asks again, and none of them leaves the phone.
  ///
  /// [finished] says the words are all there: then full addresses are looked
  /// up too, if there is a connection. Null when that failed and nothing else
  /// was found.
  ///
  /// It looks [near] a place, and says how far each is [from] you.
  Future<List<CarPlace>?> search(String query, {required LatLng near, LatLng? from, bool finished = false}) async {
    final you = from ?? near;
    final words = oneLine(query);
    if (words.isEmpty) return [...lately(you).take(_fewRecent), ...shortcuts(you)].take(_most).toList();
    final again = recent?.matching(words, saved: saved).take(3).toList() ?? const <TripStop>[];
    final mine = [for (final place in saved?.matching(words) ?? const <SavedPlace>[]) _saved(place, you)];
    final onList = pois().search(words, near: near, limit: _most * 4);
    final finder = this.finder, on = map();
    final across = await finder?.placesAcross(onList, near) ?? const <Poi>{};
    final (onMap, businesses) = finder == null || words.length < 2
        ? (const <AddressResult>[], const <AddressResult>[])
        : await (finder.streets(words, near: near, map: on), finder.businesses(words, near: near, map: on)).wait;
    var failed = false;
    var addresses = const <AddressResult>[];
    if (finished) {
      try {
        addresses = await finder?.addresses(words, near: near) ?? const [];
      } on Exception {
        failed = true;
      }
    }
    final streets = [for (final hit in onMap) if (hit.source != AddressSource.door) hit];
    addresses = withKnownDoors(words, addresses, onMap, near: near);
    CarPlace found(AddressResult hit) => offer(
      'at:${hit.point.latitude},${hit.point.longitude}',
      TripStop(hit.point, hit.title),
      detail: _with(hit.subtitle, hit.point, you, isAcross: hit.isAcross && hit.source != AddressSource.online),
      icon: switch (hit.source) {
        AddressSource.online || AddressSource.place || AddressSource.door => 'address',
        AddressSource.street || AddressSource.crossing => 'street',
        AddressSource.business => 'business',
      },
    );
    CarPlace shown(FoundPlace place) => switch (place) {
      (:final poi?, business: _, meters: _) => _poi(poi, you, isAcross: across.contains(poi)),
      (poi: _, :final business?, meters: _) => found(business),
      _ => throw StateError('neither'),
    };
    final matching = withBusinesses(words, onList, businesses, near: near, across: across);
    final places = [for (final place in matching) if (!isPlaceAcross(place, across)) place].take(_most).map(shown);
    // Under all that is on this side, found online too.
    final others = [for (final place in matching) if (isPlaceAcross(place, across)) place].take(_most).map(shown);
    // "12 Main Street" means that door, not a shop with "12" in its name.
    final exact = AddressFinder.looksLikeAddress(words) || addresses.any((hit) => hit.source == AddressSource.door);
    final asksStreet = soundsLikeStreet(words);
    final all = [
      for (final place in again) _lately(place, you),
      ...mine,
      if (exact) ...addresses.map(found),
      // Two or three streets of a name are enough; there is a shop to find too.
      if (exact || asksStreet) ...streets.take(3).map(found),
      ...places.take(streets.isEmpty && addresses.isEmpty ? _most : 6),
      if (!exact && !asksStreet) ...streets.take(4).map(found),
      if (!exact) ...addresses.map(found),
      ...others,
    ];
    if (all.isEmpty && failed) return null;
    // Somewhere you went lately, found a second time.
    bool isAgain(CarPlace place) => !place.id.startsWith(_recentId) && again.any((old) => switch (_offered[place.id]) {
      final stop? => stop.label == old.label &&
          distanceMeters(stop.at.latitude, stop.at.longitude, old.at.latitude, old.at.longitude) < 150,
      null => false,
    });
    final seen = <String>{};
    return [
      for (final place in all)
        if (seen.add(place.id) && !isAgain(place)) place,
    ].take(_most).toList();
  }

  /// Makes the place [id] your home or work.
  bool saveAs(PlaceKind kind, String id) {
    final stop = find(id), saved = this.saved;
    if (stop == null || saved == null) return false;
    saved.save(SavedPlace(kind: kind, name: kind.label, at: stop.at, address: stop.label));
    return true;
  }
}
