import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/placement/address_book.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';
import '../areas/area_fakes.dart';

/// Made by the map server: `server/osm/address_test.go` says what is in it,
/// and fails when it would make another.
Uint8List get _elmford => File('test/placement/elmford.addresses.bin').readAsBytesSync();

const _near = LatLng(43, -82);

List<String> _found(String query, {LatLng near = _near}) => [
  for (final door in doorsIn([_elmford], query, near: near)) '${door.title}, ${door.subtitle}',
];

AddressResult _online(String number, String street, double lat, {String? town = 'Elmford'}) => AddressResult(
  title: '$number $street',
  subtitle: '$town',
  point: LatLng(lat, -82.001),
  source: AddressSource.online,
  houseNumber: number,
  street: street,
  town: town,
);

void main() {
  group('a door is found offline', () {
    test('however its street is typed', () {
      for (final typed in ['10 Oak Street', '10 oak st', 'Oak Street 10', '10 Oak', '10 Oak Street, Elmford']) {
        expect(_found(typed), ['10 Oak Street, Elmford'], reason: typed);
      }
      final door = doorsIn([_elmford], '10 Oak Street', near: _near).single;
      expect(door.point.latitude, closeTo(43.001, 1e-5));
      expect(door.point.longitude, closeTo(-82.001, 1e-5));
      expect(door.source, AddressSource.door);
      expect(door.isEstimate, isFalse);
    });

    test('with its letter, and without', () {
      expect(_found('12A Oak Street'), ['12A Oak Street, Elmford']);
      expect(_found('12 Oak Street'), ['12A Oak Street, Elmford']);
    });

    test('and is not made up', () {
      expect(_found('11 Oak Street'), isEmpty);
      expect(_found('Oak Street'), isEmpty, reason: 'no number, no door');
      expect(_found('10 Pine Street'), isEmpty);
      expect(_found(''), isEmpty);
    });

    test('between the two that are known, along the bend of the road', () {
      final door = doorsIn([_elmford], '151 Long Road', near: _near).single;
      expect(door.subtitle, 'Elmford · about here');
      expect(door.isEstimate, isTrue);
      // Halfway, which is at the corner.
      expect(door.point.latitude, closeTo(43.021, 1e-4));
      expect(door.point.longitude, closeTo(-82.021, 1e-4));
      expect(_found('101 Long Road'), ['101 Long Road, Elmford'], reason: 'that one is known');
      expect(_found('150 Long Road'), isEmpty, reason: 'the even side is not there');
      expect(_found('201 Long Road'), isEmpty);
    });

    test('by the block, in every way that is written', () {
      const wanted = ['東山一丁目7-2, 川市南区'];
      for (final typed in ['東山1-7-2', '東山一丁目7番2号', '東山１丁目７−２', '川市南区東山1-7-2', '東山一丁目 7-2']) {
        expect(_found(typed), wanted, reason: typed);
      }
      expect(_found('東山1-7'), wanted, reason: 'the block');
      expect(_found('東山1-8-2'), isEmpty);
      expect(_found('東山7-2'), isEmpty, reason: 'another part of it');
      expect(_found('東山2-9-3'), ['東山2丁目9-3, 川市']);
    });
  });

  test('the finder reads the file of the map away from the screen, and says what it lacks', () async {
    final files = FakeFiles()..addressesIn = 'test/placement/elmford.addresses.bin';
    const map = Region(
      id: 'elmford', name: 'Elmford', level: RegionLevel.city,
      west: -83, south: 42, east: -81, north: 44, approxBytes: 1000,
    );
    final client = MockClient((_) async => http.Response('', 503));
    final finder = AddressFinder(regions: RegionStore(files: files, client: client), client: client);
    Future<List<String>> titles(String query) async =>
        [for (final r in await finder.streets(query, near: _near, map: map)) r.title];
    expect(await titles('10 Oak Street'), isEmpty, reason: 'a map without house numbers');
    files.addresses.add('elmford');
    expect(await titles('10 Oak Street'), ['10 Oak Street']);
    expect(await finder.streets('10 Oak Street', near: _near, map: null), isEmpty);
    files.addressesIn = 'test/placement/gone.bin';
    expect(await titles('10 Oak Street'), isEmpty);
  });

  test('a house is found by the other name of its street', () async {
    final pack = PackBuilder();
    pack
      ..edge(pack.vertex(43, -82), pack.vertex(43.002, -82), name: 'Oak Street')
      ..english['Oak Street'] = ['Eichenallee'];
    const map = Region(
      id: 'elmford', name: 'Elmford', level: RegionLevel.city,
      west: -83, south: 42, east: -81, north: 44, approxBytes: 1000,
    );
    final files = FakeFiles()
      ..addressesIn = 'test/placement/elmford.addresses.bin'
      ..addresses.add('elmford');
    final client = MockClient((ask) async =>
        ask.url.path.endsWith('elmford.routing.bin') ? http.Response.bytes(pack.build(), 200) : http.Response('', 503));
    final finder = AddressFinder(regions: RegionStore(files: files, client: client), client: client);
    Future<List<AddressResult>> ask(String query) => finder.streets(query, near: _near, map: map);
    expect((await ask('10 Eichenallee')).first.title, '10 Oak Street');
    expect((await ask('10 Oak Street')).first.title, '10 Oak Street');
    expect((await ask('9999 Eichenallee')).single.isStreet, isTrue, reason: 'no such house');
  });

  test('a file that is broken, gone or newer costs only its own houses', () {
    final whole = _elmford;
    final newer = Uint8List.fromList(whole)..[4] = 2;
    final found = doorsIn(
      [null, Uint8List(0), newer, for (var cut = 1; cut < whole.length; cut += 7) whole.sublist(0, cut), whole],
      '10 Oak Street',
      near: _near,
    );
    expect(found.map((d) => d.title), ['10 Oak Street']);
  });

  test('a door on the edge of two squares is one door', () {
    expect(doorsIn([_elmford, _elmford], '10 Oak Street', near: _near), hasLength(1));
  });

  group('with what was found online', () {
    final known = doorsIn([_elmford], '10 Oak Street', near: _near);

    test('the same door is there once', () {
      final online = [_online('10', 'Oak Street', 43.0011)];
      expect(withKnownDoors('10 Oak Street', online, known, near: _near), online);
      // It can have the street in another language, at the same place.
      final other = [_online('10', 'Rue des Chênes', 43.0011)];
      expect(withKnownDoors('10 Oak Street', other, known, near: _near), other);
    });

    test('one in another town comes after the one here', () {
      final far = _online('10', 'Oak Street', 45, town: 'Farville');
      expect(withKnownDoors('10 Oak Street', [far], known, near: _near).map((d) => d.town), ['Elmford', 'Farville']);
      expect(
        withKnownDoors('10 Oak Street, Farville', [far], known, near: _near).map((d) => d.town),
        ['Farville', 'Elmford'],
        reason: 'unless that is what was typed',
      );
    });

    test('streets that were found stay', () {
      const street = AddressResult(title: 'Oak Street', subtitle: '', point: _near, source: AddressSource.online, isStreet: true);
      final all = withKnownDoors('10 Oak Street', [street], known, near: _near);
      expect(all.map((d) => d.title), ['10 Oak Street', 'Oak Street']);
    });

    test('nothing changes without doors on this map', () {
      final online = [_online('12', 'Main Street', 43.1)];
      expect(identical(withKnownDoors('12 Main Street', online, const [], near: _near), online), isTrue);
    });
  });
}
