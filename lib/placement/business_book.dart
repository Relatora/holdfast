/// Shops, restaurants, offices and the like, by name or by kind, without a
/// connection.
///
/// The map server collects them from OpenStreetMap into a small file for each
/// map (`<id>.businesses.bin`; server/osm/business.go writes it and describes
/// its format). All of Ontario takes 4 MB. Nothing of it stays in memory: a
/// search goes through the names and the kinds, and then only looks up those
/// businesses that have one of them.
///
/// What people live on in an emergency (water, food, medicine, fuel, shelter)
/// is on the places list, `lib/pois/`, and not in here.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../pois/poi.dart';
import 'address_book.dart';
import 'address_search.dart';
import 'letters.dart';
import 'pack_reader.dart';
import 'typed_address.dart';

/// The businesses [query] can mean in the files that [packs] reads one by one,
/// those that fit it best and are the closest to [near] first. Reads whole
/// files while everything waits, so not for the thread that draws.
List<AddressResult> businessesIn(Iterable<Uint8List?> packs, String query, {required LatLng near, int limit = 20}) {
  final wanted = _Wanted(query);
  if (wanted.terms.isEmpty) return const [];
  final found = <_Hit>[];
  for (final pack in packs) {
    if (pack == null) continue;
    try {
      _search(pack, wanted, near, limit, found);
    } on FormatException {
      continue; // A file that can't be read costs its own businesses only.
    }
  }
  found.sort((a, b) => a.score.compareTo(b.score));
  return [for (final hit in found.take(limit)) hit.result];
}

/// When the business called [name] at [at] is open, as the map says it: null
/// when it isn't in [pack], or the map doesn't say. A place is only known by
/// its name and where it is once somebody has chosen it.
String? hoursIn(Uint8List pack, LatLng at, String name) {
  try {
    final r = PackReader(pack)..expect('HFBU', 1);
    final hours = _Hours.of(pack);
    if (hours == null) return null;
    final names = _skipTexts(r);
    _skipTexts(r);
    final kinds = _kindsOf(r);
    final cosLat = math.cos(at.latitude * math.pi / 180);
    ({double meters, int nth, String kind})? closest;
    var nth = 0;
    for (final group in kinds) {
      var lat = 0, lon = 0;
      for (var i = 0; i < group.count; i++, nth++) {
        final called = r.uint();
        r
          ..uint() // its other name
          ..uint() // the street
          ..uint(); // the town
        final length = r.uint();
        r.at += length;
        lat += r.sint();
        lon += r.sint();
        final dy = (lat / 1e5 - at.latitude) * 111200;
        final dx = ((lon / 1e5 - at.longitude + 540) % 360 - 180) * 111200 * cosLat;
        final meters = math.sqrt(dx * dx + dy * dy);
        if (meters > samePlaceMeters || closest != null && meters >= closest.meters) continue;
        if (called >= names.length) throw const FormatException('No such text');
        final title = called == 0 ? businessLabel(group.kind) : (PackReader(pack)..at = names[called]).text();
        if (_fold(title) == _fold(name)) closest = (meters: meters, nth: nth, kind: group.kind);
      }
    }
    return closest == null ? null : hours.ofBusiness(closest.nth, closest.kind);
  } on FormatException {
    return null;
  }
}

/// The hours at a hospital may be those for visitors, and at a hotel those of
/// the desk.
final _alwaysThere = RegExp('hospital|emergency|hospice|nursing|hotel|motel|hostel|guest_house');

/// Two mentions of one place are this close: a point in its middle and one at
/// its door.
const samePlaceMeters = 80.0;

/// Whether [query] sounds like a street: "queen street", "king st w". Those
/// go above the businesses that have one in their name.
bool soundsLikeStreet(String query) {
  final words = normalizeWords(query);
  return words.length > 1 && words.any(isStreetWord);
}

/// A place on the map or a business, with how far it is.
typedef FoundPlace = ({Poi? poi, AddressResult? business, double meters});

