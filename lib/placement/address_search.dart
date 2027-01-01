/// Finding a place by what people type: a street, a crossing ("Main St &
/// 2nd Ave"), a named place, or, with a connection, a full address.
///
/// Offline first. The downloaded map already holds every street name (the
/// routing pack) and every named place (the POI pack), so streets,
/// crossings and places are found with no network at all. So are house
/// numbers, as far as the map has them (address_book.dart). With a
/// connection, and only when online mode allows, the query also goes to
/// Photon (photon.komoot.io), a free geocoder built on OpenStreetMap.
///
/// Plain Dart apart from the HTTP client, so the matching is tested
/// directly.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../pois/poi.dart';
import '../routing/routing_graph.dart';
import 'letters.dart';
import 'typed_address.dart';

/// Where a result came from, which the list shows.
enum AddressSource { street, crossing, place, online, door, business }

class AddressResult {
  const AddressResult({
    required this.title,
    required this.subtitle,
    required this.point,
    required this.source,
    this.houseNumber,
    this.street,
    this.town,
    this.isStreet = false,
    this.isEstimate = false,
    this.kind,
    this.hours,
    this.country,
    this.areas = const [],
    this.isAcross = false,
  });

  final String title;
  final String subtitle;
  final LatLng point;
  final AddressSource source;

  /// The number on the door, when this is a door.
  final String? houseNumber;

  /// The street and the town that door is in.
  final String? street, town;

  /// A whole street, whichever house was asked for.
  final bool isStreet;

  /// Worked out from the houses at both ends of its row: near this place, not
  /// at it.
  final bool isEstimate;

  /// What sort of business this is, as the map calls it (`business_book.dart`).
  final String? kind;

  /// When that business is open, as the map says it (`opening_hours.dart`).
  final String? hours;

  /// The country it is in, as two letters, and the names of that country and
  /// of the state or province. Only what is found online says so.
  final String? country;
  final List<String> areas;

  /// In another country than the one to look in first. Never set while the
  /// closest come first wherever they are.
  final bool isAcross;

  AddressResult across() => AddressResult(
    title: title,
    subtitle: subtitle,
    point: point,
    source: source,
    houseNumber: houseNumber,
    street: street,
    town: town,
    isStreet: isStreet,
    isEstimate: isEstimate,
    kind: kind,
    hours: hours,
    country: country,
    areas: areas,
    isAcross: true,
  );

  /// Whether this is house [number], or its half of a pair: 12A for 12, or
  /// 10-14 for 14. A place can have it in its name ("100 Mile House").
  bool hasNumber(String number) =>
      (houseNumber != null && sameNumber(houseNumber!, number)) || normalizeWords(title).contains(number);

  bool _isNumber(String number) => houseNumber?.toLowerCase().replaceAll(' ', '') == number.replaceAll(' ', '');

  /// How well this door fits [address]: the more of its street's words were
  /// typed the better, "North" too. Zero is another street altogether: a
  /// search that can't find "12 Elm Road" may offer number 12 of some road
  /// far away.
  int fits(TypedAddress address) {
    final number = address.number;
    if (number != null && !hasNumber(number)) return 0;
    if (number == null || street == null || houseNumber == null) return 1;
    final asked = [for (final word in normalizeWords('${address.text} ${address.apart?.text ?? ''}')) plainLetters(word)];
    final own = normalizeWords(street!);
    bool typed(String word) {
      final plain = plainLetters(word);
      return asked.any((a) => a == plain || (a.length > 2 && plain.length > 2 && (plain.startsWith(a) || a.startsWith(plain))));
    }

    final names = own.where((w) => !_abbreviations.containsValue(w));
    // "Tverskaya" and "Тверская" share no letter to compare: Photon knew it by
    // the one and writes the other.
    if (_latin.hasMatch(names.join()) != asked.any(_latin.hasMatch)) return 1;
    if (names.isNotEmpty && !names.any(typed)) return 0;
    return 1 + 2 * own.where(typed).length + (_isNumber(number) ? 1 : 0);
  }
}

