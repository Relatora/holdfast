/// Finding somewhere to go: saved places, places on the map, businesses,
/// streets, and with a connection anything anywhere.
library;

import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../favorites/favorites_store.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../placement/address_finder.dart';
import '../placement/address_search.dart';
import '../placement/business_book.dart';
import '../placement/typed_address.dart';
import '../pois/opening_hours.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../regions/region.dart';
import '../routing/trip_stops.dart';
import '../theme/night_filter.dart';
import 'business_icon.dart';
import 'recent_list.dart';
import 'recent_places.dart';
import 'saved_places.dart';

/// What a search counts distances from.
enum SearchFrom {
  you(null),
  home('Your location isn’t known, so distances are from home.'),
  map('Your location isn’t known, so distances are from the middle of the map. Set Home to use that instead.');

  const SearchFrom(this.note);

  /// Said under the results when it isn't you.
  final String? note;
}

/// Where a search looks, besides the places on the map.
class SearchGround {
  const SearchGround({
    required this.finder,
    required this.near,
    required this.map,
    this.online = true,
    this.from = SearchFrom.you,
  });

  final AddressFinder finder;

  /// The closest to here come first.
  final LatLng near;
  final SearchFrom from;

  String distanceTo(LatLng at) =>
      formatDistance(distanceMeters(near.latitude, near.longitude, at.latitude, at.longitude));

  /// The map on the device to look for streets in.
  final Region? map;

  /// False in a drill, which sends nothing anywhere.
  final bool online;

  bool get canGoOnline => online && finder.online;
}

/// All that [query] can mean, as rows: the [places] a search has found by
/// itself, the businesses among them, then saved places, addresses and streets.
class AddressMatches extends StatefulWidget {
  const AddressMatches({
    super.key,
    required this.query,
    required this.ground,
    required this.onSaved,
    required this.onAddress,
    this.onRecent,
    this.places = const [],
    this.placeTile,
  });

  final String query;
  final SearchGround ground;
  final ValueChanged<SavedPlace> onSaved;
  final ValueChanged<AddressResult> onAddress;

  /// Without it, where you went lately isn't offered.
  final ValueChanged<TripStop>? onRecent;

  /// What the map's own list of places has, and how to show one of them.
  final List<Poi> places;
  final Widget Function(Poi, {required bool isAcross})? placeTile;

  @override
  State<AddressMatches> createState() => _AddressMatchesState();
}

class _AddressMatchesState extends State<AddressMatches> {
  List<AddressResult> _streets = const [], _addresses = const [], _businesses = const [];

  /// Which of the places are across a border, and go last. What was found out
  /// for the last few letters stays, or the list would jump at every one.
  final _across = <Poi>{};

  /// The words [_businesses] are for. Those of a letter ago stay until the new
  /// ones are there, or the list would jump twice at every letter.
  String _businessesFor = '';

  /// This map can't know any.
  bool _noBusinesses = false;

  /// The words [_addresses] are for; null before they have been asked for.
  String? _askedFor;
  bool _asking = false, _looking = false, _failed = false;
  Timer? _soon, _later;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(AddressMatches old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _look();
  }

  @override
  void dispose() {
    _soon?.cancel();
    _later?.cancel();
    super.dispose();
  }

  /// Whether the map or the saved places have what was typed. A street with
  /// the name of a shop isn't the shop, and one across a border isn't the one
  /// to go to.
  bool _isKnownHere(List<AddressResult> streets, List<AddressResult> businesses) =>
      widget.places.any((poi) => !_across.contains(poi)) ||
      businesses.any((hit) => !hit.isAcross) ||
      streets.any((hit) => !hit.isAcross && hit.source != AddressSource.street || soundsLikeStreet(widget.query)) ||
      (context.read<SavedPlaces?>()?.matching(widget.query).isNotEmpty ?? false);

  void _look() {
    _soon?.cancel();
    _later?.cancel();
    _later = null;
    _looking = widget.query.length >= 2;
    if (!_looking) return;
    // Between two letters there is no use in starting.
    _soon = Timer(const Duration(milliseconds: 180), () async {
      final query = widget.query;
      final SearchGround(:finder, :near, :map) = widget.ground;
      final (streets, businesses, none, across) = await (
        finder.streets(query, near: near, map: map),
        finder.businesses(query, near: near, map: map),
        finder.lacksBusinesses(map),
        finder.placesAcross(widget.places, near),
      ).wait;
      if (!mounted || query != widget.query) return;
      setState(() {
        _streets = streets;
        _businesses = businesses;
        _businessesFor = query;
        _noBusinesses = none;
        _across.addAll(across);
        _looking = false;
      });
      if (_isKnownHere(streets, businesses) || !widget.ground.canGoOnline || query.trim().length < 3) return;
      // Nothing by that name on this device: then it is somewhere else, and
      // nobody should have to say so. After a pause, as every letter counts.
      _later ??= Timer(const Duration(milliseconds: 700), _goOnline);
    });
    // A whole address can only be meant one way: no need to ask for it.
    if (widget.ground.canGoOnline && AddressFinder.looksLikeAddress(widget.query)) {
      _later = Timer(const Duration(milliseconds: 900), _goOnline);
    }
  }

