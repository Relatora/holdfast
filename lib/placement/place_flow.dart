/// Reporting a hazard. Usually that is two taps: Report, then what it is,
/// and it goes on the map where you are. The same panel puts a detonation,
/// an eruption or a tsunami anywhere on the map, and shows who it reaches
/// before it is reported.
///
/// It all happens on the map screen, on one draft report:
/// 1. "What do you see?": a tile for each kind (place_deck.dart).
/// 2. When the spot is known (report_start.dart) the report counts down and
///    goes by itself. Cancel stops it, and Adjust or moving the map turns to
///    the pin instead.
/// 3. The pin stands in the middle of the map you can see
///    ([PlacementPin]) while the map moves under it. The bar at the top
///    searches for an address ([PlacementBanner]; not for tsunamis, which
///    start out at sea).
/// 4. The ring round the pin is the wind (wind_ring.dart). It starts at the
///    forecast when there is one, and turns by hand when there isn't.
/// 5. The panel says who the cloud reaches by the hour on the dial, and
///    holds the rest of the report under "Details".
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../map/hazard_marker.dart';
import '../places/business_icon.dart';
import '../theme/holdfast_colors.dart';
import 'address_search.dart';

/// A kind of hazard on the reporting panel: the word on its tile, and what
/// it means.
typedef ReportKind = ({HazardType type, String short, String hint});

/// What people run into most, on the first screen of tiles.
const everydayKinds = <ReportKind>[
  (type: HazardType.roadBlocked, short: 'Road blocked', hint: 'A tree, a crash, a washout: nobody gets through'),
  (type: HazardType.fire, short: 'Fire', hint: 'A building or a wildfire: smoke downwind'),
  (type: HazardType.flood, short: 'Flood', hint: 'Water over the road or rising'),
  (type: HazardType.powerLines, short: 'Power lines', hint: 'Downed power lines: keep well away'),
  (type: HazardType.gasLeak, short: 'Gas leak', hint: 'Gas drifting downwind'),
  (type: HazardType.peopleHurt, short: 'People hurt', hint: 'Someone needs help here'),
  (type: HazardType.police, short: 'Police', hint: 'Police activity: best avoided'),
  (type: HazardType.chemicalSpill, short: 'Chemical', hint: 'Chemical leak: a toxic plume downwind'),
];

/// How many tiles the first screen has, beside the one for more.
const firstTiles = 8;

/// What drivers run into, on the first screen of tiles while driving or
/// cycling. The two that are hazards for everyone come first in the words
/// drivers use for them.
const drivingKinds = <ReportKind>[
  (type: HazardType.trafficJam, short: 'Traffic', hint: 'Slow or standing traffic'),
  (type: HazardType.police, short: 'Police', hint: 'Police at the roadside'),
  (type: HazardType.crash, short: 'Crash', hint: 'An accident that traffic can still pass'),
  (type: HazardType.roadObject, short: 'Object', hint: 'Something lying on the road, a pothole or an animal'),
  (type: HazardType.stoppedVehicle, short: 'Stopped car', hint: 'A vehicle standing on the road or beside it'),
  (type: HazardType.roadBlocked, short: 'Road closed', hint: 'Nobody gets through: routes will avoid it'),
  (type: HazardType.roadworks, short: 'Roadworks', hint: 'Workers, closed lanes or a new surface'),
  (type: HazardType.roadWeather, short: 'Bad weather', hint: 'Ice, snow, fog or heavy rain on the road'),
];

/// Every kind once, in the person's own [order] of names and in the usual
/// one after that.
List<ReportKind> reportKinds({required bool driving, List<String> order = const []}) {
  final usual = {for (final page in reportPages(driving: driving)) for (final kind in page) kind.type.name: kind};
  return {for (final name in order) ?usual[name], ...usual.values}.toList();
}

/// The screens of tiles, each one tap further than the last. Together they
/// always hold every kind once, whatever the person's own [order].
List<List<ReportKind>> reportPages({required bool driving, List<String> order = const []}) {
  if (order.isNotEmpty) {
    final kinds = reportKinds(driving: driving, order: order);
    return [kinds.sublist(0, firstTiles), kinds.sublist(firstTiles)];
  }
  if (!driving) {
    return [
      everydayKinds,
      [...otherKinds, for (final k in drivingKinds) if (k.type.isTraffic) k],
    ];
  }
  final shown = {for (final k in drivingKinds) k.type};
  return [
    drivingKinds,
    [for (final k in everydayKinds) if (!shown.contains(k.type)) k],
    otherKinds,
  ];
}

