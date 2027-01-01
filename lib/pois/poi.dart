/// Supply locations ("points of interest") and the categories people filter
/// them by.
library;

import 'package:latlong2/latlong.dart';

import 'package:material_ui/material_ui.dart';

import 'parking_price.dart';

export '../map/distance.dart';
export 'parking_price.dart';

/// What a place can supply in an emergency.
///
/// The ids match the `cat` values written by `tool/import_pois.py`, which
/// is where OpenStreetMap tags are mapped onto these categories.
enum PoiCategory {
  bigbox('bigbox', 'Big-box', 'Big-box & general store', Icons.store_mall_directory_rounded, Color(0xFFE0A030)),
  grocery('grocery', 'Food', 'Grocery', Icons.shopping_basket_rounded, Color(0xFF5DAA5A)),
  hardware('hardware', 'Tools', 'Hardware', Icons.handyman_rounded, Color(0xFFB07A4F)),
  outdoor('outdoor', 'Outdoor', 'Outdoor & sporting', Icons.forest_rounded, Color(0xFF3E8E7E)),
  medical('medical', 'Medical', 'Medical', Icons.local_hospital_rounded, Color(0xFFE0565B)),
  water('water', 'Water', 'Drinking water', Icons.water_drop_rounded, Color(0xFF3A8FD6)),
  fuel('fuel', 'Fuel', 'Fuel & propane', Icons.local_gas_station_rounded, Color(0xFF8E6BD8)),
  shelter('shelter', 'Shelter', 'Shelter & safety', Icons.night_shelter_rounded, Color(0xFF6B7F99)),

  /// Airports and airfields (OSM `aeroway=aerodrome`): where airlifts,
  /// medical flights and supply drops land once roads are cut.
  airport('airport', 'Airports', 'Airport & airfield', Icons.local_airport_rounded, Color(0xFFC2589B)),

  /// A bed for the night, when home is out of reach. Not [shelter]: the way
  /// out leads there, and nobody has to pay for it.
  lodging('lodging', 'Hotels', 'Hotel & motel', Icons.hotel_rounded, Color(0xFF7F8A2B)),

  /// Where to leave the car. Nothing to live on, so it only shows when it is
  /// asked for. See ParkingLots.
  parking('parking', 'Parking', 'Parking', Icons.local_parking_rounded, Color(0xFF3D5FC4));

  const PoiCategory(this.id, this.shortLabel, this.label, this.icon, this.color);

  final String id;

  /// Fits on a filter chip.
  final String shortLabel;

  /// Used as a place's title when it has no name in OpenStreetMap.
  final String label;
  final IconData icon;

  /// Brand colour on light and dark maps. Night vision overrides it with red.
  final Color color;

  static PoiCategory? tryParse(String id) {
    for (final category in values) {
      if (category.id == id) return category;
    }
    return null;
  }
}

/// One place from a region's POI pack.
class Poi {
  const Poi({
    required this.id,
    required this.category,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.tags = const {},
    this.door,
  });

  /// OpenStreetMap element id, e.g. `n123` (node) or `w456` (way).
  final String id;
  final PoiCategory category;
  final String name;
  final double latitude;
  final double longitude;

  /// The handful of OSM tags the import keeps: brand, hours, phone, address.
  final Map<String, String> tags;

  /// Where people go in, when that isn't at the pin: the terminal of an
  /// airport, whose pin is among the runways.
  final LatLng? door;

  /// Where directions lead to.
  LatLng get wayIn => door ?? LatLng(latitude, longitude);

  /// What to show as a title: the name, else the brand, else what it is.
  String get title => name.isNotEmpty ? name : (tags['brand'] ?? (category == PoiCategory.parking || category == PoiCategory.lodging || isHospital ? kind : category.label));

  /// What it is called in English, when that is another name than [title]. Only
  /// maps built since 0.68 say so.
  String? get english => tags['name:en'];

  /// A clinic for animals. Maps downloaded before 0.18 don't say so, and put
  /// it among the clinics for people, so there the name decides.
  bool get forAnimals =>
      category == PoiCategory.medical && (tags['amenity'] == 'veterinary' || _animalName.hasMatch(name));

  /// "Vet center" is for veterans, and a PET scan for people.
  static final _animalName = RegExp(
    r'v[eé]t[eé]rin|\banim(al|aux)|\bvets?\b(?! cent)|\bpets?\b(?![ /-]*(scan|ct|imag))',
    caseSensitive: false,
  );

  /// Whether the map says this is a hospital, whatever it is called: many
  /// are a "Health Centre". Only maps built since 0.18 say so.
  bool get isHospital => category == PoiCategory.medical && tags['amenity'] == 'hospital';