  /// Nobody reads further than this.
  static const _most = 50;

  Future<void> _goOnline() async {
    _later?.cancel();
    final query = widget.query;
    if (_asking && _askedFor == query) return;
    setState(() {
      _asking = true;
      _askedFor = query;
      _failed = false;
      _addresses = const [];
    });
    List<AddressResult>? found;
    try {
      found = await widget.ground.finder.addresses(query, near: widget.ground.near);
    } on Exception {
      found = null;
    }
    if (!mounted || query != widget.query) return;
    setState(() {
      _asking = false;
      _failed = found == null;
      _addresses = found ?? const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final saved = context.read<SavedPlaces?>()?.matching(widget.query) ?? const <SavedPlace>[];
    final asked = _askedFor == widget.query;
    final recent = widget.onRecent == null
        ? const <TripStop>[]
        : context.watch<RecentPlaces?>()?.matching(widget.query) ?? const <TripStop>[];
    // Doors the map knows, in one list with those found online.
    final addresses = asked && _addresses.isNotEmpty
        ? [
            for (final hit in withKnownDoors(widget.query, _addresses, _streets, near: widget.ground.near))
              if (!_businesses.any((b) => _isSame(b, hit)) && !widget.places.any((p) => _isPoi(p, hit)) && !_isRecent(recent, hit)) hit,
          ]
        : [for (final hit in _streets) if (hit.source == AddressSource.door && !_isRecent(recent, hit)) hit];
    final streets = [for (final hit in _streets) if (hit.source != AddressSource.door) hit];
    final online = widget.ground.canGoOnline;
    final number = TypedAddress(widget.query).number;
    // The street is known, but not which of its houses this is.
    final noSuchNumber = number != null && !addresses.any((hit) => hit.hasNumber(number)) &&
        [...addresses, ...streets].any((hit) => hit.isStreet);
    // Found online a street says which town it is in, so that one is shown.
    String called(AddressResult hit) => normalizeWords(hit.title).join(' ');
    bool isOnline(AddressResult street) => asked && _addresses.any((hit) =>
        hit.isStreet && called(hit) == called(street) && const Distance().distance(hit.point, street.point) < 20000);
    // Still the words of a moment ago, but only if they are the start of these.
    final businesses = widget.query.startsWith(_businessesFor) ? [for (final hit in _businesses) if (!_isRecent(recent, hit)) hit] : const <AddressResult>[];
    final places = withBusinesses(widget.query, widget.places, businesses, near: widget.ground.near, across: _across);
    // What is across a border goes under all that isn't, found online too.
    final own = [for (final place in places) if (!isPlaceAcross(place, _across)) place].take(_most);
    final others = [for (final place in places) if (isPlaceAcross(place, _across)) place].take(_most - own.length);
    // The first few, and the rest under what else there is: of a chain there
    // can be more than anybody wants to scroll past.
    final above = soundsLikeStreet(widget.query) && streets.isNotEmpty ? 0 : 8;
    Widget row(FoundPlace place) => switch (place) {
      (:final poi?, business: _, meters: _) => widget.placeTile?.call(poi, isAcross: _across.contains(poi)) ?? const SizedBox.shrink(),
      (poi: _, :final business?, meters: _) => _tile(business),
      _ => const SizedBox.shrink(),
    };
    final nothing = recent.isEmpty && places.isEmpty && saved.isEmpty && _streets.isEmpty && !_looking && (!asked || _addresses.isEmpty);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onRecent case final onRecent?)
          RecentPlacesList(query: widget.query, near: widget.ground.near, onSelected: onRecent),
        ...own.take(above).map(row),
        for (final place in saved)
          ListTile(
            leading: Icon(place.kind.icon),
            title: Text(place.name),
            subtitle: place.address.isEmpty ? null : Text(place.address),
            onTap: () => widget.onSaved(place),
          ),
        for (final hit in addresses) _tile(hit),
        for (final hit in streets)
          if (!isOnline(hit)) _tile(hit),
        ...own.skip(above).map(row),
        ...others.map(row),
        // A street may be called after the shopping centre that isn't found.
        if (_noBusinesses && places.isEmpty && addresses.isEmpty && number == null && !soundsLikeStreet(widget.query))
          const ListTile(
            leading: Icon(Icons.storefront_rounded),
            title: Text('This map has no shops or restaurants yet'),
            subtitle: Text('Update it under My maps to find them without a connection.'),
          ),
        if (asked && _asking)
          const ListTile(
            leading: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            title: Text('Searching online'),
          )
        else if (asked && !_failed && noSuchNumber)
          ListTile(
            leading: const Icon(Icons.wrong_location_outlined),
            title: Text('Number $number isn’t on the open map'),
            subtitle: const Text('Choose the street, then press and hold the right spot on the map.'),
          )
        else if (asked && (_failed || addresses.isEmpty && places.isEmpty))
          ListTile(
            leading: const Icon(Icons.wrong_location_outlined),
            title: Text(_failed ? 'The search online failed' : 'Nothing found online'),
            subtitle: Text(
              _failed ? 'Check your connection. Tap to try again.' : 'Try it with the town, or press and hold the spot on the map.',
            ),
            onTap: _failed ? _goOnline : null,
          )
        else if (!asked && online && widget.query.length >= 3)
          ListTile(
            leading: const Icon(Icons.travel_explore_rounded),
            title: const Text('Search online'),
            subtitle: Text('“${widget.query}”: addresses and businesses anywhere'),
            onTap: _goOnline,
          )
        else if (nothing)
          ListTile(
            leading: const Icon(Icons.search_off_rounded),
            title: const Text('No places match in this map'),
            subtitle: online ? null : const Text('Searching beyond this map needs a connection. Saved places work without.'),
          ),
        if (widget.ground.from.note case final note? when _streets.isNotEmpty || (asked && _addresses.isNotEmpty))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(note, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }

  /// One place that is both on the map and in the answer from online.
  static bool _isSame(AddressResult a, AddressResult b) =>
      const Distance().distance(a.point, b.point) < 150 &&
      normalizeWords(a.title).join() == normalizeWords(b.title).join();

  /// Somewhere you went lately stands above already.
  static bool _isRecent(List<TripStop> recent, AddressResult hit) => recent.any((place) =>
      const Distance().distance(place.at, hit.point) < 150 &&
      normalizeWords(place.label).join() == normalizeWords(hit.title).join());

  static bool _isPoi(Poi poi, AddressResult hit) =>
      const Distance().distance(LatLng(poi.latitude, poi.longitude), hit.point) < 150 &&
      normalizeWords(poi.title).join() == normalizeWords(hit.title).join();

  Widget _tile(AddressResult hit) => ListTile(
    leading: Icon(switch (hit.source) {
      AddressSource.business => businessIcon(hit.kind ?? ''),
      AddressSource.street => Icons.add_road_rounded,
      AddressSource.crossing => Icons.alt_route_rounded,
      AddressSource.place => Icons.place_rounded,
      AddressSource.door => Icons.location_on_rounded,
      AddressSource.online => hit.isStreet ? Icons.add_road_rounded : Icons.location_on_rounded,
    }),
    title: Text(hit.title),
    // Online the country is in it already.
    subtitle: switch ([
      if (hit.subtitle.isNotEmpty) hit.subtitle,
      ?openNow(hit.hours, longitude: hit.point.longitude, now: DateTime.now(), clock: (t) => formatClock(context, t)),
      if (hit.isAcross && hit.source != AddressSource.online) 'across the border',
    ]) {
      [] => null,
      final about => Text(about.join(' · ')),
    },
    trailing: Text(widget.ground.distanceTo(hit.point)),
    onTap: () => widget.onAddress(hit),
  );
}

/// Home and work side by side, and the others under them. One that isn't set
/// yet offers to be.
class SavedPlacesList extends StatelessWidget {
  const SavedPlacesList({super.key, required this.onSelected, this.onSet});

  final ValueChanged<SavedPlace> onSelected;

  /// Says where home or work is. Without it only what is set shows.
  final ValueChanged<PlaceKind>? onSet;

  @override
  Widget build(BuildContext context) {
    final places = context.read<SavedPlaces?>();
    if (places == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: places,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onSet != null || places.home != null || places.work != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(
                children: [
                  for (final (kind, place) in [(PlaceKind.home, places.home), (PlaceKind.work, places.work)])
                    if (place != null || onSet != null)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(left: kind == PlaceKind.work ? 5 : 0, right: kind == PlaceKind.home ? 5 : 0),
                          child: _BigPlace(
                            kind: kind,
                            place: place,
                            onTap: () => place == null ? onSet!(kind) : onSelected(place),
                            onChange: onSet == null ? null : () => onSet!(kind),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          for (final place in places.others)
            ListTile(
              leading: Icon(place.kind.icon),
              title: Text(place.name),
              subtitle: place.address.isEmpty ? null : Text(place.address),
              trailing: IconButton(
                tooltip: 'Forget ${place.name}',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  places.remove(place);
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text('${place.name} is no longer saved.'),
                      persist: false,
                      action: SnackBarAction(label: 'Undo', onPressed: () => places.save(place)),
                    ),
                  );
                },
              ),
              onTap: () => onSelected(place),
            ),
        ],
      ),
    );
  }
}

