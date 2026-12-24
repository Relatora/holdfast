/// How many of a map's places directions can reach, from one of its towns,
/// before and after a change to lib/routing.
///
///     flutter test tool/reach_test.dart
///
/// Reads every map in regions/ that has both places and roads. Under tool/
/// because those maps aren't in the repository.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

void main() {
  for (final file in Directory('regions').listSync().whereType<File>()) {
    if (!file.path.endsWith('.routing.bin')) continue;
    final region = file.uri.pathSegments.last.split('.').first;
    final places = File('regions/$region.pois.json');
    if (!places.existsSync()) continue;
    test(region, () {
      final router = Router(RoutingGraph.decode(file.readAsBytesSync()));
      final all = [for (final p in (jsonDecode(places.readAsStringSync()) as Map)['pois'] as List) p as Map<String, Object?>];
      // From the middle of town: the middle of all its shops.
      final shops = [for (final p in all) if (p['cat'] == 'grocery') p];
      double middle(String key) => ([for (final p in shops) (p[key]! as num).toDouble()]..sort())[shops.length ~/ 2];
      final from = LatLng(middle('lat'), middle('lon'));
      final airports = [for (final p in all) if (p['cat'] == 'airport') p];
      final step = (all.length / 60).ceil();
      final some = [for (var i = 0; i < all.length; i += step) all[i]];
      for (final (what, tried) in [('airports', airports.take(40).toList()), ('places', some)]) {
        var reached = 0;
        final missed = <String>[], far = <String>[];
        for (final p in tried) {
          final to = LatLng((p['lat']! as num).toDouble(), (p['lon']! as num).toDouble());
          try {
            final last = router.plan(from, to, TravelMode.car).points.last;
            reached++;
            final gap = distanceMeters(last.latitude, last.longitude, to.latitude, to.longitude);
            if (gap > 300) far.add('${p['name']} ${gap.round()} m');
          } on NoRouteException catch (e) {
            missed.add('${p['name']}: ${e.message}');
          }
        }
        // ignore: avoid_print
        print('$region: $reached of ${tried.length} $what. Missed: ${missed.take(6)}. Road ends away: ${far.take(8)}');
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