/// What a map says of the house number that was typed: here it is, not among
/// those it knows, or it came without any.
enum HouseNumber { found, missing, unknown }

/// Whether the door [own] is number [asked], or its half of a pair.
bool sameNumber(String own, String asked) {
  String digits(String number) => number.replaceFirst(RegExp(r'\s*[a-z]$'), '');
  final mine = own.toLowerCase();
  return mine.replaceAll(' ', '') == asked.replaceAll(' ', '') ||
      mine.split(RegExp(r'\s*[-–/;,]\s*')).any((part) => digits(part) == digits(asked));
}

double _between(AddressResult a, AddressResult b) =>
    distanceMeters(a.point.latitude, a.point.longitude, b.point.latitude, b.point.longitude);

/// Whether two results are one door, found twice: as a building and as an
/// address, or on this device and online. Its street can be written in two
/// ways, but then the door is in the same place.
bool sameDoor(AddressResult a, AddressResult b) {
  final one = a.houseNumber, other = b.houseNumber;
  if (one == null || other == null) return false;
  if (!sameNumber(one, other.toLowerCase()) && !sameNumber(other, one.toLowerCase())) return false;
  final apart = _between(a, b);
  final street = a.street != null && b.street != null && normalizeWords(a.street!).join() == normalizeWords(b.street!).join();
  return apart < (street ? (a.isEstimate || b.isEstimate ? 1000 : 200) : 40);
}

/// Around your town. A house further off is mentioned after those here.
const _nearby = 30000.0;

/// The doors among [found] that [address] can mean: those in your country
/// first, then those around here, of them the one that fits the words best,
/// then the closest.
List<AddressResult> rankDoors(Iterable<AddressResult> found, TypedAddress address, LatLng near) {
  final fitting = [
    for (final door in found)
      if (door.fits(address) case final fit when fit > 0)
        (
          door: door,
          fit: fit,
          meters: distanceMeters(near.latitude, near.longitude, door.point.latitude, door.point.longitude),
        ),
  ];
  fitting.sort((a, b) {
    if (a.door.isAcross != b.door.isAcross) return a.door.isAcross ? 1 : -1;
    final far = (a.meters > _nearby ? 1 : 0) - (b.meters > _nearby ? 1 : 0);
    if (far != 0) return far;
    return a.fit != b.fit ? b.fit - a.fit : a.meters.compareTo(b.meters);
  });
  return [for (final hit in fitting) hit.door];
}

/// [found] with those in the town that was typed first, or with [only] nothing
/// but those, if there are any.
List<AddressResult> inTypedTownFirst(List<AddressResult> found, TypedAddress address, {bool only = false}) {
  final typed = ' ${normalizeWords(address.apart?.text ?? address.text).join(' ')} ';
  bool there(AddressResult r) => r.town != null && typed.contains(' ${normalizeWords(r.town!).join(' ')} ');
  final first = [for (final r in found) if (there(r)) r];
  return first.isEmpty ? found : [...first, if (!only) for (final r in found) if (!there(r)) r];
}

/// What was found [online] for [query], with the doors among [known] that it
/// doesn't have.
List<AddressResult> withKnownDoors(
  String query,
  List<AddressResult> online,
  Iterable<AddressResult> known, {
  required LatLng near,
}) {
  final missing = [
    for (final door in known)
      if (door.source == AddressSource.door && !online.any((o) => sameDoor(o, door))) door,
  ];
  if (missing.isEmpty) return online;
  final address = TypedAddress(query);
  final doors = rankDoors([...online.where((r) => r.houseNumber != null), ...missing], address, near);
  return [
    ...inTypedTownFirst(doors.isEmpty ? missing : doors, address),
    for (final other in online)
      if (!doors.contains(other)) other,
  ];
}

final _latin = RegExp(r'\p{Script=Latin}', unicode: true);

/// [word] as somebody without the accents on their keyboard types it.
String plainLetters(String word) => withoutAccents(word)
    .replaceAll('ß', 'ss')
    .replaceAll('ae', 'a')
    .replaceAll('oe', 'o')
    .replaceAll('ue', 'u');