/// [pois] and [businesses] that [query] found, in one list. What is that kind
/// of place on the list of what people live on stays on top, whoever has it in
/// a name: "hospital" is for somebody in a hurry. The others go by distance.
/// A hotel is on both lists, and is shown as the place. What is across a border
/// goes after all of these: the businesses that say so,
/// and the pois in [across].
List<FoundPlace> withBusinesses(
  String query,
  List<Poi> pois,
  List<AddressResult> businesses, {
  required LatLng near,
  Set<Poi> across = const {},
}) {
  final words = query.trim().toLowerCase();
  double away(double lat, double lon) => distanceMeters(near.latitude, near.longitude, lat, lon);
  final wanted = _Wanted(query);
  final first = <FoundPlace>[], others = <({FoundPlace place, double score})>[];
  for (final poi in pois) {
    final FoundPlace place = (poi: poi, business: null, meters: away(poi.latitude, poi.longitude));
    if (businesses.isEmpty || poi.isKind(words)) {
      first.add(place); // As the places list has put them.
    } else {
      others.add((place: place, score: _score(place.meters, math.min(wanted.fit(poi.title), wanted.fit(poi.english ?? '')))));
    }
  }
  final named = <String, List<Poi>>{};
  for (final poi in pois) {
    (named[_fold(poi.title)] ??= []).add(poi);
  }
  for (final hit in businesses) {
    final same = named[_fold(hit.title)] ?? const [];
    if (same.any((p) => distanceMeters(p.latitude, p.longitude, hit.point.latitude, hit.point.longitude) <= samePlaceMeters)) continue;
    final FoundPlace place = (poi: null, business: hit, meters: away(hit.point.latitude, hit.point.longitude));
    others.add((place: place, score: _score(place.meters, wanted.fit(hit.title, kind: hit.kind ?? ''))));
  }
  others.sort((a, b) => a.score.compareTo(b.score));
  final all = [...first, for (final other in others) other.place];
  return [
    for (final place in all) if (!isPlaceAcross(place, across)) place,
    for (final place in all) if (isPlaceAcross(place, across)) place,
  ];
}

bool isPlaceAcross(FoundPlace place, Set<Poi> across) => place.business?.isAcross ?? across.contains(place.poi);

/// "Restaurant, pizza" for `restaurant/pizza;italian`.
String businessLabel(String kind) {
  final slash = kind.indexOf('/');
  final what = (slash < 0 ? kind : kind.substring(0, slash));
  final name = _labels[what] ?? what.replaceAll('_', ' ');
  final more = slash < 0 || what == 'place_of_worship' ? '' : kind.substring(slash + 1).split(';').first.replaceAll('_', ' ');
  if (what == 'place_of_worship') {
    if (_worship[kind.substring(slash + 1)] case final building? when slash > 0) return building;
  }
  final label = more.isEmpty ? name : '$name, $more';
  return label.isEmpty ? '' : label[0].toUpperCase() + label.substring(1);
}

/// Where the map's own word isn't what people call it.
const _labels = {
  'alcohol': 'liquor store',
  'atm': 'ATM',
  'books': 'bookshop',
  'car': 'car dealer',
  'car_parts': 'car parts',
  'clothes': 'clothes shop',
  'electronics': 'electronics shop',
  'estate_agent': 'real estate',
  'furniture': 'furniture shop',
  'gift': 'gift shop',
  'government': 'government office',
  'jewelry': 'jeweller',
  'mobile_phone': 'phone shop',
  'pet': 'pet shop',
  'shoes': 'shoe shop',
  'townhall': 'town hall',
  'toys': 'toy shop',
};

const _worship = {
  'christian': 'Church',
  'muslim': 'Mosque',
  'jewish': 'Synagogue',
  'buddhist': 'Buddhist temple',
  'hindu': 'Hindu temple',
  'sikh': 'Gurdwara',
  'shinto': 'Shrine',
};

