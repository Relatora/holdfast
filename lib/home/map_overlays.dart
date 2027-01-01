/// The small floating widgets layered over the map.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../calendar/calendar_trips.dart';
import '../calendar/calendar_view.dart';
import '../credits/ripe_credit.dart';
import '../favorites/favorites_store.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../places/place_finder.dart';
import '../placement/typed_address.dart';
import '../places/recent_list.dart';
import '../places/saved_places.dart';
import '../placement/address_search.dart';
import '../platform/pointer.dart';
import '../theme/motion.dart';
import '../coach/coach_target.dart';
import '../favorites/star_button.dart';
import '../hazards/hazard_repository.dart';
import '../parking/parked_car.dart';
import '../parking/parked_car_view.dart';
import '../pois/opening_hours.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../regions/region.dart';
import '../routing/trip_stops.dart';
import '../theme/holdfast_colors.dart';
import '../theme/night_filter.dart';

/// Search over the active region's supply locations, fully offline.
///
/// With nothing typed, the search view shows the person's favourites:
/// saved searches as chips (tap to rerun) and starred places (tap to fly
/// there). While typing, the first row saves the query and every result
/// carries a star.
class PlaceSearchBar extends StatelessWidget {
  const PlaceSearchBar({super.key, required this.index, required this.onSelected, required this.menu, this.controller, this.acrossBorder, this.near, this.ground, this.onSaved, this.onRecent, this.onAddress, this.onSetPlace, this.parked, this.onParked, this.calendar, this.onAppointment});

  /// Where to look for streets and addresses, and what to do with one, or
  /// with a saved place. Without them the search is over the map's places.
  final SearchGround Function()? ground;
  final ValueChanged<SavedPlace>? onSaved;

  /// Going again to somewhere from lately. Without it they aren't offered.
  final ValueChanged<TripStop>? onRecent;
  final ValueChanged<AddressResult>? onAddress;

  /// Says where home or work is.
  final ValueChanged<PlaceKind>? onSetPlace;

  /// Where the car is. [onParked] opens that, or with false saves the spot
  /// where you are.
  final ParkedCar? parked;
  final ValueChanged<bool>? onParked;

  /// What is next in the calendar, and to go there.
  final CalendarTrips? calendar;
  final ValueChanged<AppointmentTrip>? onAppointment;

  /// Which of these are across a border from you, to say so.
  final Future<Set<Poi>> Function(List<Poi>)? acrossBorder;

  /// Where to list the closest matches from.
  final LatLng Function()? near;

  final PoiIndex index;

  /// Lets the map screen open the search from a keyboard shortcut.
  final SearchController? controller;
  final ValueChanged<Poi> onSelected;