/// Street-name words people abbreviate, both ways round: "st" and
/// "street" match each other.
const _abbreviations = {
  'st': 'street',
  'ave': 'avenue',
  'av': 'avenue',
  'rd': 'road',
  'dr': 'drive',
  'blvd': 'boulevard',
  'ln': 'lane',
  'ct': 'court',
  'cres': 'crescent',
  'cr': 'crescent',
  'hwy': 'highway',
  'pkwy': 'parkway',
  'pl': 'place',
  'sq': 'square',
  'ter': 'terrace',
  'cir': 'circle',
  'n': 'north',
  's': 'south',
  'e': 'east',
  'w': 'west',
  'mt': 'mount',
  'ste': 'sainte',
};

/// "street" for "st", and any other word as it is.
String spelledOut(String word) => _abbreviations[word] ?? word;

/// Whether [word] only says what sort of street it is, or which end of it.
bool isStreetWord(String word) => _abbreviations.containsKey(word) || _abbreviations.containsValue(word);

/// Lower case, no punctuation, abbreviations spelled out, so "Main St."
/// and "main street" are the same words.
List<String> normalizeWords(String text) {
  final words = [for (final word in wordsOf(plainArabic(text.toLowerCase()))) _abbreviations[word] ?? word];
  // "El Haram" and "Al Haram" are one street. As the last word it may be the
  // start of "Elm": see [wordsMatch].
  for (var i = 0; i < words.length - 1; i++) {
    if (words[i] == 'el') words[i] = 'al';
  }
  return words;
}

/// True when every query word starts a word of [name], in any order:
/// "main" finds "Main Street", "2nd ave" finds "2nd Avenue".
bool wordsMatch(List<String> query, List<String> name) =>
    query.isNotEmpty && query.every((q) => name.any((w) => w.startsWith(q) || q == 'el' && w == 'al'));

/// The street names of one region's routing pack, with where each street
/// runs, for street and crossing lookups.
class StreetIndex {
  StreetIndex(this.graph) {
    for (var e = 0; e < graph.edgeCount; e++) {
      final id = graph.edgeName[e];
      if (id == 0) continue;
      (_edgesByName[id - 1] ??= []).add(e);
    }
    _words = [
      for (final (n, name) in graph.names.indexed)
        [normalizeWords(name), for (final other in graph.otherNames[n] ?? const <String>[]) normalizeWords(other)],
    ];
  }

  final RoutingGraph graph;

  /// Which street names [query] could be about, for reading only those from
  /// streets that are too many to have in memory.
  static bool Function(String name) asksFor(String query) {
    final wanted = [
      ..._names(query),
      for (final part in _crossed(query)) (words: normalizeWords(part), exact: false),
    ];
    return (name) {
      final words = normalizeWords(name);
      return wanted.any((w) => _isCalled(words, w));
    };
  }

  static List<String> _crossed(String query) =>
      query.split(RegExp(r'\s*(?:&|\+|/|\band\b|\bat\b)\s*', caseSensitive: false));

  static List<({List<String> words, bool exact})> _names(String query) => [
        for (final name in TypedAddress(query).streetNames) (words: normalizeWords(name.words), exact: name.exact),
      ];

  static bool _isCalled(List<String> name, ({List<String> words, bool exact}) wanted) =>
      wordsMatch(wanted.words, name) && (!wanted.exact || name.join(' ') == wanted.words.join(' '));

  /// Crossings, then streets. [most] of each instead of the usual few.
  List<AddressResult> search(String query, {required LatLng near, HouseNumber house = HouseNumber.unknown, int? most}) => [
    ...crossings(query, near: near, limit: most ?? 4),
    ...streets(query, near: near, house: house, limit: most ?? 6),
  ];

  final _edgesByName = <int, List<int>>{};

  /// The words of every name, and after them those of its names in English.
  late final List<List<List<String>>> _words;