class _BigPlace extends StatelessWidget {
  const _BigPlace({required this.kind, required this.place, required this.onTap, this.onChange});
  final PlaceKind kind;
  final SavedPlace? place;
  final VoidCallback onTap;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final set = place != null;
    return Material(
      color: set ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onChange,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Icon(kind.icon, color: set ? scheme.onPrimaryContainer : scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(kind.label, style: theme.textTheme.titleMedium?.copyWith(color: set ? scheme.onPrimaryContainer : null)),
                    Text(
                      set ? (place!.address.isEmpty ? 'Set' : place!.address) : 'Tap to set',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: set ? scheme.onPrimaryContainer : null),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A page to find one place on: a stop for a trip, or where home is.
/// Returns it, or null.
class PlaceFinderScreen extends StatefulWidget {
  const PlaceFinderScreen({super.key, required this.title, required this.ground, required this.index, this.saved = true});

  final String title;
  final SearchGround ground;

  /// The named places of the map around.
  final PoiIndex index;

  /// Whether to offer the places that are saved already.
  final bool saved;

  static Future<TripStop?> open(
    BuildContext context, {
    required String title,
    required SearchGround ground,
    required PoiIndex index,
    bool saved = true,
  }) => Navigator.of(context).push<TripStop>(
    MaterialPageRoute(
      builder: (_) => PlaceFinderScreen(title: title, ground: ground, index: index, saved: saved),
    ),
  );

  @override
  State<PlaceFinderScreen> createState() => _PlaceFinderScreenState();
}

class _PlaceFinderScreenState extends State<PlaceFinderScreen> {
  final _words = TextEditingController();

  /// What people stop for, as words the map knows.
  static const _often = ['Fuel', 'Coffee', 'Food', 'Pharmacy', 'Supermarket', 'Hotel', 'Bank', 'Water', 'Hospital', 'Hardware'];

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _pick(LatLng at, String label) => Navigator.pop(context, TripStop(at, label));

  @override
  Widget build(BuildContext context) {
    final query = oneLine(_words.text), near = widget.ground.near;
    final matches = query.isEmpty ? const <Poi>[] : widget.index.search(query, near: near, limit: 90);
    final starred = context.read<FavoritesStore?>()?.places ?? const <Poi>[];
    Widget poiTile(Poi poi, {bool isAcross = false}) => ListTile(
      leading: Icon(poi.icon, color: nightSafe(context, poi.category.color)),
      title: Text(poi.title),
      subtitle: Text([?poi.english, poi.kind, ?poi.address, ?openNow(poi.hours, longitude: poi.longitude, now: DateTime.now(), clock: (t) => formatClock(context, t)), if (isAcross) 'across the border'].join(' · ')),
      trailing: Text(formatDistance(distanceMeters(near.latitude, near.longitude, poi.latitude, poi.longitude))),
      onTap: () => _pick(poi.wayIn, poi.title),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  controller: _words,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Address, business or place',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(_words.clear),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (query.isEmpty) ...[
                if (widget.saved) ...[
                  if (widget.ground.online) RecentPlacesList(near: near, onSelected: (place) => _pick(place.at, place.label)),
                  SavedPlacesList(onSelected: (place) => _pick(place.at, place.name)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final word in _often)
                          ActionChip(label: Text(word), onPressed: () => setState(() => _words.text = word)),
                      ],
                    ),
                  ),
                ],
                for (final poi in starred) poiTile(poi),
              ] else ...[
                AddressMatches(
                  query: query,
                  ground: widget.ground,
                  places: matches,
                  placeTile: poiTile,
                  onSaved: (place) => _pick(place.at, place.name),
                  onAddress: (hit) => _pick(hit.point, hit.title),
                  onRecent: widget.ground.online ? (place) => _pick(place.at, place.label) : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