  /// The menu button at the end of the bar.
  final Widget menu;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    return SearchAnchor(
      searchController: controller,
      builder: (context, controller) => SearchBar(
        controller: controller,
        hintText: index.isEmpty ? '${kIsWeb ? 'Choose' : 'Download'} a map to search' : 'Search an address, coffee, pharmacy…',
        leading: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Icon(Icons.search_rounded, color: colors.onChrome),
        ),
        constraints: const BoxConstraints(minHeight: 52),
        padding: const WidgetStatePropertyAll(EdgeInsets.only(left: 8)),
        backgroundColor: WidgetStatePropertyAll(colors.chrome),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 17, color: colors.onChrome)),
        hintStyle: WidgetStatePropertyAll(TextStyle(fontSize: 17, color: colors.onChrome.withValues(alpha: 0.75))),
        elevation: const WidgetStatePropertyAll(2),
        // The page it opens has a keyboard of its own. The bar gets the focus
        // back whenever a sheet over the map closes, and on a phone would
        // raise one over the directions.
        keyboardType: isDesktop ? null : TextInputType.none,
        onTap: controller.openView,
        onChanged: (_) => controller.openView(),
        trailing: [menu],
      ),
      suggestionsBuilder: (context, controller) async {
        void select(Poi poi) {
          controller.closeView(poi.title);
          // Closing the search view leaves the bar focused, and the keyboard
          // would cover the place sheet and the directions panel.
          FocusManager.instance.primaryFocus?.unfocus();
          onSelected(poi);
        }

        // For what isn't a place on the map: the search closes, and the box
        // is empty for the next one.
        void leave(VoidCallback then) {
          controller.closeView('');
          FocusManager.instance.primaryFocus?.unfocus();
          then();
        }

        final query = oneLine(controller.text);
        if (query.isEmpty) {
          return [
            if (onRecent case final onRecent?)
              RecentPlacesList(
                near: ground?.call().near ?? near?.call(),
                onSelected: (place) => leave(() => onRecent(place)),
              ),
            if ((calendar, onAppointment) case (final calendar?, final onAppointment?))
              NextAppointments(calendar: calendar, onOpen: (trip) => leave(() => onAppointment(trip))),
            if (onSaved case final onSaved?)
              SavedPlacesList(
                onSelected: (place) => leave(() => onSaved(place)),
                onSet: onSetPlace == null ? null : (kind) => leave(() => onSetPlace!(kind)),
              ),
            if ((parked, onParked) case (final car?, final onParked?))
              ParkedCarTile(
                car: car,
                from: near?.call(),
                onOpen: () => leave(() => onParked(true)),
                onPark: () => leave(() => onParked(false)),
              ),
            _FavoritesView(index: index, controller: controller, onSelected: select),
          ];
        }
        final here = near?.call(), from = ground?.call().near ?? here;
        final matches = index.search(query, near: here, limit: 90);
        final across = matches.isEmpty ? const <Poi>{} : await acrossBorder?.call(matches) ?? const <Poi>{};
        if (!context.mounted) return const [];
        Widget tile(Poi poi, {bool isAcross = false}) => ListTile(
          leading: Icon(poi.icon, color: nightSafe(context, poi.category.color)),
          title: Text(poi.title),
          subtitle: Text(
            [
              ?poi.english,
              if (from != null)
                formatDistance(distanceMeters(from.latitude, from.longitude, poi.latitude, poi.longitude)),
              poi.kind,
              ?poi.address,
              ?openNow(
                poi.hours,
                longitude: poi.longitude,
                now: DateTime.now(),
                clock: (t) => formatClock(context, t),
              ),
              if (isAcross || across.contains(poi)) 'across the border',
            ].join(' · '),
          ),
          trailing: StarButton(poi: poi),
          onTap: () => select(poi),
        );
        return [
          _SaveSearchTile(query: query),
          if ((ground?.call(), onSaved, onAddress) case (final ground?, final onSaved?, final onAddress?))
            AddressMatches(
              query: query,
              ground: ground,
              places: matches,
              placeTile: tile,
              onSaved: (place) => leave(() => onSaved(place)),
              onAddress: (hit) => leave(() => onAddress(hit)),
              onRecent: onRecent == null ? null : (place) => leave(() => onRecent!(place)),
            )
          else if (matches.isEmpty)
            const ListTile(leading: Icon(Icons.search_off_rounded), title: Text('No places match in this map'))
          else
            for (final poi in matches) tile(poi),
        ];
      },
    );
  }
}

/// "Save this search" / "Search saved": the first row while typing.
class _SaveSearchTile extends StatelessWidget {
  const _SaveSearchTile({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final store = context.read<FavoritesStore>();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final saved = store.isSaved(query);
        return ListTile(
          leading: Icon(
            saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
            color: saved ? scheme.primary : null,
          ),
          title: Text(saved ? 'Search saved' : 'Save this search'),
          subtitle: Text('“$query”'),
          trailing: saved ? const Text('Tap to remove') : null,
          onTap: () => saved ? store.removeSearch(query) : store.saveSearch(query),
        );
      },
    );
  }
}

