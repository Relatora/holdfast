/// House numbers without a connection.
///
/// The map server collects them from OpenStreetMap into a small file for each
/// map (`<id>.addresses.bin`; server/osm/address.go writes it and describes
/// its format). All of Greater Toronto takes 5.5 MB. Nothing of it stays in
/// memory: a search reads the names of the streets, and then only the streets
/// it is about.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../map/distance.dart';
import 'address_search.dart';
import 'typed_address.dart';

/// The doors [query] can mean in the address files that [packs] reads one by
/// one: those in the town that was typed, or else the closest to [near] first.
/// Reads whole files while everything waits, so not for the thread that draws.
List<AddressResult> doorsIn(Iterable<Uint8List?> packs, String query, {required LatLng near, int limit = 6}) {
  final address = TypedAddress(query);
  final wanted = _Wanted(address);
  if (!wanted.any) return const [];
  final found = <AddressResult>[];
  for (final pack in packs) {
    if (pack == null) continue;
    try {
      _search(pack, wanted, found);
    } on FormatException {
      continue; // A file that can't be read costs its own houses, not the others.
    }
  }
  final ranked = wanted.blocks.isEmpty ? rankDoors(found, address, near) : _rankBlocks(found, near);
  final once = <AddressResult>[];
  // Real doors first, so that they are what stays of two that are the same.
  for (final door in [...ranked.where((d) => !d.isEstimate), ...ranked.where((d) => d.isEstimate)]) {
    if (!once.any((known) => sameDoor(known, door))) once.add(door);
  }
  final kept = [for (final door in ranked) if (once.contains(door)) door];
  return inTypedTownFirst(kept, address, only: true).take(limit).toList();
}

/// Those with the longest name: "西新宿2" also ends in "新宿2", which is
/// another part of town. Of them the closest first.
List<AddressResult> _rankBlocks(List<AddressResult> found, LatLng near) {
  int length(AddressResult r) => plainChome(r.street!).length;
  final longest = found.fold(0, (most, r) => math.max(most, length(r)));
  return found.where((r) => length(r) == longest).toList()
    ..sort((a, b) => _away(a, near).compareTo(_away(b, near)));
}

double _away(AddressResult r, LatLng near) =>
    distanceMeters(near.latitude, near.longitude, r.point.latitude, r.point.longitude);

/// What to look for, taken apart once and not again for each street.
class _Wanted {
  _Wanted(TypedAddress address)
    : number = address.number,
      blocks = address.number == null ? address.blocks : const [],
      names = [
        if (address.number != null)
          for (final name in address.streetNames)
            (words: [for (final word in normalizeWords(name.words)) plainLetters(word)], exact: name.exact),
      ];

  final String? number;
  final List<({List<String> words, bool exact})> names;

  /// As they are written where houses are counted by the block.
  final List<({String area, String number})> blocks;

  bool get any => number != null || blocks.isNotEmpty;

  /// The house numbers to look for in the street [name]; none when it isn't
  /// about that street.
  List<String> numbersIn(String name) {
    if (blocks.isNotEmpty) {
      final area = plainChome(name);
      // "東京都新宿区西新宿2" is Nishi-Shinjuku 2: what is in front is the town.
      return [for (final block in blocks) if (area.length > 1 && block.area.endsWith(area)) block.number];
    }
    final words = [for (final word in normalizeWords(name)) plainLetters(word)];
    return names.any((w) => wordsMatch(w.words, words) && (!w.exact || words.join(' ') == w.words.join(' ')))
        ? [number!]
        : const [];
  }
}

void _search(Uint8List pack, _Wanted wanted, List<AddressResult> into) {
  final r = _Reader(pack);
  r.expect('HFAD');
  if (r.byte() != 1) throw const FormatException('Addresses of a newer kind');
  final towns = [for (var i = r.uint(); i > 0; i--) r.text()];
  final streets = <({String name, String? town, List<String> numbers, int from, int bytes})>[];
  var offset = 0;
  for (var i = r.uint(); i > 0; i--) {
    final name = r.text(), town = r.uint(), bytes = r.uint();
    if (town > towns.length) throw const FormatException('No such town');
    final numbers = wanted.numbersIn(name);
    if (numbers.isNotEmpty) {
      streets.add((name: name, town: town == 0 ? null : towns[town - 1], numbers: numbers, from: offset, bytes: bytes));
    }
    offset += bytes;
  }
  final start = r.at;
  for (final street in streets) {
    r.at = start + street.from;
    _doorsOf(r, street.name, street.town, street.numbers, into, blocks: wanted.blocks.isNotEmpty);
    if (r.at != start + street.from + street.bytes) throw const FormatException('A street of the wrong length');
  }
}

