/// What a map saved long ago doesn't know, and how to get it.
///
/// Without a word about it, a drive on such a map looks like one with no
/// traffic lights and nowhere to park.
library;

import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../regions/region.dart';
import '../regions/region_store.dart';

/// Whether a newer map can be had now.
enum NewerMap {
  waiting,
  coming,

  /// Offline mode is on, so nobody asks for one.
  offline,

  /// The map server doesn't answer, so nobody knows of one.
  unreachable,

  /// There is none: the server's own map knows no more than this one.
  none;

  static NewerMap of(RegionStore maps, Region map) => switch (maps) {
    _ when maps.stateOf(map).phase == RegionPhase.updating => coming,
    RegionStore(offlineMode: true) => offline,
    RegionStore(serverReachable: false) => unreachable,
    _ when maps.updateAvailable(map) => waiting,
    _ => none,
  };
}

class OldMap {
  const OldMap({this.parking = false, this.signs = false, this.hotels = false, required this.newer});

  /// Since when the map server puts traffic lights, stop signs and railway
  /// crossings on its maps. One made later that has none is of a place that has
  /// none, as far as anybody has mapped it.
  static final _signsSince = DateTime.utc(2026, 12, 25, 12);

  /// Whether a map without any of those signs, [built] then, is too old to
  /// have them.
  static bool predatesSigns(DateTime? built) => built != null && built.isBefore(_signsSince);

  /// It knows no parking, or no traffic lights, stop signs and railway
  /// crossings. That is not the same as there being none.
  final bool parking, signs;

  /// It knows no hotels.
  final bool hotels;
  final NewerMap newer;

  /// What to say of it; null when there is nothing to say. [parking] can be
  /// left out, for when some was found on another map.
  String? says({bool parking = true}) {
    final what = [
      if (parking && this.parking) 'parking',
      if (hotels) 'hotels',
      // Where the newest map has no lights either, there may well be none.
      if (signs && newer != NewerMap.none) 'traffic lights and stop signs',
    ];
    if (what.isEmpty) return null;
    final lacks = 'This map is too old to show ${what.join(', ')}.';
    return switch (newer) {
      NewerMap.waiting || NewerMap.none => lacks,
      NewerMap.coming => '$lacks The new one is on its way.',
      NewerMap.offline => '$lacks Turn off offline mode to update it.',
      NewerMap.unreachable => '$lacks The map server can\'t be reached to update it.',
    };
  }
}

/// [OldMap.says], and the way to My maps when there is an update.
class OldMapNote extends StatelessWidget {
  const OldMapNote(this.text, {super.key, this.onUpdate, this.icon = Icons.traffic_rounded});
  final String text;
  final IconData icon;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) => DeckNote(
    icon: icon,
    text: text,
    action: onUpdate == null ? null : 'Update it',
    onAction: onUpdate,
  );
}
