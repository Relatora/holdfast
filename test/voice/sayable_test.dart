import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/voice/sayable.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

void main() {
  test('a name is said as it is, in its own half, or not at all', () {
    expect(sayable('Bank St'), 'Bank St');
    expect(sayable('Rue de l\'Église'), 'Rue de l\'Église');
    expect(sayable('401'), '401');
    expect(sayable('Cairo Tower برج القاهرة'), 'Cairo Tower');
    expect(sayable('東京駅 (Tokyo Station)'), 'Tokyo Station');
    expect(sayable('Wenceslas Square / Вацлавская'), 'Wenceslas Square');
    for (final name in ['شارع طلعت حرب', 'شارع 26 يوليو', 'улица Ленина', '銀座', 'Λεωφόρος', '']) {
      expect(sayable(name), isNull, reason: name);
    }
  });

  List<RouteStep> steps(String second, {List<String>? english}) {
    // East, then left: the second street is the one that matters.
    final pack = PackBuilder();
    final a = pack.vertex(30.000, 31.000), b = pack.vertex(30.000, 31.010), c = pack.vertex(30.010, 31.010);
    pack
      ..edge(a, b, name: 'First Street')
      ..edge(b, c, name: second);
    final read = RoutingGraph.decode(pack.build());
    final graph = RoutingGraph(
      names: read.names,
      otherNames: {if (english != null) read.names.indexOf(second): english},
      vertexLat: read.vertexLat,
      vertexLon: read.vertexLon,
      edgeFrom: read.edgeFrom,
      edgeTo: read.edgeTo,
      edgeLengthDm: read.edgeLengthDm,
      edgeModes: read.edgeModes,
      edgeFlags: read.edgeFlags,
      edgeClass: read.edgeClass,
      edgeMaxSpeed: read.edgeMaxSpeed,
      edgeName: read.edgeName,
      shapeStart: read.shapeStart,
      shapeLat: read.shapeLat,
      shapeLon: read.shapeLon,
      stations: read.stations,
    );
    return Router(graph).plan(const LatLng(30.000, 31.000), const LatLng(30.010, 31.010), TravelMode.car).steps;
  }

  test('a turn has the name on the sign to read, and the English one to hear', () {
    final turn = steps('شارع طلعت حرب', english: ['Talaat Harb Street'])[1];
    expect(turn.instruction, 'Turn left onto شارع طلعت حرب');
    expect(turn.spoken, 'Turn left onto Talaat Harb Street');
  });

  test('without an English name the sentence still ends where it should', () {
    final turn = steps('شارع طلعت حرب')[1];
    expect(turn.instruction, 'Turn left onto شارع طلعت حرب');
    expect(turn.spoken, 'Turn left');
  });

  test('where the alphabet is ours nothing changes', () {
    for (final step in steps('Second Street', english: ['Other Name'])) {
      expect(step.spoken, step.instruction);
    }
  });
}