/// The empty-query view: saved searches, then starred places.
///
/// One widget listening to the store, rather than a list of suggestions,
/// because the search view does not rebuild suggestions when favourites
/// change, only when the text does.
class _FavoritesView extends StatelessWidget {
  const _FavoritesView({required this.index, required this.controller, required this.onSelected});

  final PoiIndex index;
  final SearchController controller;
  final ValueChanged<Poi> onSelected;

  void _rerun(String query) {
    // Setting the value (not just the text) puts the cursor at the end, so
    // the person can keep typing to narrow the search.
    controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<FavoritesStore>();
    final theme = Theme.of(context);
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
    );

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final searches = store.searches;
        final places = store.places;
        if (searches.isEmpty && places.isEmpty) {
          return const ListTile(
            leading: Icon(Icons.star_outline_rounded),
            title: Text('No favourites yet'),
            subtitle: Text(
              'Star a place, save a search, or press and hold a friend\'s house on the map to give it a name. '
              'They will be waiting here, offline.',
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (searches.isNotEmpty) ...[
              header('Saved searches'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final query in searches)
                      InputChip(
                        avatar: const Icon(Icons.bookmark_rounded, size: 18),
                        label: Text(query),
                        onPressed: () => _rerun(query),
                        onDeleted: () => store.removeSearch(query),
                        deleteButtonTooltipMessage: 'Remove saved search',
                      ),
                  ],
                ),
              ),
            ],
            if (places.isNotEmpty) ...[
              header('Starred places'),
              for (final saved in places)
                // Prefer the live copy so a refreshed pack's data wins; fall
                // back to the snapshot when this map doesn't have the place.
                _StarredPlaceTile(saved: saved, live: index.byId(saved.id), onSelected: onSelected),
            ],
          ],
        );
      },
    );
  }
}

class _StarredPlaceTile extends StatelessWidget {
  const _StarredPlaceTile({required this.saved, required this.live, required this.onSelected});

  final Poi saved;
  final Poi? live;
  final ValueChanged<Poi> onSelected;

  @override
  Widget build(BuildContext context) {
    final poi = live ?? saved;
    return ListTile(
      leading: Icon(poi.icon, color: nightSafe(context, poi.category.color)),
      title: Text(poi.title),
      subtitle: Text([?poi.english, poi.kind, if (live == null) 'not in this map' else ?poi.address].join(' · ')),
      trailing: StarButton(poi: poi),
      onTap: () => onSelected(poi),
    );
  }
}

/// Zoom in and out, stacked in one pill so they read as a pair.
class ZoomButtons extends StatelessWidget {
  const ZoomButtons({super.key, required this.onZoomIn, required this.onZoomOut});

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    return Material(
      color: colors.chrome,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Zoom in',
            onPressed: onZoomIn,
            color: colors.onChrome,
            icon: const Icon(Icons.add_rounded),
          ),
          SizedBox(width: 24, child: Divider(height: 1, color: colors.onChrome.withValues(alpha: 0.25))),
          IconButton(
            tooltip: 'Zoom out',
            onPressed: onZoomOut,
            color: colors.onChrome,
            icon: const Icon(Icons.remove_rounded),
          ),
        ],
      ),
    );
  }
}

/// "Go to my location". Shows a spinner while looking, and a filled icon
/// once the device has been found.
class MyLocationButton extends StatelessWidget {
  const MyLocationButton({super.key, required this.busy, required this.located, required this.onPressed});

  final bool busy;
  final bool located;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    return CoachTarget('locate', child: FloatingActionButton(
      heroTag: 'myLocation',
      elevation: 2,
      backgroundColor: colors.chrome,
      foregroundColor: colors.onChrome,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      tooltip: busy ? 'Finding your location' : 'Go to my location',
      onPressed: busy ? null : onPressed,
      child: busy
          ? Builder(
              builder: (context) => SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: IconTheme.of(context).color),
              ),
            )
          : Icon(located ? Icons.my_location_rounded : Icons.location_searching_rounded),
    ));
  }
}