/// What else people type for a kind of business.
const _alsoCalled = {
  'alcohol': 'beer wine spirits',
  'apartment': 'lodging accommodation',
  'atm': 'cash machine money',
  'bakery': 'bread',
  'bank': 'cash money',
  'beauty': 'nails salon spa',
  'books': 'bookstore',
  'bus_station': 'coach terminal',
  'cafe': 'coffee tea',
  'car': 'dealership',
  'car_rental': 'rent a car',
  'car_repair': 'mechanic garage auto',
  'charging_station': 'ev charger electric car',
  'childcare': 'daycare nursery',
  'cinema': 'movies movie theater theatre film',
  'clothes': 'clothing store fashion',
  'computer': 'laptop',
  'electronics': 'store',
  'estate_agent': 'realtor property',
  'fast_food': 'food takeaway takeout eat',
  'ferry_terminal': 'boat',
  'fitness_centre': 'gym fitness center',
  'florist': 'flowers',
  'food_court': 'eat',
  'furniture': 'store',
  'gift': 'store souvenirs',
  'government': 'service',
  'guest_house': 'lodging accommodation bed and breakfast bnb',
  'hairdresser': 'barber haircut hair salon',
  'hostel': 'lodging accommodation',
  'hotel': 'lodging accommodation motel',
  'ice_rink': 'skating arena',
  'jewelry': 'jewellery jeweler',
  'kindergarten': 'preschool daycare nursery',
  'laundry': 'laundromat',
  'lawyer': 'solicitor attorney legal',
  'mall': 'shopping centre center',
  'mobile_phone': 'cell phone store',
  'motel': 'lodging accommodation hotel',
  'optician': 'glasses eye doctor',
  'pet': 'store',
  'physiotherapist': 'physio physiotherapy',
  'place_of_worship': 'church mosque temple synagogue',
  'post_office': 'mail parcel',
  'pub': 'bar',
  'recycling': 'dump waste',
  'restaurant': 'food eat dinner lunch',
  'shoes': 'store',
  'sports_centre': 'gym sport center arena',
  'station': 'train railway metro',
  'storage_rental': 'self storage',
  'swimming_pool': 'swim',
  'toilets': 'washroom bathroom restroom toilet wc',
  'townhall': 'city hall',
  'toys': 'store',
  'travel_agency': 'agent',
  'tyres': 'tires tire tyre',
};

/// All the words that find a kind.
String _wordsOf(String kind) {
  final slash = kind.indexOf('/');
  final what = slash < 0 ? kind : kind.substring(0, slash);
  // One religion's building isn't another's.
  if (what == 'place_of_worship' && slash > 0) return 'place of worship ${businessLabel(kind)}';
  return '$kind ${businessLabel(kind)} ${_alsoCalled[what] ?? ''}'.replaceAll('_', ' ');
}

/// What gives its name to all that is in it: the food court, the post office
/// and the washrooms of a shopping centre have its name in theirs.
const _namesOthers = {'mall', 'marketplace'};

/// The lower the better. [fit] is how far off a place counts for how well it
/// fits what was typed.
double _score(double meters, double fit) => (meters + 300) * fit;

/// The typed words are in it [clear]ly, or only begin some of its words; they
/// are in its name, or just that and no more ([exact]).
double _fitOf(String kind, {required bool clear, required bool inName, required bool exact}) {
  if (!clear) return 3;
  if (!inName) return 1;
  // Not so little that a far one goes above the same chain round the corner.
  final fit = exact ? 0.6 : 1.0;
  final slash = kind.indexOf('/');
  return _namesOthers.contains(slash < 0 ? kind : kind.substring(0, slash)) ? fit / 2 : fit;
}

class _Hit {
  _Hit(this.result, this.score);
  final AddressResult result;
  final double score;
}

/// What to look for, taken apart once.
class _Wanted {
  _Wanted(String query) {
    final address = TypedAddress(query);
    // "12 Main Street" is a door, and no shop.
    if (address.number != null && _door.hasMatch(address.plain)) return;
    var words = _fold(oneLine(query)).split(_between).where((w) => w.isNotEmpty).toList();
    // "coffee shop near me": the place is meant, and near is where it looks.
    final telling = [for (final word in words) if (!_filler.contains(word)) word];
    if (telling.isNotEmpty) words = telling;
    if (words.fold(0, (length, w) => length + w.length) < 2) return;
    terms.addAll(words.take(8).map(_Term.new));
  }

