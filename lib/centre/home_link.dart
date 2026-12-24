/// What passes between the command centre and the map screen under it.
///
/// The map screen stays the app it is on a phone. The centre can ask it to
/// do one of the things it does, and learns what it says about where you
/// are; it asks the centre to bring it to the front.
library;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../outlook/outlook_text.dart';
import 'world_event.dart';

/// What the map screen can be asked for.
enum HomeAction {
  report,
  nearest,
  wayOut,

  /// The search for places, which is where directions begin.
  directions,
  hazards,
  weather,
  layers,
  myPlace,
  myMaps,
  maps,
  training,
  settings,
}

/// The map screen, as the centre sees it.
abstract interface class HomeSide {
  void act(HomeAction action);

  /// Shows somewhere in the world, and keeps in mind where the map was.
  void flyTo(LatLng at, double zoom);

  /// Back to where the map was before [flyTo]. False, and it stays, while a
  /// report, a route or a trip is open there.
  bool comeHome();

  /// Opens the search for places with [text] in it.
  void searchFor(String text);

  /// Takes the keyboard, for its own shortcuts.
  void takeKeys();

  /// Looks again whether there is something to warn about.
  void look();
}

/// What the map screen says about where you are.
@immutable
class NearYou {
  const NearYou({required this.at, required this.here, required this.says, required this.hasMap});
  final LatLng at;

  /// It is where you are, and not only what the map shows.
  final bool here;
  final Statement says;
  final bool hasMap;

  @override
  bool operator ==(Object other) =>
      other is NearYou &&
      other.at == at &&
      other.here == here &&
      other.hasMap == hasMap &&
      other.says.headline == says.headline &&
      other.says.detail == says.detail &&
      other.says.state == says.state;

  @override
  int get hashCode => Object.hash(at, here, hasMap, says.headline, says.detail, says.state);
}

class HomeLink {
  HomeLink({required this.onComeForward, required this.onWorld, required this.onEvent});

  /// Brings the map screen to the front.
  final VoidCallback onComeForward;

  /// Further out than the map goes was asked for: this is where the globe
  /// takes over again, over the same place.
  final ValueChanged<LatLng> onWorld;

  /// One of the world's events was clicked on the map.
  final ValueChanged<WorldEvent> onEvent;

  /// Set while there is one.
  HomeSide? side;

  /// The world is in front of the map screen, which can't be seen.
  bool get covered => _covered;
  bool _covered = false;
  set covered(bool value) {
    if (value == _covered) return;
    _covered = value;
    // What waited for it to be seen.
    if (!value) side?.look();
  }

  final near = ValueNotifier<NearYou?>(null);

  /// The map shows somewhere the globe sent it, and not the person's own area.
  final away = ValueNotifier(false);

  void comeForward() {
    if (_covered) onComeForward();
  }

  void dispose() {
    near.dispose();
    away.dispose();
  }
}