/// A small ring on the spot the panel is talking about, when it isn't about
/// you.
class SpotRing extends StatelessWidget {
  const SpotRing({super.key, required this.color, required this.halo});

  static const size = 26.0;
  final Color color, halo;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: halo, width: 6, strokeAlign: BorderSide.strokeAlignCenter),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 2.5, strokeAlign: BorderSide.strokeAlignOutside),
        ),
        child: Center(
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
      ),
    ),
  );
}

/// What the menu says about the map: the map on screen, whether
/// it is saved offline or streamed, and waiting updates, which lead
/// because long names are cut off at the end. An update names the map
/// that has it, which may not be the one on screen.
(IconData, String) regionStatus({
  required Region? region,
  required bool offline,
  List<Region> updates = const [],
  bool streaming = false,
  Region? centerRegion,
}) {
  final r = region;
  if (r == null && streaming && updates.isEmpty) return (Icons.cloud_outlined, 'Streaming: no map saved offline yet');
  if (r == null) return (Icons.map_outlined, 'No map yet');
  return switch (updates) {
    [final only] => (Icons.update_rounded, 'Map update ready: ${only.name}'),
    [_, _, ...] => (Icons.update_rounded, '${updates.length} map updates ready'),
    _ when streaming => switch (centerRegion) {
      final here? => (Icons.offline_pin_rounded, 'Offline map: ${here.name}'),
      null => (Icons.cloud_outlined, 'Streaming: not saved offline'),
    },
    _ when offline => (Icons.offline_pin_rounded, 'Offline map: ${r.name}'),
    _ => (Icons.public_rounded, 'Streaming: ${r.name}'),
  };
}

/// How report syncing is going: an icon, a colour and the words for it.
/// [waiting] is how many reports made here nobody else has yet.
(IconData, String, Color?) syncStatus(SyncStatus status, ColorScheme scheme, {int waiting = 0}) => switch (status) {
  SyncStatus.offline when waiting > 0 => (
    Icons.cloud_off_rounded,
    'No connection: ${_reports(waiting)} on this device, and will go out by ${waiting == 1 ? 'itself' : 'themselves'}',
    scheme.error,
  ),
  SyncStatus.paused when waiting > 0 => (
    Icons.airplanemode_active_rounded,
    'Offline mode: ${_reports(waiting)} on this device',
    null,
  ),
  SyncStatus.idle => (Icons.cloud_queue_rounded, 'Reports not synced yet', null),
  SyncStatus.syncing => (Icons.sync_rounded, 'Syncing reports', scheme.primary),
  SyncStatus.synced => (Icons.cloud_done_rounded, 'Reports synced', scheme.primary),
  SyncStatus.offline => (Icons.cloud_off_rounded, 'No connection: reports will sync later', scheme.error),
  // Chosen, not a fault: no alarming colour.
  SyncStatus.paused => (Icons.airplanemode_active_rounded, 'Offline mode: reports wait on this device', null),
};

String _reports(int n) => n == 1 ? '1 report waits' : '$n reports wait';

/// OpenStreetMap's licence requires attribution on the map. It is spelled
/// out when the map opens, then folds to a small "©" that still opens it,
/// as OpenStreetMap's guidelines allow, so that it covers no map.
class AttributionChip extends StatefulWidget {
  const AttributionChip({super.key});

  static const readFor = Duration(seconds: 6);

  @override
  State<AttributionChip> createState() => _AttributionChipState();
}

class _AttributionChipState extends State<AttributionChip> {
  /// Read once; it doesn't unfold every time a panel closes.
  static bool _read = false;
  Timer? _fold;

  @override
  void initState() {
    super.initState();
    if (!_read) _fold = Timer(AttributionChip.readFor, () => setState(() => _read = true));
  }

  @override
  void dispose() {
    _fold?.cancel();
    super.dispose();
  }