/// Every other kind, one tap further.
const otherKinds = <ReportKind>[
  (type: HazardType.noInternet, short: 'No internet', hint: 'No connection here. Sent as soon as there is one'),
  (type: HazardType.structuralCollapse, short: 'Collapse', hint: 'A building or bridge that fell, or may'),
  (type: HazardType.contaminatedWater, short: 'Bad water', hint: 'Contaminated water: don\'t drink it'),
  (type: HazardType.unrest, short: 'Unrest', hint: 'A crowd, looting or fighting'),
  (type: HazardType.earthquake, short: 'Earthquake', hint: 'Where you felt it, and how strongly'),
  (type: HazardType.radiation, short: 'Radiation', hint: 'A damaged plant or source, fallout downwind'),
  (type: HazardType.nuclearDetonation, short: 'Nuclear', hint: 'Nuclear detonation: blast, burn and fallout rings'),
  (type: HazardType.leadDust, short: 'Lead dust', hint: 'Explosives or lead detonation: lead dust downwind'),
  (type: HazardType.volcanicEruption, short: 'Eruption', hint: 'Volcanic eruption: danger zone and an ash plume'),
  (type: HazardType.volcanicAsh, short: 'Ash', hint: 'Volcanic ash falling, away from the volcano'),
  (type: HazardType.lava, short: 'Lava', hint: 'A lava flow'),
  (type: HazardType.tsunami, short: 'Tsunami', hint: 'Where the wave starts, and when it arrives'),
  (type: HazardType.emp, short: 'EMP', hint: 'An electromagnetic pulse: everything electronic stops at once'),
  (type: HazardType.other, short: 'Other', hint: 'Something else: say what in the details'),
];

/// Kinds that are always checked on the map before they go: they are
/// somewhere other than where you stand, or so grave that a slip of the
/// finger must not raise the alarm. The rest can go as soon as they are
/// picked.
bool needsPin(HazardType type) => switch (type) {
  HazardType.nuclearDetonation ||
  HazardType.radiation ||
  HazardType.leadDust ||
  HazardType.volcanicEruption ||
  HazardType.lava ||
  HazardType.tsunami ||
  HazardType.emp ||
  HazardType.other => true,
  _ => false,
};

/// Tsunamis are placed where the wave starts, out at sea, which no street
/// address describes.
bool placedByAddress(HazardType? type) => type != HazardType.tsunami;

/// What to do with the pin, said in the search bar's empty field.
String placementHint(HazardType? type) => switch (type) {
  HazardType.tsunami => 'Move the map to where the wave starts, out at sea',
  HazardType.volcanicEruption => 'Move the map to the vent, or type its name',
  HazardType.earthquake => 'Move the map to where you felt it, or type a place',
  _ => 'Move the map, or type a place',
};

/// The pin, with its point on the middle of the map you can see. It doesn't
/// move: the map moves under it, which works the same with a finger, a
/// mouse and the keyboard.
class PlacementPin extends StatelessWidget {
  const PlacementPin({super.key, required this.type});

  /// Null until it is chosen.
  final HazardType? type;

  static const width = 52.0, height = 78.0;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final night = colors.onField == HoldfastColors.night.onField;
    final head = night ? Colors.black : type?.color ?? colors.chrome;
    final mark = night
        ? colors.onField
        : type == null
        ? colors.onChrome
        : Colors.white;
    return IgnorePointer(
      child: Semantics(
        label: '${type?.label ?? 'Incident'} pin, at the middle of the map',
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              // The needle, with a light edge so it shows on any map.
              Positioned(
                top: 44,
                bottom: 0,
                child: Container(
                  width: 7,
                  decoration: BoxDecoration(
                    color: colors.map.ink,
                    border: Border.all(color: colors.map.halo, width: 1.5),
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(4)),
                  ),
                ),
              ),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: head,
                  shape: BoxShape.circle,
                  border: Border.all(color: mark, width: 3),
                  boxShadow: const [BoxShadow(blurRadius: 8, offset: Offset(0, 3), color: Color(0x66000000))],
                ),
                child: Icon(type?.icon ?? Icons.question_mark_rounded, color: mark, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The top of the screen while placing: an address search where one makes
/// sense, and Cancel.
class PlacementBanner extends StatefulWidget {
  const PlacementBanner({
    super.key,
    required this.type,
    required this.searchOffline,
    required this.searchOnline,
    required this.onResult,
    required this.onCancel,
    this.practice = false,
  });

  /// Null until it is chosen.
  final HazardType? type;

  /// Streets, crossings and places on the downloaded map; instant.
  final Future<List<AddressResult>> Function(String query) searchOffline;

  /// Full addresses through Photon, or null when offline mode is on.
  final Future<List<AddressResult>> Function(String query)? searchOnline;

  final ValueChanged<AddressResult> onResult;
  final VoidCallback onCancel;

  /// In a training drill, which only ever searches the map on this device.
  final bool practice;

  @override
  State<PlacementBanner> createState() => _PlacementBannerState();
}

class _PlacementBannerState extends State<PlacementBanner> {
  final _query = TextEditingController();
  List<AddressResult> _results = const [];
  bool _searchingOnline = false;
  String? _message;
  Timer? _debounce;
  int _generation = 0; // ignores answers to queries that were since changed

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () => _searchOffline(text));
  }