  /// What it is, under its name in a list.
  String get kind => forAnimals
      ? 'Vet for animals'
      : isHospital
      ? 'Hospital'
      : category == PoiCategory.parking
      ? switch (tags['parking']) {
          'multi-storey' => 'Parking garage',
          'underground' => 'Underground parking',
          _ => 'Parking lot',
        }
      : _bed ?? category.label;

  String? get _bed => category != PoiCategory.lodging
      ? null
      : switch (tags['tourism']) {
          'motel' => 'Motel',
          'hostel' => 'Hostel',
          'guest_house' => 'Guest house',
          _ => 'Hotel',
        };

  /// What the map says about parking here: "Free, 45 spaces", "Paid: 4
  /// CAD/hour".
  String? get parkingFacts => _parkingFacts(parkingPrice);

  /// The same where there is one line for it.
  String? get parkingFactsShort => _parkingFacts(parkingPrice?.short);

  /// What parking costs here, as somebody wrote it on the map.
  ParkingPrice? get parkingPrice => switch (tags['charge']) {
    final charge? when category == PoiCategory.parking => ParkingPrice(charge),
    _ => null,
  };

  String? _parkingFacts(Object? price) {
    final facts = [
      ...switch (tags['fee']) {
        'no' => ['Free'],
        'yes' => [price == null ? 'Paid' : 'Paid: $price'],
        _ => const <String>[],
      },
      if (tags['capacity'] case final spaces?) '$spaces space${spaces == '1' ? '' : 's'}',
      if (tags['access'] == 'customers') 'customers only',
    ];
    if (category != PoiCategory.parking || facts.isEmpty) return null;
    final line = facts.join(', ');
    return line[0].toUpperCase() + line.substring(1);
  }

  /// The same, short enough to go before how far it is.
  String get shortKind => forAnimals
      ? 'Vet'
      : isHospital
      ? 'Hospital'
      : parkingFactsShort ?? _bed ?? category.shortLabel;

  /// Whether [words], in lower case, begin what the map calls this kind of
  /// place: "hospital", "fire station".
  bool isKind(String words) =>
      words.length >= 3 && (tags[_bed == null ? 'amenity' : 'tourism']?.replaceAll('_', ' ').startsWith(words) ?? false);

  IconData get icon => forAnimals ? Icons.pets_rounded : category.icon;

  /// When it is open, as the map says it. Not for a hospital or a shelter:
  /// those may be the hours of its office or for visitors, and nobody who
  /// needs one should be told that it is closed. Nor for a hotel, where they are
  /// those of the desk.
  String? get hours => hasNoHours ? null : tags['opening_hours'];

  /// Whether it is never to be called closed. See [hours].
  bool get hasNoHours => isHospital || category == PoiCategory.shelter || category == PoiCategory.lodging;

  /// One-line street address when the data has one.
  String? get address {
    final street = tags['addr:street'];
    if (street == null) return null;
    final number = tags['addr:housenumber'];
    final city = tags['addr:city'];
    return [if (number != null) '$number $street' else street, ?city].join(', ');
  }

  static Poi? fromJson(Map<String, Object?> json) {
    final category = PoiCategory.tryParse(json['cat'] as String? ?? '');
    if (category == null) return null; // newer pack with a category we don't know
    return Poi(
      id: json['id']! as String,
      category: category,
      name: (json['name'] as String?) ?? '',
      latitude: (json['lat']! as num).toDouble(),
      longitude: (json['lon']! as num).toDouble(),
      tags: ((json['tags'] as Map?) ?? const {}).cast<String, String>(),
      door: switch (json['door']) {
        [final num lat, final num lon] => LatLng(lat.toDouble(), lon.toDouble()),
        _ => null,
      },
    );
  }

  /// The same shape [fromJson] reads, so a place can be saved on its own
  /// (a starred place outlives the region pack it came from).
  Map<String, Object?> toJson() => {
        'id': id,
        'cat': category.id,
        if (name.isNotEmpty) 'name': name,
        'lat': latitude,
        'lon': longitude,
        if (tags.isNotEmpty) 'tags': tags,
        if (door case final door?) 'door': [door.latitude, door.longitude],
      };
}

/// "850 m", "2.4 km", "38 km".
String formatDistance(double meters) {
  if (meters < 1000) return '${(meters / 10).round() * 10} m';
  if (meters < 10000) return '${(meters / 1000).toStringAsFixed(1)} km';
  return '${(meters / 1000).round()} km';
}