  /// Streets whose name matches [query], each placed at its point nearest
  /// [near] (a long road is found where you're looking, not at one end). Two
  /// towns can both have a Main Street: those are two.
  /// A town or postcode after the street doesn't get in the way.
  ///
  /// [house] says what became of the number that was typed.
  List<AddressResult> streets(String query, {required LatLng near, int limit = 6, HouseNumber house = HouseNumber.unknown}) {
    for (final name in _names(query)) {
      final found = _called(name, query, near, limit, house);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  List<AddressResult> _called(({List<String> words, bool exact}) wanted, String query, LatLng near, int limit, HouseNumber house) {
    final words = wanted.words;
    final hits = <({int name, double meters, LatLng point})>[];
    for (var n = 0; n < graph.names.length; n++) {
      final edges = _edgesByName[n];
      if (edges == null || !_words[n].any((name) => _isCalled(name, wanted))) continue;
      for (final (point, meters) in _eachStreet(edges, near, limit)) {
        hits.add((name: n, meters: meters, point: point));
      }
    }
    bool isExact(int n) => _words[n].any((name) => name.join(' ') == words.join(' '));
    // Exact names first, then the nearest.
    hits.sort((a, b) {
      final exact = (isExact(b.name) ? 1 : 0) - (isExact(a.name) ? 1 : 0);
      return exact != 0 ? exact : a.meters.compareTo(b.meters);
    });
    final subtitle = switch (TypedAddress(query).number) {
      final number? when house == HouseNumber.missing => 'Street (number $number isn’t on your map)',
      _? when house == HouseNumber.unknown => 'Street (house numbers need a connection)',
      _ => 'Street on your map',
    };
    return [
      for (final h in hits.take(limit))
        AddressResult(
          title: graph.names[h.name],
          subtitle: [?_english(h.name), subtitle].join(' · '),
          point: h.point,
          source: AddressSource.street,
          isStreet: true,
        ),
    ];
  }

  /// Where two streets meet: "Main St & 2nd Ave", "Main and 2nd",
  /// "Main at 2nd". The crossing nearest [near] for each pair of matches.
  List<AddressResult> crossings(String query, {required LatLng near, int limit = 4}) {
    final parts = _crossed(query);
    if (parts.length != 2 || parts.any((p) => p.trim().isEmpty)) return const [];
    final a = normalizeWords(parts[0]), b = normalizeWords(parts[1]);
    final namesA = [for (var n = 0; n < graph.names.length; n++) if (_words[n].any((name) => wordsMatch(a, name))) n];
    final namesB = [for (var n = 0; n < graph.names.length; n++) if (_words[n].any((name) => wordsMatch(b, name))) n];
    final results = <({String title, String? english, LatLng point, double meters})>[];
    for (final na in namesA) {
      final vertices = <int>{
        for (final e in _edgesByName[na] ?? const <int>[]) ...[graph.edgeFrom[e], graph.edgeTo[e]],
      };
      for (final nb in namesB) {
        if (nb == na) continue;
        int? best;
        var bestMeters = double.infinity;
        for (final e in _edgesByName[nb] ?? const <int>[]) {
          for (final v in [graph.edgeFrom[e], graph.edgeTo[e]]) {
            if (!vertices.contains(v)) continue;
            final p = graph.vertex(v);
            final m = distanceMeters(near.latitude, near.longitude, p.latitude, p.longitude);
            if (m < bestMeters) {
              best = v;
              bestMeters = m;
            }
          }
        }
        if (best != null) {
          results.add((
            title: '${graph.names[na]} & ${graph.names[nb]}',
            english: _english(na) == null && _english(nb) == null
                ? null
                : '${_english(na) ?? graph.names[na]} & ${_english(nb) ?? graph.names[nb]}',
            point: graph.vertex(best), meters: bestMeters,
          ));
        }
      }
    }
    results.sort((x, y) => x.meters.compareTo(y.meters));
    return [
      for (final r in results.take(limit))
        AddressResult(title: r.title, subtitle: [?r.english, 'Crossing on your map'].join(' · '), point: r.point, source: AddressSource.crossing),
    ];
  }

  /// What the street name [n] is in English, when the map has that too.
  String? _english(int n) => graph.otherNames[n]?.first;

  /// How far apart two pieces of road of one name are two streets.
  static const _apart = 3000.0;

  /// The streets that [edges], all of one name, belong to: where each comes
  /// closest to [near], the closest first.
  List<(LatLng, double)> _eachStreet(List<int> edges, LatLng near, int most) {
    // Pieces that touch are one street, however long it is.
    final partOf = <int, int>{};
    int part(int v) {
      var root = v;
      while (partOf[root] != null && partOf[root] != root) {
        root = partOf[root]!;
      }
      partOf[v] = root;
      return root;
    }

    for (final e in edges) {
      partOf[part(graph.edgeFrom[e])] = part(graph.edgeTo[e]);
    }
    final parts = <int, List<LatLng>>{};
    for (final v in [...partOf.keys]) {
      (parts[part(v)] ??= []).add(graph.vertex(v));
    }
    double between(LatLng a, LatLng b) => distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude);
    final streets = [
      for (final points in parts.values)
        (points: points, at: points.reduce((a, b) => between(near, b) < between(near, a) ? b : a)),
    ]..sort((a, b) => between(near, a.at).compareTo(between(near, b.at)));

    // A gap where the road changes its name or its lanes part isn't an end.
    final kept = <({List<LatLng> points, LatLng at})>[];
    for (final street in streets) {
      if (kept.length == most) break;
      if (!kept.any((k) => k.points.any((p) => between(p, street.at) < _apart))) {
        kept.add(street);
      } else {
        kept.firstWhere((k) => k.points.any((p) => between(p, street.at) < _apart)).points.addAll(street.points);
      }
    }
    return [for (final street in kept) (street.at, between(near, street.at))];
  }
}

/// Named places and their addresses from the POI pack.
List<AddressResult> placeResults(Iterable<Poi> pois, String query, {required LatLng near, int limit = 5}) {
  final words = normalizeWords(query);
  if (words.isEmpty) return const [];
  final hits = <({Poi poi, double meters})>[
    for (final poi in pois)
      if (wordsMatch(words, normalizeWords('${poi.title} ${poi.english ?? ''} ${poi.address ?? ''}')))
        (poi: poi, meters: distanceMeters(near.latitude, near.longitude, poi.latitude, poi.longitude)),
  ]..sort((a, b) => a.meters.compareTo(b.meters));
  return [
    for (final h in hits.take(limit))
      AddressResult(
        title: h.poi.title,
        subtitle: [?h.poi.english, h.poi.address ?? h.poi.kind].join(' · '),
        point: LatLng(h.poi.latitude, h.poi.longitude),
        source: AddressSource.place,
      ),
  ];
}

/// Photon (https://photon.komoot.io), OpenStreetMap's open geocoder: full
/// addresses with house numbers, anywhere. Only reached through the
/// app's network gate, so offline mode sends nothing.
class PhotonClient {
  PhotonClient({required this.client, this.baseUrl = 'https://photon.komoot.io'});