  static final _door = RegExp(r'^\s*\d+\s*[a-z]?\s+.*\p{L}{3,}', caseSensitive: false, unicode: true);
  static final _between = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
  static const _filler = {
    'near', 'nearby', 'nearest', 'closest', 'me', 'here', 'around', 'the', 'a', 'an', 'in', 'on', 'at', 'to', 'for', 'and', //
    'shop', 'shops', 'store', 'stores', 'place', 'places', 'find',
  };

  final terms = <_Term>[];
  int get all => (1 << terms.length) - 1;

  /// The terms that only say what sort of street it is.
  late final int generic = [
    for (final (i, term) in terms.indexed) if (isStreetWord(term.word)) 1 << i,
  ].fold(0, (mask, bit) => mask | bit);

  /// Which terms are in [text]: those that are a word of it, and those that
  /// only begin one.
  ({int whole, int begun}) inText(String text) {
    final folded = _fold(text), ascii = folded.length == text.length && !beyondAscii.hasMatch(text);
    var whole = 0, begun = 0;
    for (final (i, term) in terms.indexed) {
      switch (term.inText(folded, ascii: ascii)) {
        case 2:
          whole |= 1 << i;
        case 1:
          begun |= 1 << i;
      }
    }
    return (whole: whole, begun: begun);
  }

  /// Whether [inText] can find anything in the text of [bytes] from [start] to
  /// [end]. Nearly always it can't, and a big city has a hundred thousand
  /// names: this tells without making a text of each.
  bool mayBeIn(Uint8List bytes, int start, int end) {
    for (var i = start; i < end; i++) {
      final b = bytes[i];
      // In UTF-8 the accented letters start with one of these.
      if (_starts[b] || _hasLatin && (b >= 0xc3 && b <= 0xcb || b == 0xe1)) return true;
    }
    return false;
  }

  /// The bytes that a term can start with, in either case.
  late final _starts = () {
    final starts = List.filled(256, false);
    for (final term in terms) {
      for (final spelling in [term.word, term._spelled, term.word.toUpperCase()]) {
        if (spelling.isNotEmpty) starts[utf8.encode(spelling).first] = true;
      }
    }
    return starts;
  }();
  late final _hasLatin = terms.any((term) => term.word.codeUnitAt(0) < 0x80);

  /// See [_fitOf].
  double fit(String name, {String kind = ''}) {
    final inName = inText(name).whole == all;
    return _fitOf(
      kind,
      clear: terms.isNotEmpty && (inName || inText('$name ${_wordsOf(kind)}').whole == all),
      inName: inName,
      exact: inName && isAllOf(_fold(name)),
    );
  }

  /// Whether [folded], which has all the terms, has no other words that say
  /// anything.
  bool isAllOf(String folded) =>
      folded.split(_between).where((w) => w.isNotEmpty && !_filler.contains(w)).length <= terms.length;
}

/// Lower case, without accents or apostrophes: "McDonald’s" is "mcdonalds".
String _fold(String text) => searchable(text.replaceAll(_apostrophe, ''));

final _apostrophe = RegExp("['’‘`]");

class _Term {
  _Term(this.word)
    : _plural = word.length > 3 && word.endsWith('s') ? word.substring(0, word.length - 1) : null,
      _spelled = spelledOut(word),
      _umlauts = word.replaceAll('ae', 'a').replaceAll('oe', 'o').replaceAll('ue', 'u'),
      _joined = _wide.hasMatch(word);

  final String word;

  /// "hotels" also asks for a hotel, "st" for a street, and "Mueller" for
  /// Müller.
  final String? _plural;
  final String _spelled, _umlauts;

  /// Of a script without spaces, where a word can be anywhere.
  final bool _joined;

  static final _wide = RegExp(r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]', unicode: true);

