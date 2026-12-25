/// Finding somewhere to go: saved places, places on the map, streets, and
/// with a connection full addresses.
library;

import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../favorites/favorites_store.dart';
import '../placement/address_finder.dart';
import '../placement/address_search.dart';
import '../placement/typed_address.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../regions/region.dart';
import '../routing/trip_stops.dart';
import '../theme/night_filter.dart';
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

/// The saved places, streets and addresses that match [query], as rows under
/// the places a search has found by itself.
class AddressMatches extends StatefulWidget {
  const AddressMatches({
    super.key,
    required this.query,
    required this.ground,
    required this.onSaved,
    required this.onAddress,
    this.alone = true,
  });

  final String query;
  final SearchGround ground;
  final ValueChanged<SavedPlace> onSaved;
  final ValueChanged<AddressResult> onAddress;

  /// Nothing else was found, so this has to say when there is nothing at all.
  final bool alone;

  @override
  State<AddressMatches> createState() => _AddressMatchesState();
}

class _AddressMatchesState extends State<AddressMatches> {
  List<AddressResult> _streets = const [], _addresses = const [];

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

  void _look() {
    _soon?.cancel();
    _later?.cancel();
    _looking = widget.query.length >= 2;
    if (!_looking) return;
    // Between two letters there is no use in starting.
    _soon = Timer(const Duration(milliseconds: 180), () async {
      final query = widget.query;
      final found = await widget.ground.finder.streets(query, near: widget.ground.near, map: widget.ground.map);
      if (!mounted || query != widget.query) return;
      setState(() {
        _streets = found;
        _looking = false;
      });
    });
    // A whole address can only be meant one way: no need to ask for it.
    if (widget.ground.canGoOnline && AddressFinder.looksLikeAddress(widget.query)) {
      _later = Timer(const Duration(milliseconds: 900), _goOnline);
    }
  }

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
    // Doors the map knows, in one list with those found online.
    final addresses = asked && _addresses.isNotEmpty
        ? withKnownDoors(widget.query, _addresses, _streets, near: widget.ground.near)
        : [for (final hit in _streets) if (hit.source == AddressSource.door) hit];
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
    final nothing = widget.alone && saved.isEmpty && _streets.isEmpty && !_looking && (!asked || _addresses.isEmpty);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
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
        if (asked && _asking)
          const ListTile(
            leading: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            title: Text('Looking for that address'),
          )
        else if (asked && !_failed && noSuchNumber)
          ListTile(
            leading: const Icon(Icons.wrong_location_outlined),
            title: Text('Number $number isn’t on the open map'),
            subtitle: const Text('Choose the street, then press and hold the right spot on the map.'),
          )
        else if (asked && (_failed || addresses.isEmpty))
          ListTile(
            leading: const Icon(Icons.wrong_location_outlined),
            title: Text(_failed ? 'Addresses could not be looked up' : 'No address found'),
            subtitle: Text(
              _failed ? 'Check your connection. Tap to try again.' : 'Try it with the town, or press and hold the spot on the map.',
            ),
            onTap: _failed ? _goOnline : null,
          )
        else if (!asked && online && widget.query.length >= 3)
          ListTile(
            leading: const Icon(Icons.travel_explore_rounded),
            title: const Text('Search addresses'),
            subtitle: Text('“${widget.query}”, with house numbers, the closest first'),
            onTap: _goOnline,
          )
        else if (nothing)
          ListTile(
            leading: const Icon(Icons.search_off_rounded),
            title: const Text('No places match in this map'),
            subtitle: online ? null : const Text('Looking up a full address needs a connection. Saved places work without.'),
          ),
        if (widget.ground.from.note case final note? when _streets.isNotEmpty || (asked && _addresses.isNotEmpty))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(note, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }

  Widget _tile(AddressResult hit) => ListTile(
    leading: Icon(switch (hit.source) {
      AddressSource.street => Icons.add_road_rounded,
      AddressSource.crossing => Icons.alt_route_rounded,
      AddressSource.place => Icons.place_rounded,
      AddressSource.door => Icons.location_on_rounded,
      AddressSource.online => hit.isStreet ? Icons.add_road_rounded : Icons.location_on_rounded,
    }),
    title: Text(hit.title),
    subtitle: hit.subtitle.isEmpty ? null : Text(hit.subtitle),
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
  static const _often = ['Fuel', 'Pharmacy', 'Supermarket', 'Water', 'Hospital', 'Hardware'];

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _pick(LatLng at, String label) => Navigator.pop(context, TripStop(at, label));

  @override
  Widget build(BuildContext context) {
    final query = oneLine(_words.text), near = widget.ground.near;
    final matches = query.isEmpty ? const <Poi>[] : widget.index.search(query, near: near);
    final starred = context.read<FavoritesStore?>()?.places ?? const <Poi>[];
    Widget poiTile(Poi poi) => ListTile(
      leading: Icon(poi.icon, color: nightSafe(context, poi.category.color)),
      title: Text(poi.title),
      subtitle: Text([poi.kind, ?poi.address].join(' · ')),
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
                    hintText: 'Address, street or place',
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
                for (final poi in matches) poiTile(poi),
                AddressMatches(
                  query: query,
                  ground: widget.ground,
                  alone: matches.isEmpty,
                  onSaved: (place) => _pick(place.at, place.name),
                  onAddress: (hit) => _pick(hit.point, hit.title),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