  final http.Client client;
  final String baseUrl;

  /// After this long no more is asked: what is known by then is shown.
  static const patience = Duration(seconds: 6);

  /// Up to [limit] results for [query]: those in the town that was typed, or
  /// else the closest to [near] first, at least [enough] if there are any.
  ///
  /// One word it can't place, a postcode often, and Photon finds nothing or
  /// only the street; without a town it may know the house only elsewhere. So
  /// a house that isn't found is asked for with less, then in the town around
  /// you, and then its street. Throws when nobody answers, which is not the
  /// same as an address that doesn't exist.
  ///
  /// With [across], which says whether a place is over a border from [near],
  /// those in the country around [near] come first, unless the words say where
  /// to look.
  Future<List<AddressResult>> search(
    String query, {
    required LatLng near,
    int limit = 6,
    bool Function(LatLng)? across,
  }) async {
    final address = TypedAddress(query);
    final number = address.number;
    final spent = Stopwatch()..start();
    final all = <AddressResult>[];

    // Once something is known, a question that fails or takes long only means
    // that no more is known. With nothing known it is why there is nothing.
    Exception? unanswered;
    Future<T?> more<T>(Future<T> Function() ask) async {
      if (spent.elapsed > patience) {
        unanswered ??= TimeoutException('Photon is slow', patience);
        return null;
      }
      try {
        return await ask();
      } on Exception catch (e) {
        unanswered ??= e;
        return null;
      }
    }

    List<AddressResult> say(Iterable<AddressResult> known) {
      if (unanswered case final why? when known.isEmpty) throw why;
      final shown = [...known.take(limit)];
      // Your own country can fill the list. That there is one across the
      // border is still worth a line or two.
      return shown.any((r) => r.isAcross) ? shown : [...shown, ...known.skip(limit).where((r) => r.isAcross).take(2)];
    }

    // Asked while the first question is on its way, as both take a moment.
    final here = across == null || address.saysWhere ? Future<String?>.value() : _countryAround(near, across);

    Future<List<AddressResult>> ask(String question) async {
      var found = await more(() => _ask(question, near, _asked, asName: number == null)) ?? const <AddressResult>[];
      if (await here case final country? when found.any((r) => r.country != country)) {
        // Close to a border the few that come are mostly from the other side.
        final own = await more(() => _ask(question, near, _asked, asName: number == null, country: country));
        bool isNew(AddressResult r) => !found.any((f) => f.point == r.point && f.title == r.title);
        found = [
          for (final r in [...found, ...?own?.where(isNew)])
            r.country == null || r.country == country ? r : r.across(),
        ];
      }
      all.addAll(found);
      return found;
    }

    final typed = ' ${normalizeWords(address.apart?.text ?? address.text).join(' ')} ';
    bool isTyped(String name) => typed.contains(' ${normalizeWords(name).join(' ')} ');
    bool inTypedTown(AddressResult r) => r.town != null && isTyped(r.town!);
    // "Washington Street" doesn't ask for the state.
    bool inTypedArea(AddressResult r) =>
        r.areas.any((area) => isTyped(area) && !' ${normalizeWords(r.title).join(' ')} '.contains(' ${normalizeWords(area).join(' ')} '));

    var doors = const <AddressResult>[];
    for (final question in address.questions) {
      final found = await ask(question);
      if (number == null && found.isNotEmpty) return say(_named(found, address, inTypedTown, inTypedArea, near));
      doors = _doors(found, address, near);
      if (doors.isNotEmpty) break;
    }
    if (number == null) return say(const []);
    // Not a door but a name with that number in it, like 100 Mile House.
    if (doors.isNotEmpty && doors.first.houseNumber == null) return say(doors);
    if (doors.where(inTypedTown) case final there when there.isNotEmpty) return say(there);
    if (doors.where(inTypedArea) case final there when there.isNotEmpty) return say(there);

    // Another house on the street, or of that number elsewhere, would only
    // mislead: without the house, the street itself is what is known.
    List<AddressResult> streets() {
      final seen = <String>{};
      return _closest(all.where((r) => r.isStreet && seen.add('${r.title}, ${r.subtitle}')), near);
    }
    if (doors.isEmpty && streets().isEmpty) await ask(address.street);
    if (streets().where(inTypedTown) case final there when there.isNotEmpty) return say(there);

    if (!address.saysWhere && (doors.length < enough || _away(doors.first, near) > _nearby)) {
      final town = await more(() => _townAt(near));
      if (town != null) {
        await ask('$number ${address.street}, $town');
        doors = _doors(all, address, near);
      }
      // Too few to choose from: the same street in other towns, then.
      if (doors.length < enough && !all.any((r) => r.isStreet)) await ask(address.street);
    }
    final known = <AddressResult>[...doors];
    for (final street in streets()) {
      if (known.length >= (doors.isEmpty ? limit : enough)) break;
      if (!doors.any((d) => d.town == street.town && _same(d.street, street.title))) known.add(street);
    }
    if (known.isNotEmpty) return say(known);
    // A street can have a name in another language than the one that was
    // typed. In the right town that is likelier than a mistake.
    return say(all.where((r) => r.houseNumber == null || (r.hasNumber(number) && inTypedTown(r))));
  }