void _doorsOf(
  _Reader r,
  String street,
  String? town,
  List<String> numbers,
  List<AddressResult> into, {
  required bool blocks,
}) {
  // "8-1" is house 1 of block 8, and not the door that says only 8.
  final digits = {
    for (final number in numbers)
      if (!blocks || !number.contains('-')) ?_leading(number),
  };
  bool isAsked(String door) => blocks
      ? numbers.any((asked) => door == asked || door.startsWith('$asked-'))
      : numbers.any((asked) => sameNumber(door, asked));
  var lat = 0, lon = 0;
  void move() {
    lat += r.sint();
    lon += r.sint();
  }

  AddressResult door(String number, LatLng at, {bool estimate = false}) => AddressResult(
    title: !_wide.hasMatch(street)
        ? '$number $street'
        : RegExp(r'\d$').hasMatch(street)
        ? '$street-$number'
        : '$street$number',
    subtitle: [?town, if (estimate) 'about here' else if (town == null) 'on your map'].join(' · '),
    point: at,
    source: AddressSource.door,
    houseNumber: number,
    street: street,
    town: town,
    isEstimate: estimate,
  );

  var n = 0;
  for (var i = r.uint(); i > 0; i--) {
    final coded = r.uint();
    n += _Reader.unzigzag(coded >> 1);
    final text = coded.isOdd ? r.text() : null;
    move();
    // "10-14" is also the door of number 14.
    if (text == null ? digits.contains(n) : isAsked(text)) {
      into.add(door(text ?? '$n', LatLng(lat / 1e5, lon / 1e5)));
    }
  }
  n = 0;
  for (var i = r.uint(); i > 0; i--) {
    n += r.sint();
    final first = n, last = n + r.sint(), step = r.uint(), count = r.uint();
    if (count < 1 || step < 1) throw const FormatException('A row of no houses');
    final line = <LatLng>[];
    for (var p = 0; p < count; p++) {
      move();
      line.add(LatLng(lat / 1e5, lon / 1e5));
    }
    for (final number in digits) {
      if (number < math.min(first, last) || number > math.max(first, last) || (number - first) % step != 0) continue;
      into.add(
        door('$number', _along(line, (number - first) / (last - first)), estimate: number != first && number != last),
      );
    }
  }
}

/// The place [part] of the way along [line].
LatLng _along(List<LatLng> line, double part) {
  final lengths = [
    for (var i = 1; i < line.length; i++)
      distanceMeters(line[i - 1].latitude, line[i - 1].longitude, line[i].latitude, line[i].longitude),
  ];
  var left = lengths.fold(0.0, (sum, m) => sum + m) * part;
  for (final (i, double meters) in lengths.indexed) {
    if (left <= meters && meters > 0) {
      final f = left / meters, a = line[i], b = line[i + 1];
      return LatLng(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f);
    }
    left -= meters;
  }
  return line.last;
}

int? _leading(String number) => int.tryParse(RegExp(r'^\d{1,9}').stringMatch(number) ?? '');

/// Scripts that put the number behind the name, without a space.
final _wide = RegExp(r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]', unicode: true);

class _Reader {
  _Reader(this.bytes);
  final Uint8List bytes;
  int at = 0;

  int byte() => at < bytes.length ? bytes[at++] : throw const FormatException('Ends too early');

  void expect(String mark) {
    for (final unit in mark.codeUnits) {
      if (byte() != unit) throw const FormatException('Not a file of addresses');
    }
  }

  int uint() {
    var value = 0, scale = 1;
    // Multiplied, not shifted: on the web a shift ends at 32 bits.
    for (var i = 0; i < 8; i++) {
      final b = byte();
      value += (b & 0x7f) * scale;
      if (b < 0x80) return value;
      scale *= 128;
    }
    throw const FormatException('A number too long');
  }

  static int unzigzag(int v) => v.isEven ? v ~/ 2 : -(v ~/ 2) - 1;
  int sint() => unzigzag(uint());

  String text() {
    final length = uint();
    if (at + length > bytes.length) throw const FormatException('Ends too early');
    final text = utf8.decode(Uint8List.sublistView(bytes, at, at + length));
    at += length;
    return text;
  }
}