  /// 2 when it is a word of [text], 1 when it begins one, else 0.
  int inText(String text, {required bool ascii}) {
    var best = _find(word, text);
    if (best < 2 && _spelled != word) best = math.max(best, _find(_spelled, text));
    if (best < 2 && !ascii && _umlauts != word) best = math.max(best, _find(_umlauts, text));
    // "el", typed so far, is also the one of "El Pollo": see [searchable].
    if (best < 2 && word == 'el' && _find('al', text) == 2) best = 2;
    if (best < 2 && _plural != null && _find(_plural, text) == 2) best = 2;
    return best;
  }

  int _find(String what, String text) {
    var best = 0;
    for (var at = text.indexOf(what); at >= 0; at = text.indexOf(what, at + 1)) {
      if (_joined) return 2;
      if (at > 0 && _isLetter(text.codeUnitAt(at - 1))) continue;
      final end = at + what.length;
      if (end == text.length || !_isLetter(text.codeUnitAt(end))) return 2;
      best = 1;
    }
    return best;
  }

  /// Anything beyond ASCII counts as one, but for the few marks that names
  /// have between words.
  static bool _isLetter(int unit) =>
      unit >= 0x61 && unit <= 0x7a ||
      unit >= 0x30 && unit <= 0x39 ||
      unit > 0xbf && !(unit >= 0x2000 && unit <= 0x206f) && !(unit >= 0x3000 && unit <= 0x303f) && unit != 0x30fb;
}

/// Where each of the texts that come next in [r] is, from 1.
List<int> _skipTexts(PackReader r) {
  final count = r.uint();
  if (count > r.bytes.length) throw const FormatException('More texts than bytes');
  final at = List.filled(count + 1, 0);
  for (var i = 1; i <= count; i++) {
    at[i] = r.at;
    final length = r.uint();
    r.at += length;
  }
  return at;
}

typedef _Kind = ({String kind, int count, int bytes});

List<_Kind> _kindsOf(PackReader r) => [
  for (var i = r.uint(); i > 0; i--) (kind: r.text(), count: r.uint(), bytes: r.uint()),
];

/// The end of the file, which says when its businesses are open. Maps from
/// before 0.47 end without it.
class _Hours {
  _Hours._(this._pack, this._texts, this._list);
  final Uint8List _pack;
  final List<int> _texts;

  /// Where the list of which hours each business has starts.
  final int _list;

  static _Hours? of(Uint8List pack) {
    final end = pack.length - 8;
    if (end < 5 || ascii.decode(Uint8List.sublistView(pack, end + 4), allowInvalid: true) != 'HFOH') return null;
    final start = end - ByteData.sublistView(pack).getUint32(end, Endian.little);
    if (start < 5) return null;
    final r = PackReader(pack)..at = start;
    final texts = _skipTexts(r);
    return _Hours._(pack, texts, r.at);
  }

  /// The hours of business number [nth] in the file, which is a [kind].
  String? ofBusiness(int nth, String kind) {
    if (_alwaysThere.hasMatch(kind)) return null;
    final r = PackReader(_pack)..at = _list;
    for (var i = 0; i < nth; i++) {
      r.uint();
    }
    final which = r.uint();
    if (which >= _texts.length) throw const FormatException('No such hours');
    return which == 0 ? null : (PackReader(_pack)..at = _texts[which]).text();
  }
}

