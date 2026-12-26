/// Where an appointment is, out of what somebody wrote in their calendar:
/// "12 Main St, Sarnia, ON", "City Dental, 12 Main St, Sarnia", "City Hall".
///
/// Nobody looks at this before they set off, unlike a list of search results.
/// So it answers only when it is sure: the right number in the right street
/// and town, or the only place of that name. Anything less is no answer.
library;

import 'package:latlong2/latlong.dart';

import '../map/distance.dart';
import '../places/saved_places.dart';
import '../regions/region.dart';
import '../routing/trip_stops.dart' show TripStop;
import 'address_finder.dart';
import 'address_search.dart';
import 'typed_address.dart';

/// Without a town, an address means one around here.
const _aroundHere = 50000.0;

/// Two finds this close are one place: its building and its door.
const _samePlace = 300.0;

double _meters(LatLng a, LatLng b) => distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude);

/// The place that [text] means, from [saved] ones, then the [maps] on this
/// device, and then, only if [online], an address search.
Future<TripStop?> findAppointmentPlace(
  String text, {
  required AddressFinder finder,
  required List<Region> maps,
  required LatLng near,
  Iterable<SavedPlace> saved = const [],
  bool online = false,
}) async {
  // Calendars put the name of a place on a line of its own.
  final whole = oneLine(text.replaceAll(RegExp(r'\s*[\r\n]+\s*'), ', '));
  if (whole.isEmpty) return null;
  for (final place in saved) {
    if (_same(place.name, whole) || (place.address.isNotEmpty && _same(place.address, whole))) {
      return TripStop(place.at, place.name);
    }
  }

  // The name of the place, and of the room in it, may come before the street.
  final parts = whole.split(',').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  final addresses = [
    for (var skip = 0; skip < parts.length && skip < 3; skip++)
      if (TypedAddress(parts.skip(skip).join(', ')) case final address when address.number != null || address.blocks.isNotEmpty)
        (address: address, before: parts.take(skip).toList()),
  ];
  Future<TripStop?> look(Future<List<AddressResult>> Function(String query) search) async {
    for (final (:address, :before) in addresses) {
      final found = await search(address.text);
      if (_sureDoor(found, address, before, near) case final door?) return TripStop(door.point, door.title);
    }
    return null;
  }

  for (final map in maps) {
    if (await look((q) => finder.doors(q, near: near, map: map)) case final found?) return found;
  }
  // With an address that isn't known, a name isn't enough: the nearest shop
  // of a chain is most likely another one.
  if (addresses.isEmpty) {
    for (final map in maps) {
      final named = await finder.businesses(parts.first, near: near, map: map);
      if (_onlyOne(named, parts, near) case final found?) return found;
    }
  }
  if (!online) return null;
  if (addresses.isNotEmpty) return look((q) => finder.addresses(q, near: near));
  return _onlyOne(await finder.addresses(whole, near: near), parts, near);
}

bool _same(String a, String b) => normalizeWords(a).join(' ') == normalizeWords(b).join(' ');

List<String> _plain(String text) => [for (final word in normalizeWords(text)) plainLetters(word)];

/// Whether [words] begin with [name].
bool _begin(List<String> words, List<String> name) =>
    name.isNotEmpty && words.length >= name.length && Iterable<int>.generate(name.length).every((i) => words[i] == name[i]);

/// Whether [words] are the town [name], with at most its province behind it:
/// "Sarnia ON". New London is not London, and Paris Hill not Paris.
bool _isTown(List<String> words, List<String> name) =>
    _begin(words, name) &&
    (words.length == name.length || words[name.length].length <= 2 || (words.length == name.length + 1 && words.last.length <= 3));

/// Whether the first of [parts] that can be a town is [town]. Those after it
/// say which province or country: "Buffalo, New York" is not in New York.
bool _inTown(Iterable<String> parts, String? town) {
  final name = _plain(town ?? '');
  for (final part in parts) {
    if (_isTown(_plain(part), name)) return true;
    // Not a floor or a postcode, so it is another town.
    if (!part.contains(RegExp(r'\d'))) return false;
  }
  return false;
}

/// Whether [door] is in the street and town that are written, and not merely
/// in some that resemble them: 12 Maple Court is no 12 Maple Drive. [before]
/// is what stood in front of the street.
bool _isWritten(AddressResult door, TypedAddress address, List<String> before, LatLng near) {
  final [street, ...after] = address.street.split(',').map((p) => p.trim()).toList();
  final words = _plain(street), own = _plain(door.street ?? '');
  if (!_begin(words, own)) return false;
  // "12 Main Street Sarnia", without a comma.
  final rest = words.sublist(own.length), town = _plain(door.town ?? '');
  if (rest.isNotEmpty) return _isTown(rest, town);
  if (after.any((part) => part.isNotEmpty)) return _inTown(after.where((part) => part.isNotEmpty), door.town);
  // "Sarnia, 12 Main Street". What else stands there may be a town as well.
  if (before.isNotEmpty) return before.any((part) => _isTown(_plain(part), town));
  return _meters(near, door.point) <= _aroundHere;
}

/// The door among [found] that [address] can only mean.
AddressResult? _sureDoor(List<AddressResult> found, TypedAddress address, List<String> before, LatLng near) {
  final possible = [
    for (final door in found)
      if (door.houseNumber != null && !door.isStreet && door.fits(address) > 0)
        // A block's number, as in Japan, is found by its whole name already.
        if (address.blocks.isNotEmpty ? _meters(near, door.point) <= _aroundHere : _isWritten(door, address, before, near)) door,
  ];
  if (possible.isEmpty) return null;
  final best = possible.map((door) => door.fits(address)).reduce((a, b) => a > b ? a : b);
  final equal = [for (final door in possible) if (door.fits(address) == best) door];
  // "12 Main St" in two towns around here, and nobody says which.
  return equal.every((door) => _meters(door.point, equal.first.point) <= _samePlace) ? equal.first : null;
}

/// The one place called what is written first in [parts].
TripStop? _onlyOne(List<AddressResult> found, List<String> parts, LatLng near) {
  final there = [
    for (final place in found)
      if (!place.isStreet && _same(place.title, parts.first))
        if (parts.length == 1 ? _meters(near, place.point) <= _aroundHere : _inTown(parts.skip(1), place.town)) place,
  ];
  if (there.isEmpty || there.any((place) => _meters(place.point, there.first.point) > _samePlace)) return null;
  return TripStop(there.first.point, there.first.title);
}
