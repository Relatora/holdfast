import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/placement/appointment_place.dart';
import 'package:holdfast/regions/region.dart';
import 'package:latlong2/latlong.dart';

const _here = LatLng(43, -82);
const _map = Region(id: 'r', name: 'Here', level: RegionLevel.city, west: -83, south: 42, east: -81, north: 44, approxBytes: 1);

/// Finds what it was given, like a search does: everything that resembles it.
class _Finder implements AddressFinder {
  _Finder({this.known = const [], this.shops = const [], this.net = const []});
  final List<AddressResult> known, shops, net;
  final asked = <String>[];

  @override
  Future<List<AddressResult>> doors(String query, {required LatLng near, required Region map}) async => known;
  @override
  Future<List<AddressResult>> businesses(String query, {required LatLng near, required Region? map}) async => shops;
  @override
  Future<List<AddressResult>> addresses(String query, {required LatLng near}) async {
    asked.add(query);
    return net;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

AddressResult _door(String number, String street, String? town, [double lat = 43.01]) => AddressResult(
  title: '$number $street',
  subtitle: town ?? '',
  point: LatLng(lat, -82),
  source: AddressSource.door,
  houseNumber: number,
  street: street,
  town: town,
);

AddressResult _shop(String name, String? town, [double lat = 43.01]) =>
    AddressResult(title: name, subtitle: '', point: LatLng(lat, -82), source: AddressSource.business, town: town);

void main() {
  Future<String?> find(String text, _Finder finder, {bool online = false, List<SavedPlace> saved = const []}) async =>
      (await findAppointmentPlace(text, finder: finder, maps: [_map], near: _here, saved: saved, online: online))?.label;

  final main12 = _Finder(known: [_door('12', 'Main Street', 'Sarnia')]);

  test('an address is found as calendars write it', () async {
    for (final text in [
      '12 Main St, Sarnia, ON N7T 1A1, Canada',
      'City Dental, 12 Main St, Sarnia, ON',
      'Room 4, City Dental, 12 Main Street, Sarnia',
      'City Dental\n12 Main St\nSarnia ON',
      '12 Main St',
      '12 Main St Sarnia',
      '12 Main St, 3rd floor, Sarnia',
      'Sarnia, 12 Main St',
    ]) {
      expect(await find(text, main12), '12 Main Street', reason: text);
    }
    final after = _Finder(known: [_door('5', 'Hauptstraße', 'Köln')]);
    expect(await find('Hauptstraße 5, 50667 Köln', after), '5 Hauptstraße');
  });

  test('anything less than sure is no answer', () async {
    expect(await find('14 Main St, Sarnia', main12), isNull, reason: 'another number');
    expect(await find('12 Main St, Toronto, ON', main12), isNull, reason: 'another town');
    expect(await find('12 Elm St, Sarnia', main12), isNull, reason: 'another street');
    final two = _Finder(known: [_door('12', 'Main Street', 'Sarnia'), _door('12', 'Main Street', 'Corunna', 43.2)]);
    expect(await find('12 Main St', two), isNull, reason: 'two of them around here');
    expect(await find('12 Main St, Corunna', two), '12 Main Street');
    final far = _Finder(known: [_door('12', 'Main Street', 'Ottawa', 45.4)]);
    expect(await find('12 Main St', far), isNull, reason: 'not around here, and no town');
  });

  test('what only resembles it is another place', () async {
    final toronto = _Finder(known: [_door('100', 'Toronto Street', 'Toronto')]);
    expect(await find('100 Toronto St, Toronto', toronto), '100 Toronto Street');
    expect(await find('100 Toronto St, Barrie, ON', toronto), isNull, reason: 'the street is called after the town');
    expect(await find('Toronto Dental, 100 Toronto St, Barrie', toronto), isNull);
    expect(await find('Barrie, 100 Toronto St', toronto), isNull);
    final york = _Finder(known: [_door('9', 'Elm Street', 'New York')]);
    expect(await find('9 Elm St, Buffalo, New York', york), isNull, reason: 'the state');
    expect(await find('9 Elm St, New York, NY', york), '9 Elm Street');
    final london = _Finder(known: [_door('9', 'Elm Street', 'London')]);
    expect(await find('9 Elm St, New London, CT', london), isNull);
    final drive = _Finder(known: [_door('12', 'Maple Drive', 'Sarnia')]);
    expect(await find('12 Maple Court, Sarnia', drive), isNull);
    final east = _Finder(known: [_door('12', 'Queen Street East', 'Sarnia')]);
    expect(await find('12 Queen St W, Sarnia', east), isNull);
  });

  test('a name is enough when only one place has it', () async {
    final hall = _Finder(shops: [_shop('City Hall', 'Sarnia'), _shop('City Hall Café', 'Sarnia', 43.02)]);
    expect(await find('City Hall', hall), 'City Hall');
    expect(await find('City Hall, Sarnia', hall), 'City Hall');
    expect(await find('City Hall, London', hall), isNull);
    final chain = _Finder(shops: [_shop('Tim Hortons', 'Sarnia'), _shop('Tim Hortons', 'Sarnia', 43.05)]);
    expect(await find('Tim Hortons', chain), isNull, reason: 'which one?');
    final one = _Finder(shops: [_shop('Tim Hortons', 'Sarnia')]);
    expect(await find('Tim Hortons, 1200 London Rd, Sarnia', one), isNull, reason: 'its address is another');
  });

  test('a saved place comes first', () async {
    const sam = SavedPlace(kind: PlaceKind.other, name: 'Sam’s house', at: LatLng(43.1, -82.1));
    expect(await find('Sam’s house', main12, saved: [sam]), 'Sam’s house');
  });

  test('the internet is asked only when allowed, and only for what no map has', () async {
    final net = _Finder(net: [_door('9', 'High Street', 'Leeds', 53.8)]);
    expect(await find('9 High St, Leeds', net), isNull);
    expect(net.asked, isEmpty);
    expect(await find('9 High St, Leeds', net, online: true), '9 High Street');
    expect(net.asked, isNotEmpty);
    final both = _Finder(known: main12.known);
    await find('12 Main St, Sarnia', both, online: true);
    expect(both.asked, isEmpty);
  });
}