void _search(Uint8List pack, _Wanted wanted, LatLng near, int limit, List<_Hit> into) {
  final r = PackReader(pack)..expect('HFBU', 1);
  // Where each text is, and which terms it has. Kept as numbers: a big city
  // has a hundred thousand names, and shows twenty.
  ({List<int> at, Uint8List whole, Uint8List begun, Set<int> exact}) texts() {
    final count = r.uint();
    if (count > pack.length) throw const FormatException('More texts than bytes');
    final at = List.filled(count + 1, 0), whole = Uint8List(count + 1), begun = Uint8List(count + 1);
    final exact = <int>{};
    for (var i = 1; i <= count; i++) {
      at[i] = r.at;
      final length = r.uint(), start = r.at;
      if (start + length > pack.length) throw const FormatException('Ends too early');
      if (!wanted.mayBeIn(pack, start, start + length)) {
        r.at += length;
        continue;
      }
      final text = r.textOf(length), has = wanted.inText(text);
      whole[i] = has.whole;
      begun[i] = has.begun;
      if (has.whole == wanted.all && wanted.isAllOf(_fold(text))) exact.add(i);
    }
    return (at: at, whole: whole, begun: begun, exact: exact);
  }

  final names = texts(), wheres = texts();
  final kinds = _kindsOf(r);
  final all = wanted.all, anyName = names.whole.any((m) => m > 0) || names.begun.any((m) => m > 0);
  final cosLat = math.cos(near.latitude * math.pi / 180);

  String? textAt(int at) {
    if (at == 0) return null;
    final back = r.at;
    r.at = at;
    final text = r.text();
    r.at = back;
    return text;
  }

  final best = <({double score, String kind, int name, int street, int town, int numberAt, int lat, int lon, int nth})>[];
  var start = r.at, before = 0;
  for (final group in kinds) {
    final end = start + group.bytes;
    final kind = wanted.inText(_wordsOf(group.kind));
    if (kind.whole | kind.begun == 0 && !anyName) {
      start = end;
      before += group.count;
      continue;
    }
    r.at = start;
    var lat = 0, lon = 0;
    for (var i = 0; i < group.count; i++) {
      final name = r.uint(), other = r.uint(), street = r.uint(), town = r.uint(), numberAt = r.at;
      if (math.max(name, other) >= names.at.length || math.max(street, town) >= wheres.at.length) {
        throw const FormatException('No such text');
      }
      final length = r.uint(); // of the house number; not in one line, which adds to where it was before
      r.at += length;
      lat += r.sint();
      lon += r.sint();
      final whole = names.whole[name] | names.whole[other] | kind.whole;
      final core = whole | names.begun[name] | names.begun[other] | kind.begun;
      if (core & ~wanted.generic == 0) continue; // "main street" is a street
      var clear = whole;
      if (core != all) {
        // The rest may say where it is: "starbucks queen street".
        final place = wheres.whole[street] | wheres.whole[town] | wheres.begun[street] | wheres.begun[town];
        if ((core | place) != all || all & ~core & ~wanted.generic == 0) continue;
        clear |= wheres.whole[street] | wheres.whole[town];
      }
      // Flat is near enough for putting them in order, and there are many.
      final dy = (lat / 1e5 - near.latitude) * 111200;
      final dx = ((lon / 1e5 - near.longitude + 540) % 360 - 180) * 111200 * cosLat;
      final fit = _fitOf(
        group.kind,
        clear: clear == all,
        inName: names.whole[name] == all || names.whole[other] == all,
        exact: names.exact.contains(name) || names.exact.contains(other),
      );
      final score = _score(math.sqrt(dx * dx + dy * dy), fit);
      if (best.length >= limit && score >= best.last.score) continue;
      final hit = (
        score: score, kind: group.kind, name: name, street: street, town: town, numberAt: numberAt, lat: lat, lon: lon,
        nth: before + i,
      );
      var place = best.length;
      while (place > 0 && best[place - 1].score > score) {
        place--;
      }
      best.insert(place, hit);
      if (best.length > limit) best.removeLast();
    }
    if (r.at != end) throw const FormatException('A kind of the wrong length');
    start = end;
    before += group.count;
  }
  final hours = best.isEmpty ? null : _Hours.of(pack);
  for (final hit in best) {
    final label = businessLabel(hit.kind);
    final name = textAt(names.at[hit.name]) ?? label;
    final street = textAt(wheres.at[hit.street]), town = textAt(wheres.at[hit.town]);
    final number = textAt(hit.numberAt) ?? '';
    final address = [
      if (street != null) number.isEmpty ? street : doorTitle(number, street),
      ?town,
    ].join(', ');
    into.add(_Hit(
      AddressResult(
        title: name,
        subtitle: [if (name != label) label, if (address.isNotEmpty) address].join(' · '),
        point: LatLng(hit.lat / 1e5, hit.lon / 1e5),
        source: AddressSource.business,
        kind: hit.kind,
        street: street,
        town: town,
        hours: hours?.ofBusiness(hit.nth, hit.kind),
      ),
      hit.score,
    ));
  }
}