  /// Without motion it is short at once: an animation of no length at all
  /// changes sizes while they are being worked out.
  Widget _shrinking(BuildContext context, Widget words) => Motion.enabledNow(context)
      ? AnimatedSize(
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOutCubic,
          alignment: Alignment.centerLeft,
          child: words,
        )
      : words;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = Text(
      _read ? '©' : '© OpenStreetMap · Protomaps',
      semanticsLabel: 'Map data by OpenStreetMap and Protomaps',
      style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
    );
    return Material(
      color: theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.8),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Map data'),
            content: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    'Map data © OpenStreetMap contributors, available under the Open '
                    'Database License (ODbL 1.0) at openstreetmap.org/copyright.\n\n'
                    'Basemap tiles by Protomaps (protomaps.com).\n\n'
                    'Cell-tower positions, for finding you when GPS can\'t: OpenCelliD '
                    '(opencellid.org), CC BY-SA 4.0.\n\n'
                    'Online address search: Photon by Komoot (photon.komoot.io), built on '
                    'OpenStreetMap data.\n\n'
                    'Weather and air quality: Open-Meteo (open-meteo.com), CC BY 4.0; air quality from '
                    'Copernicus Atmosphere Monitoring Service data.\n\n'
                    'Wildfires: Canadian Wildland Fire Information System, Natural Resources Canada (Open '
                    'Government Licence - Canada), and the US National Interagency Fire Center. Earthquakes: US '
                    'Geological Survey, which also rates American volcanoes. Solar storms: NOAA Space Weather Prediction Center. Storms, floods, '
                    'droughts and large fires of the world: GDACS (gdacs.org), of the United Nations and the '
                    'European Commission. Volcanic ash: the world\'s ash advisory centres, through the US Aviation '
                    'Weather Center. Eruptions that have gone on for months or years: Global Volcanism Program, '
                    'Smithsonian Institution (volcano.si.edu). Icebergs: U.S. National Ice Center (usicecenter.gov). '
                    'Sea ice: Fetterer, F. et al. (2025), Sea Ice Index (G02135, Version 4), National Snow and Ice '
                    'Data Center (doi.org/10.7265/a98x-0f50). Severe weather: the US National Weather Service, Environment and Climate Change '
                    'Canada, and for other countries their own weather services, through the Severe Weather Information '
                    'Centre of the World Meteorological Organization (severeweather.wmo.int). Emergency alerts in '
                    'Canada: its federal, provincial and territorial authorities, through the NAAD System of Pelmorex '
                    '(alerts.pelmorex.com).\n\n'
                    'Roadworks and closed roads: DriveBC (contains information licensed under the Open Government '
                    'Licence - British Columbia) and the transportation departments of Indiana, Kansas, '
                    'Minnesota, Missouri, South Dakota and Wisconsin.\n\n'
                    'Hills and heights: Terrain Tiles by Mapzen, with data from the U.S. Geological Survey '
                    '(3DEP, SRTM, GMTED2010), NOAA (ETOPO1) and the Open Government Licence - Canada; ArcticDEM '
                    '(DigitalGlobe, Inc., funded under National Science Foundation awards 1043681, 1559691 and '
                    '1542736); EU-DEM, produced using Copernicus data and information funded by the European Union; '
                    'offene Daten Österreichs; Kartverket; INEGI, Continental relief, 2016; © Commonwealth of '
                    'Australia (Geoscience Australia) 2017; Crown copyright © Land Information New Zealand 2011; '
                    'and © Environment Agency 2015.\n\n'
                    'Hazard reports come from Holdfast users and may be wrong or out of '
                    'date. Always follow instructions from local authorities.',
                ),
                SizedBox(height: 20),
                Text('Internet outages:'),
                SizedBox(height: 8),
                RipeCredit(),
              ],
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: _read ? 7 : 9, vertical: 3),
          child: _shrinking(context, words),
        ),
      ),
    );
  }
}