  Future<void> _searchOffline(String text) async {
    final generation = ++_generation;
    final query = text.trim();
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _message = null;
      });
      return;
    }
    final results = await widget.searchOffline(query);
    if (!mounted || generation != _generation) return;
    setState(() {
      _results = results;
      _message = results.isEmpty
          ? switch (widget.searchOnline) {
              _ when widget.practice => 'Nothing on your map by that name. Drills search only the map on this device.',
              null => 'Nothing on your map by that name. Offline mode is on, so full addresses aren\'t searched.',
              _ => 'Nothing on your map by that name. Press Enter to search full addresses online.',
            }
          : null;
    });
  }

  /// Enter: the map's matches plus, with a connection, full addresses.
  Future<void> _submit(String text) async {
    final query = text.trim();
    final online = widget.searchOnline;
    if (query.length < 2) return;
    await _searchOffline(query);
    if (online == null || !mounted) return;
    final generation = _generation;
    setState(() => _searchingOnline = true);
    List<AddressResult> found;
    var failed = false;
    try {
      found = await online(query);
    } catch (_) {
      found = const [];
      failed = true;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _searchingOnline = false;
      // The same door once: as it is on this map, unless that is only about
      // where it must be.
      final here = [
        for (final r in _results)
          if (!r.isEstimate || !found.any((o) => sameDoor(o, r))) r,
      ];
      _results = [
        ...here,
        for (final r in found)
          if (!here.any((h) => sameDoor(h, r))) r,
      ];
      _message = failed
          ? 'Full addresses could not be looked up. Press Enter to try again, or move the map to place the pin.'
          : _results.isEmpty
          ? 'No address found. Move the map to place the pin instead.'
          : null;
    });
  }

  void _pick(AddressResult result) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _results = const [];
      _query.text = result.title;
    });
    widget.onResult(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = HoldfastColors.of(context);
    final ink = colors.onChrome;
    final quiet = ink.withValues(alpha: 0.78);
    final hint = placementHint(widget.type);
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      color: colors.chrome,
      clipBehavior: Clip.antiAlias,
      child: ListTileTheme.merge(
        textColor: ink,
        iconColor: ink,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  Icon(placedByAddress(widget.type) ? Icons.search_rounded : Icons.waves_rounded, color: ink),
                  const SizedBox(width: 12),
                  Expanded(
                    child: placedByAddress(widget.type)
                        ? TextField(
                            controller: _query,
                            onChanged: _onChanged,
                            onSubmitted: _submit,
                            textInputAction: TextInputAction.search,
                            style: TextStyle(color: ink, fontSize: 17),
                            cursorColor: ink,
                            decoration: InputDecoration(
                              hintText: hint,
                              hintStyle: TextStyle(color: quiet, fontSize: 17),
                              hintMaxLines: 2,
                              border: InputBorder.none,
                            ),
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(hint, style: TextStyle(color: ink, fontSize: 16, height: 1.2)),
                          ),
                  ),
                  if (_searchingOnline)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: ink),
                      ),
                    ),
                  TextButton(
                    onPressed: widget.onCancel,
                    style: TextButton.styleFrom(foregroundColor: ink, minimumSize: const Size(64, 52)),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
            if (placedByAddress(widget.type)) ...[
              if (_message case final message?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: ink)),
                ),
              if (_results.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    children: [
                      for (final r in _results)
                        ListTile(
                          leading: Icon(switch (r.source) {
                            AddressSource.street => Icons.add_road_rounded,
                            AddressSource.crossing => Icons.alt_route_rounded,
                            AddressSource.place => Icons.place_rounded,
                            AddressSource.business => businessIcon(r.kind ?? ''),
                            AddressSource.door => Icons.location_on_rounded,
                            AddressSource.online => Icons.public_rounded,
                          }),
                          title: Text(r.title),
                          subtitle: Text(r.subtitle, style: TextStyle(color: quiet)),
                          onTap: () => _pick(r),
                        ),
                    ],
                  ),
                ),
              if (widget.searchOnline != null && _results.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Text(
                    'Press Enter to also search full addresses online (photon.komoot.io).',
                    style: theme.textTheme.bodySmall?.copyWith(color: quiet),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