  /// As many as there should be to choose from.
  static const enough = 3;

  /// More than are shown, as Photon's own order isn't by distance.
  static const _asked = 15;

  static double _away(AddressResult r, LatLng near) =>
      distanceMeters(near.latitude, near.longitude, r.point.latitude, r.point.longitude);

  static bool _same(String? a, String? b) => a != null && b != null && normalizeWords(a).join() == normalizeWords(b).join();

  /// The closest first, but those across a border after all others.
  static List<AddressResult> _closest(Iterable<AddressResult> found, LatLng near) => [...found]
    ..sort((a, b) => a.isAcross != b.isAcross ? (a.isAcross ? 1 : -1) : _away(a, near).compareTo(_away(b, near)));

  /// [rankDoors] of [found]. One door comes as a building and as an address.
  static List<AddressResult> _doors(List<AddressResult> found, TypedAddress address, LatLng near) {
    final seen = <String>{};
    return rankDoors(
      found.where((door) => door.fits(address) > 0 && seen.add('${door.title}, ${door.subtitle}')),
      address,
      near,
    );
  }

  /// Streets and places called what was typed: in the town that was typed, or
  /// the closest first. What only resembles it keeps Photon's order, after.
  ///
  /// What Photon puts first is among the first [enough]: of all that is called
  /// Eiffel Tower it is the one that is meant, however far. Across a border
  /// only if it is far: a shop of a chain just over it is no landmark.
  static List<AddressResult> _named(
    List<AddressResult> found,
    TypedAddress address,
    bool Function(AddressResult) inTypedTown,
    bool Function(AddressResult) inTypedArea,
    LatLng near,
  ) {
    if (found.any(inTypedTown)) return [...found.where(inTypedTown), ...found.where((r) => !inTypedTown(r))];
    final words = normalizeWords(address.text);
    bool called(AddressResult r) => wordsMatch(words, normalizeWords(r.title));
    // "church chicken michigan": nothing has all of that for a name.
    if (!found.any(called) && found.any(inTypedArea)) {
      return [..._closest(found.where(inTypedArea), near), ...found.where((r) => !inTypedArea(r))];
    }
    final others = found.where((r) => !called(r));
    final ranked = [
      ..._closest(found.where(called), near),
      ...others.where((r) => !r.isAcross),
      ...others.where((r) => r.isAcross),
    ];
    final first = found.first;
    if (ranked.indexOf(first) case final at when at >= enough && (!first.isAcross || _away(first, near) > _landmark)) {
      ranked.insert(enough - 1, ranked.removeAt(at));
    }
    return ranked;
  }

