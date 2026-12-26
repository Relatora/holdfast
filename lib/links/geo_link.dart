/// Links to places, as other apps and Google's assistant send them:
/// `geo:42.97,-82.39`, `geo:0,0?q=12+Main+Street`, and for the car
/// `geo.action:?act=report_crash`.
///
/// https://developer.android.com/develop/devices/assistant/intents-assistant-nav-app
/// https://developer.android.com/guide/components/google-maps-intents
library;

import 'package:latlong2/latlong.dart';

import '../routing/router.dart' show TravelMode;

/// What to do with the place.
enum GeoWish { look, go, addStop }

/// A place, by its position or by words to search for.
class GeoLink {
  const GeoLink({this.at, this.near, this.words = '', this.wish = GeoWish.go, this.avoid = '', this.by});

  /// Where the place is, with [words] for its name. Null when it has to be
  /// found by its words.
  final LatLng? at;

  /// Where to look for [words]: "coffee near here" has where you are now.
  /// Never a place to go to by itself.
  final LatLng? near;
  final String words;
  final GeoWish wish;

  /// How to get there, where the link says so, as links to Google Maps do.
  final TravelMode? by;

  /// Of f, h and t: ferries, highways and tolls.
  final String avoid;

  /// Null when [link] is no `geo:` link, or says nothing. One that was sent as
  /// a [search] is only looked at, unless it says otherwise.
  static GeoLink? parse(String link, {bool search = false}) {
    final (uri, fields) = _read(link);
    // ".offline" is what the assistant adds when it has no connection itself.
    if (uri == null || (uri.scheme != 'geo' && uri.scheme != 'geo.offline')) return null;
    var words = (fields['q'] ?? '').trim();
    // Null Island stands for "no position": the words say where.
    var near = _position(uri.path);
    if (near != null && near.latitude == 0 && near.longitude == 0) near = null;
    var at = words.isEmpty ? near : null;
    // A pin dropped by hand: "42.97,-82.39(Cabin)".
    final pin = RegExp(r'^(-?[\d.]+\s*,\s*-?[\d.]+)\s*(?:\((.*)\))?$').firstMatch(words);
    if (pin != null && _position(pin[1]!) != null) {
      at = _position(pin[1]!);
      words = pin[2] ?? '';
    }
    if (at == null && words.isEmpty) return null;
    return GeoLink(
      at: at,
      near: at == null ? near : null,
      words: words,
      wish: switch (fields['intent']) {
        'directions' => GeoWish.look,
        'add_a_stop' => GeoWish.addStop,
        null when search => GeoWish.look,
        _ => GeoWish.go,
      },
      avoid: fields['avoid'] ?? '',
      by: switch (fields['mode']) {
        'd' => TravelMode.car,
        'w' => TravelMode.walk,
        'b' => TravelMode.bike,
        _ => null,
      },
    );
  }

  /// What a `geo.action:` link asks for, and the fields with it.
  static ({String act, Map<String, String> fields})? action(String link) {
    final (uri, fields) = _read(link);
    if (uri == null || (uri.scheme != 'geo.action' && uri.scheme != 'geo.action.offline')) return null;
    final act = fields['act'];
    return act == null ? null : (act: act, fields: fields);
  }

  static (Uri?, Map<String, String>) _read(String link) {
    final uri = Uri.tryParse(link);
    if (uri == null) return (null, const {});
    try {
      return (uri, uri.queryParameters);
    } on FormatException {
      return (null, const {}); // Badly escaped letters.
    } on ArgumentError {
      return (null, const {});
    }
  }

  static LatLng? _position(String text) {
    // "42.97,-82.39;u=35" says how sure it is, and a third number how high.
    final parts = text.split(';').first.split(',');
    if (parts.length < 2) return null;
    final lat = double.tryParse(parts[0].trim()), lon = double.tryParse(parts[1].trim());
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) return null;
    return LatLng(lat, lon);
  }
}