  static const _landmark = 500000.0;

  /// The country [at] is in, as two letters; null when nobody can say.
  ///
  /// What goes out is where you are to a kilometre, and across a river that
  /// may be another country. So of the rounded places around you it is the
  /// closest on this side of the border, and the first answer on this side.
  Future<String?> _countryAround(LatLng at, bool Function(LatLng) across) async {
    double round(double degrees) => (degrees * 100).round() / 100;
    final spots = [
      for (final up in const [0, -1, 1])
        for (final right in const [0, -1, 1])
          LatLng((round(at.latitude) + up / 100).clamp(-90, 90), (round(at.longitude) + right / 100).clamp(-180, 180)),
    ]..sort((a, b) => const Distance().distance(at, a).compareTo(const Distance().distance(at, b)));
    final spot = spots.where((s) => !across(s)).firstOrNull ?? spots.first;
    if (_country case (final known, final country) when known == spot) return country;
    try {
      // By itself it looks no further than a kilometre, and out in the
      // country there may be nothing that close.
      final answer = await _get('/reverse', {'limit': '10', 'radius': '50'}, spot).timeout(const Duration(seconds: 3));
      final country = parsePhoton(answer).where((r) => r.country != null && !across(r.point)).firstOrNull?.country;
      _country = (spot, country);
      return country;
    } on Exception {
      return null; // Then the closest come first.
    }
  }

  (LatLng, String?)? _country;

  /// The town around [at], which Photon knows too.
  Future<String?> _townAt(LatLng at) async {
    final place = _roughly(at).values.join(',');
    if (_town case (final known, final town) when known == place) return town;
    final found = parsePhoton(await _get('/reverse', {'limit': '1'}, at));
    final town = found.isEmpty ? null : found.first.town;
    _town = (place, town);
    return town;
  }

  /// The town around the last place it was asked for.
  (String, String?)? _town;

  /// What is [asName]d is asked for in English, or it is only known by what
  /// people there call it: the Eiffel Tower was one in Pennsylvania. Not a
  /// house, whose street has to be spelled as it is on the map, and not what
  /// is typed in another alphabet.
  ///
  /// With a [country] it is only asked for what is in there.
  Future<List<AddressResult>> _ask(String query, LatLng near, int limit, {bool asName = false, String? country}) async =>
      parsePhoton(await _get('/api/', {
        'q': query,
        'limit': '$limit',
        if (asName && !_otherAlphabet.hasMatch(query)) 'lang': 'en',
        'countrycode': ?country,
      }, near));

  static final _otherAlphabet = RegExp(r'[^\p{Script=Latin}\p{Script=Common}\p{Script=Inherited}]', unicode: true);

  /// All that goes out of where you are, or of where home is: to about a
  /// kilometre. It is enough to know the town, and how far each result is
  /// from your door is worked out here.
  static Map<String, String> _roughly(LatLng at) =>
      {'lat': at.latitude.toStringAsFixed(2), 'lon': at.longitude.toStringAsFixed(2)};

  Future<Object?> _get(String path, Map<String, String> asked, LatLng near) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: {
      ...asked,
      ..._roughly(near),
    });
    final response = await client
        .get(uri, headers: {'User-Agent': 'holdfast (emergency map)'})
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) throw http.ClientException('Photon answered ${response.statusCode}', uri);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }
}

/// Reads Photon's GeoJSON answer. Features it can't read are skipped.
List<AddressResult> parsePhoton(Object? json) {
  final features = json is Map ? json['features'] : null;
  if (features is! List) return const [];
  final results = <AddressResult>[];
  final seen = <String>{};
  for (final f in features) {
    if (f is! Map) continue;
    final coordinates = (f['geometry'] as Map?)?['coordinates'];
    final p = f['properties'];
    if (coordinates is! List || coordinates.length < 2 || p is! Map) continue;
    final lon = coordinates[0], lat = coordinates[1];
    if (lon is! num || lat is! num) continue;
    String? text(String key) => p[key] is String && (p[key] as String).isNotEmpty ? p[key] as String : null;
    final street = [?text('housenumber'), ?text('street')].join(' ');
    final title = text('name') ?? (street.isNotEmpty ? street : null);
    if (title == null) continue;
    final subtitle = [
      if (text('name') != null && street.isNotEmpty) street,
      ?text('city'),
      ?text('state'),
      ?text('country'),
    ].join(', ');
    // One street comes in as many pieces as it has postcodes, and one door
    // as a building and as an address.
    final isStreet = p['type'] == 'street';
    if ((isStreet || text('name') == null) && !seen.add('$title, $subtitle')) continue;
    results.add(AddressResult(
      title: title,
      subtitle: subtitle,
      point: LatLng(lat.toDouble(), lon.toDouble()),
      source: AddressSource.online,
      houseNumber: text('housenumber'),
      street: text('street'),
      town: text('city'),
      isStreet: isStreet,
      country: text('countrycode')?.toUpperCase(),
      areas: [?text('state'), ?text('country')],
    ));
  }
  return results;
}
