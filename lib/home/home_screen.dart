import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../arrange/arrange_screens.dart';
import '../contamination/interpolation.dart';
import '../areas/save_area_screen.dart';
import '../areas/saved_area.dart';
import '../map/place_dots.dart';
import '../terrain/relief_layer.dart';
import '../terrain/heights.dart';
import '../platform/feel.dart';
import '../traffic/share_speed_dialog.dart';
import 'map_tools.dart';
import '../map/map_files.dart';
import '../map/map_layers.dart';
import '../air/air_quality.dart';
import '../borders/border_watch.dart';
import '../borders/border_side.dart';
import '../borders/border_note.dart';
import '../coach/coach_target.dart';
import '../air/air_service.dart';
import '../deck/answer_deck.dart';
import '../deck/deck_fold.dart';
import '../brand/intro_overlay.dart';
import '../calendar/calendar_trips.dart';
import '../centre/home_link.dart';
import '../centre/world_event_sheet.dart';
import '../centre/world_feed.dart';
import '../centre/world_model.dart';
import '../centre/world_on_map.dart';
import '../outlook/outlook.dart';
import '../training/training_screen.dart';
import '../contamination/sample.dart';
import '../contamination/sample_layer.dart';
import '../contamination/sample_sheet.dart';
import '../hazards/effects/nuclear_view.dart';
import '../hazards/aviation_impact.dart';
import '../hazards/effects/distant.dart';
import '../hazards/effects/spread.dart';
import '../hazards/effects/spread_view.dart';
import '../hazards/effects/zones_view.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_filter.dart';
import '../hazards/hazard_repository.dart';
import '../hazards/take_back.dart';
import '../hazards/hazard_sheets.dart' hide formatClock;
import '../hazards/hazards_sheet.dart';
import '../hazards/report_draft.dart';
import '../hazards/same_event.dart' show metersToNearest;
import '../hazards/wind_service.dart';
import '../links/link_inbox.dart';
import '../links/world_widget.dart';
import '../location/locate_flow.dart';
import '../location/locator.dart';
import '../reputation/achievement_badge.dart';
import '../reputation/achievements.dart';
import '../reputation/my_reporting_screen.dart';
import '../map/airport_impact_layer.dart';
import '../map/also_at_layer.dart';
import '../map/basemap_layer.dart';
import '../map/effects/effects_layer.dart';
import '../map/hazard_marker.dart';
import '../map/location_layer.dart';
import '../map/poi_marker.dart';
import '../map/radar_sweep.dart';
import '../map/saved_area_layers.dart';
import '../map/topo_background.dart';
import '../map/world_markers.dart';
import '../map/scenes/crowd_layer.dart';
import '../navigation/drive_controller.dart';
import '../navigation/drive_deck.dart';
import '../navigation/drive_view.dart';
import '../navigation/tilt.dart';
import '../navigation/report_cheer.dart';
import '../navigation/road_sign_view.dart';
import '../navigation/route_track.dart';
import '../navigation/sound_button.dart';
import '../net/network_gate.dart';
import '../notify/notifications.dart';
import '../onboarding/onboarding_carousel.dart';
import '../onboarding/onboarding_gate.dart';
import '../parking/parked_car.dart';
import '../parking/parked_car_view.dart';
import '../parking/parking_choice.dart';
import '../places/place_finder.dart';
import '../places/save_place_sheet.dart';
import '../places/recent_places.dart';
import '../places/saved_places.dart';
import '../placement/address_search.dart';
import '../placement/place_deck.dart';
import '../placement/place_flow.dart';
import '../placement/report_start.dart';
import '../placement/wind_ring.dart';
import '../pois/known_airports.dart';
import '../pois/nearby.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../pois/poi_sheets.dart';
import '../platform/pointer.dart';
import '../platform/screen_awake.dart';
import '../regions/region.dart';
import '../regions/my_maps_sheet.dart';
import '../regions/region_store.dart';
import '../regions/regions_screen.dart';
import '../routing/directions.dart';
import '../routing/directions_panel.dart';
import '../routing/old_map.dart';
import '../routing/road_signs.dart';
import '../routing/router.dart';
import '../settings/app_settings.dart';
import '../signs/junction.dart';
import '../signs/sign_layer.dart';
import '../signs/sign_reports.dart';
import '../settings/settings_screen.dart';
import '../theme/app_theme_mode.dart';
import '../theme/motion.dart';
import '../theme/switch_theme.dart' show resolveThemeMode;
import '../training/training_hooks.dart';
import '../routing/trip_stops.dart';
import '../routing/road_kinds.dart';
import '../trip/app_trip.dart';
import 'home_deck.dart';
import 'map_menu.dart';
import 'map_overlays.dart';
import 'mode_switcher.dart';
import 'spot_sheet.dart';
import 'within_reach.dart';
import '../theme/holdfast_colors.dart';
import '../theme/night_filter.dart';
import '../vehicle/vehicle.dart';
import '../vehicle/vehicle_sheet.dart';
import '../warning/warning.dart';
import '../warning/warning_view.dart';
import '../weather/weather_alert.dart';
import '../weather/weather_notice.dart';
import '../weather/weather_service.dart';
import '../weather/weather_view.dart';

/// The main screen: the offline map with supplies, hazards and controls.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.training = false, this.openingAt, this.openingZoom, this.onFocusMode, this.link, this.onGlobe});

  /// Running inside a training scenario: no welcome cards. Everything else
  /// is the real screen, fed by a sandbox hazard repository.
  final bool training;

  /// Where the map opens; null for the middle of the active region.
  final LatLng? openingAt;

  /// How close the map opens on the active region; null for the usual zoom.
  final double? openingZoom;

  /// Told true when the screen turns to one task that needs all of it
  /// (placing an incident, driving) and false when it's done. Training uses
  /// it to move its objectives out of the way.
  final ValueChanged<bool>? onFocusMode;

  /// The command centre around this screen, or the world behind its button.
  final HomeLink? link;

  /// Opens the world over where the map is now, with its tools on the side
  /// where they are here. Null where the world has another way in, or none.
  final void Function(LatLng at, {required bool toolsLeft})? onGlobe;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin implements HomeSide, TripScreen {
  final _map = MapController();

  /// The search bar's controller, so Ctrl+F can open it from anywhere.
  final _search = SearchController();
  final _menu = MenuController();
  late final RegionStore _regions = context.read<RegionStore>();

  /// Supply locations of the active region.
  PoiIndex _pois = PoiIndex.empty;

  /// [RegionStore.dataKey] of the region whose data is loaded: it changes
  /// when the active map switches *or* is updated, and either way its
  /// places are read again.
  String? _loadedKey;
  bool _shownFirstRegion = false;

  /// Every downloaded map's basemap, the one on screen first, and the data
  /// keys they were read for. The map draws all of them, so moving past
  /// the edge of one downloaded region shows the next.
  MapFiles _mapFiles = MapFiles.none;
  String? _sourcesKey;

  /// Place packs of regions other than the active one, loaded as they come
  /// into view: downloaded ones from the device, and (online, streaming)
  /// hosted cities from the server, whose pins get a cloud badge.
  final Map<String, ({Region region, PoiIndex index, bool streamed, String key})> _otherPacks = {};
  final Set<String> _requestedPacks = {}, _loadingPacks = {};

  /// Streamed packs are only fetched this close in: a city's places, not a
  /// continent's worth of requests while flying over it.
  static const _streamPlacesZoom = 11.0;

  /// The downloaded region under the centre of the map, if any.
  Region? _centerRegion;

  /// The camera's zoom when the pins were last picked.
  double _zoom = 3;

  final Set<PoiCategory> _categories = {};
  List<Poi> _visiblePois = const [];

  /// Ids in [_visiblePois] that came from the server, not this device.
  Set<String> _streamedPois = const {};
  String? _highlightedPoi;

  /// True for a moment after the pin set changes on purpose (new filter,
  /// radar results), so pins drop in. Panning never replays the drop.
  bool _dropping = false;

  /// The tour was asked for on the intro, and has been opened.
  bool _tourTaken = false;

  /// Places drawn as a dot, with others in the way of their pin.
  Set<String> _dots = const {};
  Timer? _dropTimer;
  Timer? _viewportDebounce;

  // ---- Placing an incident (see lib/placement/place_flow.dart) -------------

  /// The report being placed, while the pin is on screen.
  ReportDraft? _draft;
  PlaceStep _placeStep = PlaceStep.kind;

  /// Where the draft started, until the pin is moved by hand.
  ReportStart? _placeStart;

  /// Picking the kind sends the draft. Not once somebody has touched the pin
  /// or asked to adjust it: then they say when it is right.
  bool _placeQuick = false;

  /// What the draft became, for "Take it back".
  Hazard? _placed;

  /// How many people had reported the same before.
  int _placedBefore = 0;

  /// Reported on the road just now, and being shown large.
  Hazard? _cheer;
  RoadSign? _signCheer;
  bool _filing = false;

  /// Puts the panel back by itself: after a quick report, and on the road
  /// when nothing is picked.
  Timer? _placeDone;

  /// The kind the map was last framed for.
  HazardType? _placeType;
  bool _fetchingPlaceWind = false;

  /// The wind being fetched for the draft, while it is.
  Future<void>? _placeWind;
  Timer? _placeWindTimer;
  String? _placeWindKey;

  bool _radarRunning = false;

  // ---- The answer panel (see lib/home/home_deck.dart) ----------------------

  HomeView _view = HomeView.answer;

  /// The nearest places listed, and where they are nearest to.
  List<PoiHit> _hits = const [];
  LatLng? _hitsFrom;

  /// How far ahead the dial looks, 0 (now) to 1. Its own notifier: dragging
  /// redraws the panel and the cloud, not the whole map.
  final _dial = ValueNotifier<double>(0);

  /// Takes the dial back to now when it's left alone.
  Timer? _dialHome;

  /// How tall the panel is, for everything that has to stay clear of it.
  /// It stays the same while the panel is folded away: what the panel covers
  /// when it comes back is what the map keeps your position clear of, so
  /// neither folding nor opening moves the map under your finger.
  final _deckHeight = ValueNotifier<double>(0);

  /// The panel folding into its button. What floats above the panel rides on
  /// this instead of being laid out again for every frame.
  final _fold = FoldProgress();
  late final BarReach _reach;
  bool _wasFolded = false;

  /// The place in the middle of what you can see, once the map is up.
  LatLng? _spot;

  /// The map as it was when [_spot] was last worked out.
  MapCamera? _spotSeen;

  /// Set by opening a map until you move it: the panel is measured after
  /// that, and the map then shifts to centre in the room that is left.
  ({LatLng at, double zoom})? _openedOn;

  /// Keeps "in 12 min" counting down while nothing else changes.
  Timer? _minute;
  AnimationController? _flight;

  /// Above this zoom every place in view is shown; below it, only places in
  /// a selected category, so a zoomed-out map isn't buried in pins.
  static const _allPinsZoom = 13.5;
  static const _maxPins = 300;

  /// The trip. The app's own, which a car may be on before this screen is
  /// opened and after it is closed; a drill has one to itself.
  late final AppTrip? _appTrip = widget.training ? null : context.read<AppTrip?>();
  late final AppTrip _trip =
      _appTrip ??
      AppTrip(
        regions: _regions,
        hazardRepo: _hazardRepo,
        settings: context.read<AppSettings>(),
        locator: _locator,
        network: context.read<NetworkGate?>(),
        weather: _weather,
        isDrill: widget.training,
      );

  /// Directions: the panel's state and the route on the map.
  Directions get _directions => _trip.directions;

  /// Finds the device for the location button, the dot and directions.
  /// Shared through the app when provided; tests get a private one.
  late final DeviceLocator _locator = context.read<DeviceLocator?>() ?? DeviceLocator();
  RoutePlan? _shownPlan;

  /// The last value given to [HomeScreen.onFocusMode].
  bool _focusMode = false;

  // ---- Driving (turn-by-turn guidance, see lib/navigation/) ----------------

  /// The guided trip, when one runs.
  DriveController get _drive => _trip.drive;

  /// The trip this screen is showing ([DriveController.trips]), and the place
  /// its directions were last opened for.
  int _shownTrip = 0;
  LatLng? _shownDestination;

  /// Moves the camera and your arrow every frame while guiding, easing
  /// between positions (which come once a second from a GPS) so the map
  /// glides rather than jumps.
  Ticker? _driveTicker;
  Duration _lastDriveTick = Duration.zero;

  /// Where your arrow is drawn and which way it points, eased towards the
  /// latest position. Its own notifier, so the arrow redraws every frame
  /// without rebuilding the whole screen.
  final _puck = ValueNotifier<({LatLng at, double heading})?>(null);
  double _driveZoomNow = 17;

  /// Where the camera looks: your arrow, or further down the road while the
  /// dial is dragged, gliding between the two.
  ({LatLng at, double heading})? _look;
  bool _gliding = false;

  /// The tallest the panel has been this trip. The map tilts around a spot
  /// just above it, which must not jump about as the panel's words change.
  double _drivePanel = 0;

  /// A report is open, or its panel still slides away: how tall that is says
  /// nothing about the rest of the trip.
  bool _reportPanel = false;

  /// How far the map leans over: 0 flat, 1 fully tilted.
  late final _tilt = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  /// Ticks when the camera moves, for what is drawn over the map rather
  /// than on it (the signs standing on the tilted road).
  final _cameraMoved = ValueNotifier<int>(0);
  bool _wasDriving = false;
  NavState? _lastNavState;
  LocateProblem? _shownProblem;
  late final HazardRepository _hazardRepo = context.read<HazardRepository>();

  @override
  void initState() {
    super.initState();
    widget.link?.side = this;
    _regions.addListener(_onRegionsChanged);
    _hazardRepo.thanks.addListener(_onThanks);
    _weather?.addListener(_onWeather);
    _locator.addListener(_onLocatorChanged);
    _deckHeight.addListener(_onDeckSized);
    _fold.addListener(_onFold);
    _reach = BarReach(_fold, vsync: this);
    _trip.screen = this;
    _directions.addListener(_onDirectionsChanged);
    _parked?.addListener(_onParkedCar);
    _drive.addListener(_onDriveChanged);
    _warningShow.addListener(_onWarningShow);
    // What came in while the app was away is looked for on coming back.
    _comeBack = AppLifecycleListener(
      onResume: () {
        _findYouQuietly();
        unawaited(_openLink());
        // Android forgets it with the window, and this may be a new one.
        if (_drive.active) ScreenAwake.keepOn(true);
        setState(() {});
      },
      // Pocketing the phone means "yes, send it", not "never mind".
      onHide: () {
        if (_draft != null && _placeStep == PlaceStep.sending) unawaited(_reportPlaced(atOnce: true));
      },
    );
    _minute = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      _findYouQuietly();
      _openWhereYouAre();
      // On the road too, where this screen isn't rebuilt by the clock.
      if (_regions.activeRegion != null) _weather?.want(_answerPlace.at);
      _onWeather();
      setState(() {});
    });
    // The store may have finished loading before this screen subscribed, in
    // which case no notification is coming; check its current state once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onRegionsChanged();
      if (!widget.training) _maybeShowOnboarding();
      _findYouQuietly();
      unawaited(_openLink());
      // A trip that the car started before this screen was there.
      if (_directions.isOpen) _onDirectionsChanged();
      if (_drive.active) _onDriveChanged();
    });
  }

  @override
  void dispose() {
    if (identical(widget.link?.side, this)) widget.link?.side = null;
    _keys.dispose();
    if (identical(_trip.screen, this)) _trip.screen = null;
    _regions.removeListener(_onRegionsChanged);
    _hazardRepo.thanks.removeListener(_onThanks);
    _weather?.removeListener(_onWeather);
    _locator.removeListener(_onLocatorChanged);
    if (_drive.active) ScreenAwake.keepOn(false);
    _driveTicker?.dispose();
    _tilt.dispose();
    _cameraMoved.dispose();
    _drive.removeListener(_onDriveChanged);
    _directions.removeListener(_onDirectionsChanged);
    _parked?.removeListener(_onParkedCar);
    if (_appTrip == null) _trip.dispose();
    _puck.dispose();
    _search.dispose();
    _placeWindTimer?.cancel();
    _draft?.dispose();
    _placeDone?.cancel();
    _dropTimer?.cancel();
    _viewportDebounce?.cancel();
    _dialHome?.cancel();
    _minute?.cancel();
    _dial.dispose();
    _deckHeight.dispose();
    _reach.dispose();
    _fold.dispose();
    _comeBack.dispose();
    _warningShow.dispose();
    _flight?.dispose();
    super.dispose();
  }

  // ---- Region & data loading -------------------------------------------------

  void _onRegionsChanged() {
    _loadSources();
    _planWithNewStreets();
    final active = _regions.activeRegion;
    final key = active == null ? null : _regions.dataKey(active);
    if (key == _loadedKey) return;
    final sameRegion = active != null && _loadedKey?.startsWith('${active.id}#') == true;
    _loadedKey = key;
    // The other packs may include the new active region, or an old build.
    _otherPacks.clear();
    _requestedPacks.clear();
    _loadingPacks.clear();
    if (active == null) {
      setState(() {
        _pois = PoiIndex.empty;
        _visiblePois = const [];
      });
      return;
    }
    _loadRegion(active, key: key!, moveCamera: !sameRegion);
  }

  List<Region> get _downloaded => _trip.downloaded;

  /// Opens the basemaps of every downloaded map, the one on screen first, and
  /// again whenever one is added, removed or updated.
  Future<void> _loadSources() async {
    final maps = _downloaded;
    final key = maps.map(_regions.dataKey).join(',');
    if (key == _sourcesKey) return;
    _sourcesKey = key;
    final files = await _regions.mapFiles();
    if (!mounted || _sourcesKey != key) return;
    setState(() => _mapFiles = files);
    // The places of a map that has just come, or changed, show without
    // waiting for the map to be moved.
    if (_spot == null) return;
    final here = {for (final r in maps) _regions.dataKey(r)};
    _otherPacks.removeWhere((_, pack) => !pack.streamed && !here.contains(pack.key));
    _requestedPacks.retainWhere((id) => _otherPacks.containsKey(id) || _loadingPacks.contains(id));
    _updateVisiblePois();
  }

  /// Online, with the setting on and a planet build to stream from.
  bool _streaming(AppSettings settings, NetworkGate? network) =>
      (network?.online ?? true) && settings.streamWorld && _regions.streamUrl != null;

  /// Loads [region]'s places. After an update of the map on screen
  /// ([moveCamera] false) the view stays where it is.
  Future<void> _loadRegion(Region region, {required String key, bool moveCamera = true}) async {
    final places = await _regions.placesOf(region);
    if (!mounted || _loadedKey != key) return;
    final firstRegion = !_shownFirstRegion;
    _shownFirstRegion = true;
    setState(() => _pois = places ?? PoiIndex.empty);
    _publishAirports();
    if (!moveCamera) {
      _updateVisiblePois();
      return;
    }
    _settleHere();
    // Fly between regions, but jump straight to the first one: flying in from
    // the zoomed-out world view requests (and cancels) tiles at every zoom on
    // the way, a burst that's all cost and no information.
    if (firstRegion) {
      final zoom = _openingZoom(region);
      final at = widget.openingAt ?? region.center;
      _map.move(_cameraFor(at, zoom), zoom);
      _openedOn = (at: at, zoom: zoom);
      _updateVisiblePois();
    } else {
      _flyTo(region.center, region.fitZoom + 1.5);
    }
  }

  double _openingZoom(Region region) => widget.openingZoom ?? region.fitZoom + 1.5;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = IntroOverlay.covers(context);
    if (_covered && !covered) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openLink());
      });
    }
    _covered = covered;
    if (widget.training || _tourTaken || !IntroOverlay.wantsTour(context)) return;
    _tourTaken = _touring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeTour());
  }

  /// The intro was over this screen when last looked.
  bool _covered = false;

  /// The tour is up, or comes up after this frame: a warning waits for it.
  bool _touring = false;

  Future<void> _takeTour() async {
    if (!mounted) return;
    // It is about this screen.
    widget.link?.comeForward();
    _touring = true;
    final result = await showOnboarding(context);
    if (mounted) setState(() => _touring = false);
    if (result == OnboardingResult.chooseMaps && mounted) _openRegions();
  }

  /// The tour, by itself: only where the intro, which offers it, is off.
  Future<void> _maybeShowOnboarding() async {
    final settings = context.read<AppSettings>();
    if (IntroOverlay.covers(context)) return;
    while (!_regions.loaded) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!mounted) return;
    final show = shouldShowOnboarding(
      dismissedForever: settings.onboardingDismissed,
      isFirstLaunch: settings.isFirstLaunch,
      downloadedRegions: _regions.readyRegions.length,
    );
    if (show) _takeTour();
  }

  /// Opens the Maps screen. Tapping a downloaded map there returns it, and
  /// the map flies to it.
  Future<void> _openRegions() async {
    final chosen = await Navigator.of(context).push<Region>(MaterialPageRoute(builder: (_) => RegionsScreen(near: _mapCentre)));
    if (chosen != null && mounted) _goToRegion(chosen);
  }

  /// Choosing an area to keep, starting [at] a spot on the map.
  Future<void> _saveArea(LatLng at) async {
    final area = await showSaveArea(context, at: at);
    if (area == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 8),
        content: Text('Saving ${area.name}. My maps shows how far it is.'),
        action: SnackBarAction(label: 'My maps', onPressed: _openRegions),
      ),
    );
  }

  /// "My maps": the quick switcher behind the status chip.
  Future<void> _openMyMaps() async {
    switch (await showMyMaps(context)) {
      case GoToMap(:final region):
        _goToRegion(region);
      case ManageMaps():
        _openRegions();
      case null:
        break;
    }
  }

  /// Shows [region]: switching to it loads it and flies there
  /// ([_onRegionsChanged]); if it is already the active map, just fly back.
  Future<void> _goToRegion(Region region) async {
    widget.link?.comeForward();
    if (_regions.activeRegion?.id != region.id) {
      await _regions.activate(region);
    } else {
      _settleHere();
      _flyTo(region.center, region.fitZoom + 1.5);
    }
  }

  void _openSettings() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => SettingsScreen(mapCenter: () => _mapCentre, openMap: _trip.anyBasemap, onShowWelcome: _takeTour),
    ),
  );

  // ---- Pins ------------------------------------------------------------------

  /// Picks which supply pins to draw for the current viewport, and notes
  /// which downloaded region the map is centred on.
  void _updateVisiblePois({bool drop = false}) {
    final camera = _map.camera;
    final bounds = camera.visibleBounds;
    final center = _spot = _mapCentre;
    _spotSeen = _map.camera;
    _centerRegion = _trip.downloadedAt(center);
    _zoom = camera.zoom;
    _loadPacksInView(bounds, camera.zoom);

    final streaming = _streaming(context.read<AppSettings>(), context.read<NetworkGate?>());
    final showAll = camera.zoom >= _allPinsZoom;
    // A little past the edges: a place about to come into view already has
    // its say in who gets a pin, so none change as the map moves.
    final slack = PoiMarker.width / camera.size.width.clamp(1, double.infinity) * (bounds.east - bounds.west);
    final edges = LatLngBounds(
      LatLng((bounds.south - slack).clamp(-90, 90), (bounds.west - slack).clamp(-180, 180)),
      LatLng((bounds.north + slack).clamp(-90, 90), (bounds.east + slack).clamp(-180, 180)),
    );
    final settings = context.read<AppSettings>();
    final allParking = settings.showsLayer(MapLayer.parking) && camera.zoom >= _allPinsZoom;
    final seen = <String>{};
    final streamed = <String>{};
    final candidates = <Poi>[];
    // The active map's places first: where regions overlap (a city inside a
    // province), the same place is listed once, from the closest match.
    for (final (index, fromServer) in [
      (_pois, false),
      for (final pack in _otherPacks.values)
        // Streamed places go away with the stream (offline mode).
        if (_overlaps(pack.region, bounds) && (streaming || !pack.streamed)) (pack.index, pack.streamed),
    ]) {
      for (final poi in index.pois) {
        if ((_categories.isEmpty ? showAll : _categories.contains(poi.category)) &&
            edges.contains(LatLng(poi.latitude, poi.longitude)) &&
            seen.add(poi.id)) {
          candidates.add(poi);
          if (fromServer) streamed.add(poi.id);
        }
      }
      if (allParking) {
        candidates.addAll(
          index.parking
              .within(south: edges.south, west: edges.west, north: edges.north, east: edges.east)
              .where((lot) => seen.add(lot.id)),
        );
      }
    }
    // Asked for the nearest parking: those few, not the city's.
    if (_view == HomeView.nearest) {
      candidates.addAll([
        for (final hit in _hits)
          if (hit.poi.category == PoiCategory.parking && seen.add(hit.poi.id)) hit.poi,
      ]);
    }
    // Closest to the centre first, so the cap trims the edges of the screen.
    candidates.sort(
      (a, b) => distanceMeters(
        center.latitude,
        center.longitude,
        a.latitude,
        a.longitude,
      ).compareTo(distanceMeters(center.latitude, center.longitude, b.latitude, b.longitude)),
    );
    setState(() {
      _dots = dotsAmong(candidates, _zoom);
      _visiblePois = [
        for (final poi in candidates.take(_maxPins))
          if (_dots.contains(poi.id)) poi,
        for (final poi in candidates.take(_maxPins))
          if (!_dots.contains(poi.id)) poi,
      ];
      _streamedPois = streamed;
      if (drop) _startDrop();
    });
  }

  static bool _overlaps(Region r, LatLngBounds b) {
    bool sideways(double turn) => r.west + turn <= b.east && r.east + turn >= b.west;
    // The second for a map across the date line, seen from its other side.
    return r.south <= b.north && r.north >= b.south && (sideways(0) || r.east > 180 && sideways(-360));
  }

  /// Starts loading the place packs of regions in view that aren't loaded:
  /// other downloaded maps from the device and, when streaming and close
  /// enough in, hosted cities from the server. Also those around [near],
  /// where somebody is asking for places, however far out the map is.
  void _loadPacksInView(LatLngBounds bounds, double zoom, {LatLng? near}) {
    final active = _regions.activeRegion?.id;
    final streaming = _streaming(context.read<AppSettings>(), context.read<NetworkGate?>());
    final downloaded = {for (final r in _downloaded) r.id};
    for (final region in _regions.everyMap) {
      if (region.id == active || _requestedPacks.contains(region.id)) continue;
      final asked = near != null && metersFrom(region, near) <= nearbyMeters;
      if (!asked && !_overlaps(region, bounds)) continue;
      final local = downloaded.contains(region.id);
      final stream =
          !local &&
          streaming &&
          (asked || zoom >= _streamPlacesZoom) &&
          region.level == RegionLevel.city &&
          _regions.isHosted(region);
      if (!local && !stream) continue;
      _requestedPacks.add(region.id);
      _loadingPacks.add(region.id);
      final key = _regions.dataKey(region);
      _regions.placesOf(region).then((index) {
        if (!mounted || !_loadingPacks.remove(region.id)) return;
        if (index == null) return setState(() {});
        _otherPacks[region.id] = (region: region, index: index, streamed: !local, key: key);
        if (_view == HomeView.nearest) _findNearest(from: _hitsFrom);
        _updateVisiblePois();
      });
    }
  }

  void _startDrop() {
    _dropping = true;
    _dropTimer?.cancel();
    _dropTimer = Timer(const Duration(milliseconds: 900), () => setState(() => _dropping = false));
  }

  void _toggleCategory(PoiCategory category) {
    Feel.tick();
    setState(() => _categories.contains(category) ? _categories.remove(category) : _categories.add(category));
    if (_view == HomeView.nearest) _findNearest();
    _updateVisiblePois(drop: true);
  }

  /// From the row under the search bar. When there is none of it in sight,
  /// an empty map would say nothing: say where the nearest is.
  Future<void> _filterPlaces(PoiCategory category) async {
    final settings = context.read<AppSettings>();
    if (!settings.showsLayer(MapLayer.places)) settings.showLayer(MapLayer.places, true);
    _toggleCategory(category);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (!_categories.contains(category) || _visiblePois.any((poi) => poi.category == category)) return;
    final from = _mapCentre, packs = placesAround(from), what = category.label.toLowerCase();
    final sides = await bothSides(
      _borders,
      from,
      (where) => nearestIn(packs, from, categories: {category}, where: where),
      (hits) => hits.map((hit) => hit.poi),
    );
    if (!mounted || !_categories.contains(category)) return;
    final hit = (_borderChoice == BorderChoice.cross ? null : sides.here.firstOrNull) ?? sides.anywhere.firstOrNull;
    final tooOld = hit == null && category == PoiCategory.lodging ? _withoutHotels(from) : null;
    messenger.showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 8),
        content: Text(
          hit == null
              ? tooOld?.says() ?? 'No $what on your maps near here.'
              : 'No $what in sight. The nearest is ${formatDistance(hit.meters)} '
                    '${compassTo(from, LatLng(hit.poi.latitude, hit.poi.longitude))}'
                    '${sides.isAcross(hit.poi) ? ', across the border' : ''}.',
        ),
        action: switch (hit) {
          final hit? => SnackBarAction(label: 'Show it', onPressed: () => _focusPoi(hit.poi)),
          null when tooOld?.newer == NewerMap.waiting => SnackBarAction(label: 'Update it', onPressed: _openMyMaps),
          null => null,
        },
      ),
    );
  }

  Future<void> _openLayers() async {
    final regions = _regions;
    final streaming = _streaming(context.read<AppSettings>(), context.read<NetworkGate?>());
    final (_, status) = regionStatus(
      region: regions.activeRegion,
      offline: regions.files.storesOffline,
      updates: regions.updatable,
      streaming: streaming,
      centerRegion: _centerRegion,
    );
    switch (await showLayersSheet(context, mapStatus: status)) {
      case LayersChoice.myMaps when mounted:
        _openMyMaps();
      case LayersChoice.getMaps when mounted:
        _openRegions();
      default:
    }
    // A layer of places may have been switched.
    if (mounted) _updateVisiblePois();
  }

  void _showEveryPlace() {
    setState(_categories.clear);
    _updateVisiblePois(drop: true);
  }

  // ---- Camera ----------------------------------------------------------------

  /// The middle of the map you can see. On a phone that is above the panel;
  /// on a wide screen the panel stands to one side and it is the middle.
  Offset get _eye {
    final screen = MediaQuery.sizeOf(context);
    if (isWideLayout(context) || _drive.active) return screen.center(Offset.zero);
    final top = MediaQuery.paddingOf(context).top + 76;
    return Offset(screen.width / 2, (top + screen.height - _deckHeight.value) / 2);
  }

  /// A phone on its side.
  bool get _isLow => MediaQuery.sizeOf(context).height < 440;

  /// The height of the map you can see above the panel.
  double get _mapRoom => _roomAbove(_fold.folded ? _foldedHeight : _deckHeight.value);

  double _roomAbove(double panel) =>
      MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - panel;

  /// Where the pill with the world, layers and hazards is on a phone.
  bool _toolsRight = true;

  MapButtonsFit _fitIn(double room, {bool kinds = true}) => MapButtonsFit(
    room,
    kinds: kinds,
    zoom: context.read<AppSettings>().zoomButtons || isDesktop,
    tools: widget.onGlobe == null ? 2 : 3,
    wasRight: _toolsRight,
  );

  /// How much of the screen's bottom the folded panel's button takes.
  double get _foldedHeight => MediaQuery.paddingOf(context).bottom + foldedBottom + foldedSize;

  /// How far what sits on the panel comes down when it folds.
  double get _foldDrop => math.max(0, _deckHeight.value - _foldedHeight);

  void _onFold() {
    if (_fold.folded == _wasFolded) return;
    _wasFolded = _fold.folded;
    // Only a panel that leaves too little room for the map's buttons moves or
    // hides them, and only then does folding it change what this screen shows.
    if (mounted && !_fitIn(_roomAbove(_deckHeight.value)).alwaysAll) setState(() {});
  }

  /// How far the wind ring can reach from the pin and stay in view.
  double _ringRoom(bool wide) {
    final screen = MediaQuery.sizeOf(context);
    final top = MediaQuery.paddingOf(context).top + 72;
    final below = wide ? screen.height - _eye.dy : screen.height - _deckHeight.value - _eye.dy;
    final aside = wide ? screen.width - _eye.dx : _eye.dx - 56;
    return math.min(aside, math.min(_eye.dy - top, below)) - 26;
  }

  /// Where you are, unless this is a drill set somewhere else.
  LatLng? get _meOnMap => switch (_answerPlace) {
    (:final at, here: true) => at,
    _ => null,
  };

  /// The address bar shows while the pin still has to find its place.
  bool get _placeSearch => _placeStep == PlaceStep.kind || _placeStep == PlaceStep.pin;

  /// What you are looking at.
  @override
  LatLng get centre => _mapCentre;
  LatLng get _mapCentre => _map.camera.screenOffsetToLatLng(_eye);

  /// Where the camera has to be for [target] to appear at [_eye].
  LatLng _cameraFor(LatLng target, double zoom) {
    final shift = MediaQuery.sizeOf(context).center(Offset.zero) - _eye;
    if (shift == Offset.zero) return target;
    final camera = _map.camera;
    return camera.unprojectAtZoom(camera.projectAtZoom(target, zoom) + shift, zoom);
  }

  /// Whether the place under the ring has to stay there when the panel's
  /// height moves the ring.
  ///
  /// Else the panel goes on about where the ring used to be, and can call a
  /// spot clear with the ring right on a fire. Asking again about the new
  /// place would not do: the answer changes the panel's height once more.
  /// Not when the map itself has moved since: it is looked at anew where
  /// that ends.
  bool get _holdsSpot {
    final seen = _spotSeen, camera = _map.camera;
    return _spot != null &&
        seen != null &&
        seen.zoom == camera.zoom &&
        seen.center == camera.center &&
        _view == HomeView.answer &&
        !_directions.isOpen &&
        !_drive.active &&
        !_answerPlace.here;
  }

  void _onDeckSized() {
    if (!mounted) return;
    if (_drive.active && !_reportPanel) _drivePanel = math.max(_drivePanel, _deckHeight.value);
    if (_draft case final draft? when !_drive.active) {
      // The pin stays on its spot, whatever the panel's height does to where
      // the middle of the map is. A flight on its way there ends with this.
      if (_flight?.isAnimating ?? false) {
        setState(() {});
      } else {
        _map.move(_cameraFor(draft.at, _map.camera.zoom), _map.camera.zoom);
        setState(() {});
      }
    } else if (_openedOn case final opened? when !_drive.active) {
      _map.move(_cameraFor(opened.at, opened.zoom), opened.zoom);
      _updateVisiblePois();
    } else {
      if (_holdsSpot) {
        _map.move(_cameraFor(_spot!, _map.camera.zoom), _map.camera.zoom);
        _spotSeen = _map.camera;
      }
      setState(() {});
    }
  }

  void _onDial(double value) {
    _dial.value = value < 0.02 ? 0 : value;
    _dialHome?.cancel();
    // Placing is about an hour you choose; there it stays put.
    if (_draft != null) return;
    // An hour from now must never be mistaken for now by someone glancing
    // back at the phone.
    _dialHome = Timer(const Duration(seconds: 30), () => _dial.value = 0);
  }

  /// The spot in the middle of the map, or of the city before it has moved.
  LatLng get _mapSpot => _spot ?? widget.openingAt ?? _regions.activeRegion?.center ?? const LatLng(45.42, -75.69);

  /// Where the panel's answer is about: you, when the device knows where
  /// that is, otherwise the spot in the middle of the map. A drill is set
  /// somewhere you may not be, so there you count only if you are in view.
  ({LatLng at, bool here}) get _answerPlace {
    final spot = _mapSpot;
    final fix = _locator.recent(maxAge: const Duration(minutes: 10));
    // A rough fix could be on the wrong side of a cloud's edge.
    if (fix == null || fix.accuracyMeters > 1000) return (at: spot, here: false);
    // Looking at another city, you want to know about that one. Unless you
    // just asked where you are.
    if ((widget.training || !_locator.askedLately) && !_inView(fix.at)) return (at: spot, here: false);
    return (at: fix.at, here: true);
  }

  bool _inView(LatLng at) => _spot != null && _map.camera.visibleBounds.contains(at);

  /// The map no longer shows you in the middle, or doesn't know where you
  /// are: time to offer the location button.
  bool get _awayFromMe {
    final fix = _locator.last;
    if (fix == null || _spot == null || _locator.busy) return true;
    return (_map.camera.latLngToScreenOffset(fix.at) - _eye).distance > 48;
  }

  /// Animated "fly to": eases position and zoom together and briefly zooms
  /// out mid-flight when the hop is long, like a camera pulling back to show
  /// where it's going.
  void _flyTo(LatLng at, double zoom, {Duration duration = const Duration(milliseconds: 1100)}) {
    _openedOn = null;
    final target = _cameraFor(at, zoom);
    if (!Motion.enabledNow(context)) {
      _map.move(target, zoom);
      _updateVisiblePois();
      return;
    }
    _flight?.dispose();
    final start = _map.camera;
    final controller = _flight = AnimationController(vsync: this, duration: duration);
    final distanceKm =
        distanceMeters(start.center.latitude, start.center.longitude, target.latitude, target.longitude) / 1000;
    final pullBack = (math.log(1 + distanceKm) / math.ln10 * 1.2).clamp(0.0, 3.0);
    final curve = CurvedAnimation(parent: controller, curve: Curves.easeInOutCubic);
    controller
      ..addListener(() {
        final t = curve.value;
        final lat = start.center.latitude + (target.latitude - start.center.latitude) * t;
        final lng = start.center.longitude + (target.longitude - start.center.longitude) * t;
        final z = start.zoom + (zoom - start.zoom) * t - pullBack * math.sin(math.pi * t);
        _map.move(LatLng(lat, lng), z);
      })
      ..forward().whenComplete(() {
        if (!mounted) return;
        // The panel may have changed height on the way.
        if (_draft != null || !_drive.active) _map.move(_cameraFor(_draft?.at ?? at, zoom), zoom);
        _updateVisiblePois();
      });
  }

  /// The on-screen zoom buttons. Pinch and the scroll wheel already zoom,
  /// but not every setup has them: a laptop trackpad driving an Android
  /// emulator, a desktop without a wheel, or a gloved hand on a phone.
  void _zoomBy(double delta) {
    final camera = _map.camera;
    // Quick taps add up: while a zoom is still animating, step from where
    // it is heading rather than from wherever the camera is mid-flight.
    final zooming = _flight != null && identical(_flight, _zoomFlight) && _flight!.isAnimating;
    final zoom = ((zooming ? _zoomTarget : camera.zoom)! + delta).clamp(2.0, 19.0);
    _flyTo(_mapCentre, zoom, duration: const Duration(milliseconds: 250));
    _zoomTarget = zoom;
    _zoomFlight = _flight;
    if (delta < 0) _onZoomedOut(zoom);
  }

  /// The airports of the active map.
  List<Poi> get _airports => _pois.filter(categories: const {PoiCategory.airport});

  /// Shares the airports with the hazard sheets (which open above this
  /// screen and can't see it), and how to show one.
  void _publishAirports() {
    final known = context.read<KnownAirports?>();
    if (known == null) return;
    known.value = _airports;
    known.open = _focusPoi;
  }

  /// The hazards the map shows now: live, verified or allowed unverified,
  /// and in the chosen categories.
  List<Hazard> _shownHazards() => _trip.shownHazards();

  // ---- Placing an incident ---------------------------------------------------

  /// The Report button, wherever it is: on the panel, on the road, or R.
  void _report() => _drive.active ? _reportFromTheRoad() : _startPlacing();

  /// A report from the map: at the spot that was pressed, or where you are,
  /// or wherever the pin is put.
  /// [anywhere]: where you are counts even if the map shows somewhere else.
  void _startPlacing({LatLng? at, bool anywhere = false}) {
    _comeForward();
    // Asked for again before a position is too old to be where it happened.
    if (!widget.training) unawaited(_locator.keepFresh(maxAge: const Duration(minutes: 1)));
    _placeAnywhere = anywhere;
    _beginReport(_whereToStart(at));
    // An hour on: a cloud that has only just started has no shape to see.
    _dial.value = dialTurn(const Duration(hours: 1));
    _showStart();
  }

  /// Asked for on the home screen, where nobody chose a place on the map.
  bool _placeAnywhere = false;

  ReportStart _whereToStart([LatLng? pressed]) => ReportStart.onMap(
    centre: _mapCentre,
    zoom: _map.camera.zoom,
    now: DateTime.now(),
    inView: _placeAnywhere ? (_) => true : _inView,
    pressed: pressed,
    fix: _locator.last,
  );

  /// Brings the map to where the report starts, close enough to see the
  /// street it is in.
  void _showStart() {
    final start = _placeStart;
    // Already there: it is the middle of the map.
    if (start == null || (start.spot == ReportSpot.pin && start.accuracy == null && !start.chosen)) return;
    final zoom = start.quick ? math.max(_map.camera.zoom, ReportStart.streetZoom) : _map.camera.zoom;
    _flyTo(start.at, zoom, duration: const Duration(milliseconds: 600));
  }

  /// Whether Report is asking someone on wheels. Nobody on foot or in a train
  /// is held up by a jam.
  bool get _reportsTraffic =>
      _drive.active &&
      switch (_drive.track?.plan.mode) {
        TravelMode.car || TravelMode.bike => true,
        _ => false,
      };

  /// On the road the spot is where you were when you pressed Report: by the
  /// time you have picked what it was, it is behind you.
  void _reportFromTheRoad() {
    _comeForward();
    _placeAnywhere = false;
    final puck = _puck.value;
    _beginReport(
      puck == null ? _whereToStart() : ReportStart(puck.at, _drive.preview ? ReportSpot.preview : ReportSpot.road),
    );
    // Left alone, the way on comes back: it matters more.
    _placeDone = Timer(const Duration(seconds: 20), () {
      if (mounted && _placeStep == PlaceStep.kind) _stopPlacing();
    });
  }

  void _beginReport(ReportStart start) {
    if (_draft case final last?) _disposeSoon(last);
    _placeDone?.cancel();
    Feel.tick();
    setState(() {
      _draft = ReportDraft(at: start.at)..addListener(_onDraft);
      _reportPanel = true;
      _placeStep = PlaceStep.kind;
      _placeStart = start;
      _placeQuick = start.quick;
      _placed = null;
      _placeWindKey = null;
      _placeType = null;
    });
    _dialHome?.cancel();
  }

  /// A position came in while the tiles were up and nobody had moved the
  /// pin: that is where you are after all.
  void _startWhereYouAre() {
    final draft = _draft;
    final from = _placeStart;
    if (draft == null || from == null || _drive.active) return;
    final placing = _placeStep == PlaceStep.pin || _placeStep == PlaceStep.details;
    if (_placeStep != PlaceStep.kind && !(_placeAnywhere && placing)) return;
    if (from.chosen || from.spot != ReportSpot.pin) return;
    final start = _whereToStart();
    // Better than the middle of a map that nobody was looking at.
    if (!start.quick && !(_placeAnywhere && start.accuracy != null)) return;
    _placeStart = start;
    _placeQuick = start.quick && _placeStep == PlaceStep.kind;
    draft.update(() => draft.at = start.at);
    _showStart();
  }

  /// The pin was moved by hand, by the map or by an address: from here on
  /// they say when it is right.
  void _movePin(LatLng to) {
    final draft = _draft;
    if (draft == null) return;
    _placeStart = null;
    _placeQuick = false;
    // It covers Report, and the pin is where they want it.
    _findingYou?.close();
    if (_placeStep == PlaceStep.sending) _placeStep = PlaceStep.pin;
    draft.update(() => draft.at = to);
  }

  void _stopPlacing() {
    final draft = _draft;
    _placeDone?.cancel();
    _placeAnywhere = false;
    if (draft == null) return;
    _placeWindTimer?.cancel();
    setState(() {
      _draft = null;
      _placeStart = null;
      _fetchingPlaceWind = false;
    });
    _dial.value = 0;
    _disposeSoon(draft);
  }

  /// Disposes a finished draft after the panel that is still sliding away
  /// has let go of it.
  void _disposeSoon(ReportDraft draft) {
    draft.removeListener(_onDraft);
    Timer(const Duration(milliseconds: 600), () {
      draft.dispose();
      if (!mounted || _draft != null) return;
      _reportPanel = false;
      _onDeckSized();
    });
  }

  /// The draft changed: the kind, the wind, the time, or anything on the
  /// form. The map draws it, and a new kind or time wants its own wind.
  void _onDraft() {
    final draft = _draft;
    if (draft == null || !mounted) return;
    setState(() {});
    if (draft.type != _placeType) {
      _placeType = draft.type;
      // A tsunami's wave rings span hundreds of kilometres.
      if (draft.type == HazardType.tsunami && _map.camera.zoom > 7) {
        _flyTo(draft.at, 7, duration: const Duration(milliseconds: 600));
      }
    }
    _schedulePlaceWind();
  }

  /// Whether your drives tell others how fast the road is. Asked once.
  Future<void> _askToShareSpeed() async {
    final answer = await askToShareSpeed(context);
    if (answer != null) _trip.settings.shareSpeed = answer;
  }

  void _onPlaceStep(PlaceStep step) {
    setState(() {
      // Looking at the pin or the form is taking over from the countdown.
      if (step == PlaceStep.pin || step == PlaceStep.details) _placeQuick = false;
      _placeStep = step;
    });
    // On the road nobody watches a countdown: it goes at once, and can be
    // taken back for some seconds after.
    if (step == PlaceStep.sending && _drive.active) unawaited(_reportPlaced());
  }

  /// Files the draft: every report goes through here. [atOnce] is for when
  /// there may be no later: the screen is going away.
  Future<void> _reportPlaced({bool atOnce = false}) async {
    final draft = _draft;
    // One at a time, except that leaving doesn't wait for the wind.
    if (draft == null || (_filing && !(atOnce && !draft.sending))) return;
    final step = _placeStep;
    _filing = true;
    try {
      // A cloud without its wind says half as much. It is usually here long
      // before the ring has run out; past that it isn't worth holding up.
      if (_placeWind case final wind? when !draft.withWind && !atOnce) {
        await wind.timeout(const Duration(seconds: 3), onTimeout: () {});
        // Cancelled, adjusted or already gone in the meantime.
        if (!mounted || !identical(_draft, draft) || _placeStep != step || draft.sending) return;
      }
      final reported = await draft.submit(
        _hazardRepo,
        from: _hazardRepo.isSandbox ? null : _locator.last?.at,
        road: switch (draft.type) {
          final type? => _trip.roadAt(type, draft.at),
          null => const {},
        },
      );
      if (reported == null) return;
      Feel.done();
      if (mounted && _drive.active) setState(() => _cheer = reported);
      // Only now does it count in a drill: the pin can be put away unused.
      TrainingHooks.report(PlacedIncident(reported.type, draft.at));
      if (!mounted || !identical(_draft, draft)) return;
      setState(() {
        _placed = _placeQuick ? reported : null;
        _placedBefore = _hazardRepo.othersWhoReported(reported);
        _placeStep = PlaceStep.reported;
      });
      // It took two taps; it shouldn't take a third to be rid of.
      if ((_placeQuick || _drive.active) && !MediaQuery.accessibleNavigationOf(context)) {
        _placeDone?.cancel();
        _placeDone = Timer(const Duration(seconds: 6), () {
          if (mounted && identical(_draft, draft)) _stopPlacing();
        });
      }
    } finally {
      _filing = false;
    }
  }

  /// The screen is about to change under a report: what was on its way goes,
  /// and the rest is put away.
  void _finishReport() {
    if (_draft == null) return;
    if (_placeStep == PlaceStep.sending) unawaited(_reportPlaced(atOnce: true));
    _stopPlacing();
  }

  void _takeBackPlaced() {
    final placed = _placed;
    if (placed == null) return;
    _stopPlacing();
    takeBackReport(ScaffoldMessenger.of(context), _hazardRepo, placed, justNow: true);
  }

  /// "Add a reading instead": the same spot, with a number.
  void _readingInstead() {
    final at = _draft?.at ?? _mapCentre;
    _stopPlacing();
    showAddSampleSheet(context, latitude: at.latitude, longitude: at.longitude);
  }

  /// Fetches the wind at the pin once the map stops moving, for types that
  /// drift. Never over a wind set by hand, and never when that is switched
  /// off or offline: the ring then asks for it.
  void _schedulePlaceWind() {
    final draft = _draft;
    _placeWindTimer?.cancel();
    if (draft == null || draft.windByHand || !(draft.type?.spreadsWithWind ?? false)) return;
    // A drill has its own weather: today's forecast could blow the other way.
    if (_hazardRepo.isSandbox) {
      final wind = _hazardRepo.sandboxWind;
      if (wind != null && !draft.withWind) draft.offerWind(wind);
      return;
    }
    final gate = context.read<NetworkGate?>();
    if (!context.read<AppSettings>().fetchWind || (gate != null && !gate.online)) return;
    // Wind changes over tens of kilometres, not metres: one fetch per
    // tenth of a degree, and per hour of a planned release.
    final key =
        '${(draft.at.latitude * 10).round()},${(draft.at.longitude * 10).round()},'
        '${draft.startsAt?.toUtc().toIso8601String().substring(0, 13)}';
    if (key == _placeWindKey) return;
    Future<void> fetch() async {
      _placeWindKey = key;
      setState(() => _fetchingPlaceWind = true);
      final wind = await windFor(gate, draft.at, draft.startsAt);
      if (!mounted || !identical(_draft, draft)) return;
      setState(() => _fetchingPlaceWind = false);
      // The pin or the time moved on while this was on its way.
      if (key == _placeWindKey && wind != null) draft.offerWind(wind);
    }

    void start() {
      final running = fetch();
      _placeWind = running;
      running.whenComplete(() {
        if (identical(_placeWind, running)) _placeWind = null;
      });
    }

    // A report on its way out can't wait for the map to settle.
    if (_placeQuick) {
      start();
    } else {
      _placeWindTimer = Timer(const Duration(milliseconds: 700), start);
    }
  }

  /// Address search for the pin: streets and crossings, then named places and
  /// businesses.
  Future<List<AddressResult>> _searchOffline(String query) async {
    final near = _mapCentre;
    return [
      ...await _trip.finder.streets(query, near: near, map: _regions.activeRegion),
      ...placeResults(_pois.pois, query, near: near),
      ...(await _trip.finder.businesses(query, near: near, map: _regions.activeRegion)).take(5),
    ];
  }

  /// Full addresses, or null (no online search) in offline mode and in
  /// training, which never sends anything anywhere.
  Future<List<AddressResult>> Function(String)? get _searchOnline => widget.training || !_trip.finder.online
      ? null
      : (query) => _trip.finder.addresses(query, near: _map.camera.center);

  /// What a search counts from: you, wherever the map is looking. Without a
  /// position that is home, and without a home the middle of the map. A rough
  /// position will do, as it only puts places in order.
  ({LatLng at, SearchFrom from}) get _searchPlace {
    if (widget.training) return (at: _answerPlace.at, from: _answerPlace.here ? SearchFrom.you : SearchFrom.map);
    final fix = _locator.recent(maxAge: const Duration(minutes: 30));
    if (fix != null && fix.accuracyMeters <= 5000) return (at: fix.at, from: SearchFrom.you);
    final home = context.read<SavedPlaces?>()?.home;
    return home == null ? (at: _mapCentre, from: SearchFrom.map) : (at: home.at, from: SearchFrom.home);
  }

  /// The places of the map on screen are sorted from there too, unless that
  /// is off this map: looking at another city, you want what is in it.
  LatLng get _searchPlacesNear {
    final at = _searchPlace.at, map = _regions.activeRegion;
    return map == null || map.contains(at.latitude, at.longitude) ? at : _mapCentre;
  }

  /// Where a search for somewhere to go looks, closest to you first.
  SearchGround _searchGround() {
    // Asks for nothing: only a position that is allowed already is renewed.
    _findYouQuietly();
    final (at: near, :from) = _searchPlace;
    return SearchGround(
      finder: _trip.finder,
      near: near,
      from: from,
      map: _mapFor(near) ?? _regions.activeRegion,
      online: !widget.training,
    );
  }

  /// An address was found: shows it, and what can be done with it.
  void _openAddress(AddressResult hit) {
    _flyTo(hit.point, math.max(_map.camera.zoom, 16));
    _openPointMenu(hit.point, title: hit.title, address: hit.subtitle, hours: hit.hours);
  }

  /// Asks where home or work is, and remembers it.
  Future<void> _setPlace(PlaceKind kind) async {
    final found = await PlaceFinderScreen.open(
      context,
      title: kind == PlaceKind.home ? 'Where is home?' : 'Where do you work?',
      ground: _searchGround(),
      index: _pois,
      saved: false,
    );
    if (found == null || !mounted) return;
    context.read<SavedPlaces?>()?.save(SavedPlace(kind: kind, name: kind.label, at: found.at, address: found.label));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${kind.label} is ${found.label}.'),
        persist: false,
        action: SnackBarAction(label: 'Go there', onPressed: () => _openDirections(found.at, kind.label)),
      ),
    );
  }

  // ---- Stops -----------------------------------------------------------------

  Future<void> _findStop() async {
    final stop = await PlaceFinderScreen.open(
      context,
      title: 'Add a stop',
      ground: _searchGround(),
      index: _pois,
    );
    if (stop != null && mounted) await _addStop(stop);
  }

  Future<void> _addStop(TripStop stop) async {
    void say(String words) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
    if (_directions.isFull) return say('A trip can go to ${Directions.maxPlaces} places. Take one out first.');
    if (_directions.places.any((p) => p.at == stop.at)) return say('${stop.label} is on this trip already.');
    final there = await _trip.addStop(stop);
    if (mounted && !there) say('There is no way to ${stop.label} on this map, so the trip is as it was.');
  }

  /// The places still ahead in another order, or one of them left out.
  Future<void> _change(Future<bool> trip) async {
    if (!await trip && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('There is no way in that order on this map, so the trip is as it was.')),
      );
    }
  }

  /// Keyboard shortcuts for desktop: the same actions as the buttons.
  /// Letters are ignored while a text field has focus, so typing "l" in a
  /// search never jumps the map.
  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    VoidCallback unlessTyping(VoidCallback action) => () {
      if (!typingInTextField) action();
    };
    return {
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): _searchByKey,
      const SingleActivator(LogicalKeyboardKey.equal): unlessTyping(() => _zoomBy(1)),
      const SingleActivator(LogicalKeyboardKey.equal, shift: true): unlessTyping(() => _zoomBy(1)),
      const SingleActivator(LogicalKeyboardKey.numpadAdd): unlessTyping(() => _zoomBy(1)),
      const SingleActivator(LogicalKeyboardKey.minus): unlessTyping(() => _zoomBy(-1)),
      const SingleActivator(LogicalKeyboardKey.numpadSubtract): unlessTyping(() => _zoomBy(-1)),
      const SingleActivator(LogicalKeyboardKey.keyL): unlessTyping(_goToMyLocation),
      const SingleActivator(LogicalKeyboardKey.keyR): unlessTyping(() {
        if (_draft == null) _report();
      }),
    };
  }

  void _onLocatorChanged() {
    if (!mounted) return;
    _openWhereYouAre();
    _startWhereYouAre();
    setState(() {});
  }

  /// The map opens where it was left. When you turn out to be somewhere else
  /// and haven't touched it yet, it comes to you, if there is a map of there.
  void _openWhereYouAre() {
    final fix = _locator.recent();
    if (fix == null || _openedOn == null || _spot == null || widget.training || _locator.askedLately) return;
    if (_drive.active || _draft != null || _directions.isOpen || fix.accuracyMeters > 1000 || _inView(fix.at)) return;
    final streaming = _streaming(context.read<AppSettings>(), context.read<NetworkGate?>());
    if (streaming || _mapFor(fix.at) != null) _flyTo(fix.at, 14);
  }

  /// Warnings are about where you are, so the app has to know that without
  /// being asked. Only in front, and only once location is allowed.
  void _findYouQuietly() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (widget.training || (state != null && state != AppLifecycleState.resumed)) return;
    // A trip that starts somewhere else waits for you to get there.
    unawaited(_locator.keepFresh(maxAge: Duration(minutes: _directions.start == null ? 5 : 1)));
  }

  /// The location button: find the device (asking for whatever is needed
  /// on the way) and fly there, close enough to see the whole error circle.
  Future<void> _goToMyLocation() async {
    if (_locator.busy) return;
    final fix = await locateMe(context, _locator);
    if (fix == null || !mounted) return;
    TrainingHooks.report(const FoundMyLocation());
    _settleHere();
    // A GPS fix: street level. A rough one: wide enough to show its circle
    // (about 16 at 100 m, one zoom level out per doubling).
    final fitZoom = (16 - math.log(math.max(fix.accuracyMeters, 100) / 100) / math.ln2).clamp(9.0, 17.0);
    _flyTo(fix.at, fix.approximate ? fitZoom : math.max(_map.camera.zoom, math.min(fitZoom, 16.5)));
  }

  /// Where the last zoom-button animation ([_zoomFlight]) is heading.
  double? _zoomTarget;
  AnimationController? _zoomFlight;

  // ---- Actions ---------------------------------------------------------------

  void _runRadar() {
    if (_radarRunning) return;
    Feel.firm();
    if (!Motion.enabledNow(context)) {
      _showNearest();
      return;
    }
    // Read while the radar turns.
    _borders.around(_meOnMap ?? _mapCentre, 20000).ignore();
    setState(() => _radarRunning = true);
  }

  void _showNearest({LatLng? from}) {
    setState(() {
      _radarRunning = false;
      _view = HomeView.nearest;
      _nearestCrosses = null;
      _hitsAcross = 0;
      _findNearest(from: from);
    });
  }

  /// The places around [at], from every map that has them: the same ones
  /// the pins come from.
  @override
  List<PlacePack> placesAround(LatLng at) {
    final streaming = _streaming(context.read<AppSettings>(), context.read<NetworkGate?>());
    return packsNear([
      if (_regions.activeRegion case final active?) (region: active, index: _pois),
      for (final pack in _otherPacks.values)
        if (streaming || !pack.streamed) (region: pack.region, index: pack.index),
    ], at);
  }

  /// Whether places around [at] are still being read or fetched.
  bool _lookingAround(LatLng at) =>
      _regions.everyMap.any((r) => _loadingPacks.contains(r.id) && metersFrom(r, at) <= nearbyMeters);

  // ---- Borders (see lib/borders/) ---------------------------------------------

  BorderWatch get _borders => _trip.borders;

  BorderChoice get _borderChoice => context.read<AppSettings>().borders;

  /// Your answer on the Nearest card, until you leave it.
  bool? _nearestCrosses;

  /// The places on the Nearest card that are across a border, and how many
  /// were found before leaving any out.
  bool Function(Poi)? _hitAcross;
  int _hitsAcross = 0;

  /// The one kind of place that is only closer across the border.
  PoiCategory? _acrossOnly;

  /// What the way out has to say about a border.
  _WayOutBorder? _wayOutBorder;

  /// Lists what is nearest: to you while you are on the screen, otherwise
  /// to the spot you moved the map to. [from] keeps the spot it was about.
  void _findNearest({LatLng? from}) {
    final fix = _locator.recent(maxAge: const Duration(minutes: 10));
    final bounds = _map.camera.visibleBounds;
    final at = _hitsFrom = from ?? (fix != null && bounds.contains(fix.at) ? fix.at : _mapCentre);
    _loadPacksInView(bounds, _map.camera.zoom, near: at);
    final packs = placesAround(at);
    List<PoiHit> find(bool Function(Poi)? where) => nearestIn(packs, at, categories: _categories, where: where);
    // Shown at once; what is across a border goes a moment later, or before
    // the radar has finished its turn.
    final search = ++_nearestSearch;
    if (_hits.isEmpty || _hitsAcross == 0) {
      _hits = find(null);
      _hitAcross = null;
    }
    bothSides(_borders, at, find, (hits) => hits.map((hit) => hit.poi)).then((found) {
      if (!mounted || search != _nearestSearch) return;
      setState(() {
        _hitAcross = found.isAcross;
        _hitsAcross = found.anywhere.where((hit) => found.isAcross(hit.poi)).length;
        final kinds = {
          for (final hit in found.anywhere)
            if (found.isAcross(hit.poi)) hit.poi.category,
        };
        _acrossOnly = _hitsAcross == 1 ? kinds.single : null;
        final crosses = _nearestCrosses ?? _borderChoice == BorderChoice.cross;
        _hits = crosses ? found.anywhere : found.here;
      });
    });
  }

  int _nearestSearch = 0;

  void _chooseNearestSide(bool crosses) {
    Feel.tick();
    _nearestCrosses = crosses;
    setState(() => _findNearest(from: _hitsFrom));
  }

  Region? _mapFor(LatLng point) => _trip.mapFor(point);
  Region? get _routeMap => _trip.routeMap;

  /// No map to find a way on at [at]: the area around it can be had.
  void _needsMap(String what, LatLng at) {
    // Its map may be on the way, or have stopped there.
    final coming = [
      for (final map in _regions.deviceRegions)
        if (map is! SavedArea && map.contains(at.latitude, at.longitude))
          if (_regions.isUnfinished(map) ||
              _regions.stateOf(map).phase == RegionPhase.downloading ||
              _regions.stateOf(map).phase == RegionPhase.preparing)
            map,
    ].firstOrNull;
    final stopped = coming != null && _regions.isUnfinished(coming);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (coming) {
          null => '$what the map of that area on this device.',
          final map when stopped => '$what the map of ${map.name}, and that is not all here yet.',
          final map => '$what the map of ${map.name}, which is still on its way.',
        }),
        persist: false,
        duration: const Duration(seconds: 8),
        action: switch (coming) {
          final map? when stopped && !_regions.offlineMode => SnackBarAction(
            label: 'Get the rest',
            onPressed: () => _regions.download(map),
          ),
          null when _canSaveAreas => SnackBarAction(label: 'Save area', onPressed: () => _saveArea(at)),
          null => SnackBarAction(label: 'Get maps', onPressed: _openRegions),
          _ => SnackBarAction(label: 'My maps', onPressed: _openRegions),
        },
      ),
    );
  }

  bool get _canSaveAreas => !widget.training && _regions.files.storesOffline;

  /// How to get the streets that the directions asked for are missing.
  Widget? _streetsNote() {
    final to = _directions.destination;
    if (_routeMap == null || to == null || _directions.error == null || _directions.busy) return null;
    final map = _regions.byId(_routeMap!.id) ?? _routeMap!;
    if (_regions.streetsHere(map)) return null;
    if (map is SavedArea || map.sources.isNotEmpty && _canSaveAreas) {
      final state = _regions.stateOf(map);
      if (state.phase == RegionPhase.updating) {
        return DeckNote(
          icon: Icons.downloading_rounded,
          text: 'Getting the streets: ${formatBytes(state.received)} of ${formatBytes(state.total)}.',
        );
      }
      return _regions.updateAvailable(map)
          ? DeckNote(
              icon: Icons.download_rounded,
              text: switch (_regions.updateError(map)) {
                final error? => 'They did not come: $error.',
                null => '${map.name} can have them: ${formatBytes(_regions.updateSizeOf(map))} to download.',
              },
              action: _regions.updateError(map) == null ? 'Get them' : 'Try again',
              onAction: () => _regions.update(map),
            )
          : DeckNote(
              icon: Icons.cloud_off_rounded,
              text: '${map.name} can have them when you are online.',
            );
    }
    if (!_canSaveAreas) {
      return const DeckNote(icon: Icons.location_city_rounded, text: 'City maps come with them.');
    }
    return DeckNote(
      icon: Icons.download_for_offline_outlined,
      text: 'Save the area around it, and directions there work with no connection.',
      action: 'Save area',
      onAction: () => _saveArea(to),
    );
  }

  /// The streets that directions were waiting for have come.
  void _planWithNewStreets() {
    final to = _directions.destination;
    if (to == null || _directions.busy || _directions.plan != null) return;
    if (_routeMap == null || _trip.routeMapHadStreets) return;
    if (_mapFor(to) case final map? when _regions.streetsHere(map)) {
      _openDirections(to, _directions.destinationLabel, by: _directions.mode, border: _wayOutBorder);
    }
  }

  void _closeNearest() => setState(_leaveNearest);

  void _leaveNearest() {
    _view = HomeView.answer;
    // Not among the kinds above the map: nothing there would switch it off.
    if (_categories.remove(PoiCategory.parking)) scheduleMicrotask(_updateVisiblePois);
  }

  /// Where you are, asking for a position if the last one is old. Null when
  /// there is none, or it is off the active map, or off [map].
  Future<LatLng?> _whereYouAre([Region? map]) async {
    // A drill is about its own spot, wherever you are playing it.
    return widget.training ? _answerPlace.at : _trip.whereYouAre(map);
  }

  bool _findingWayOut = false;

  /// Directions, by car, to the closest place no hazard reaches.
  ///
  /// Closest to you, not to the middle of the map: the route starts at your
  /// position. Without one, or when it is off this map, both use the map's
  /// middle: no road here starts from a position in another city.
  ///
  /// On your side of the border, unless [crossing] or Settings says you may
  /// go over it, or only the other side is clear.
  Future<void> _wayOut({bool? crossing}) async {
    if (_findingWayOut) return;
    _findingWayOut = true;
    final messenger = ScaffoldMessenger.of(context);
    final waiting = widget.training || _locator.recent() != null
        ? null
        : messenger.showSnackBar(
            const SnackBar(content: Text('Finding where you are…'), duration: Duration(seconds: 15)),
          );
    final LatLng? here;
    final fix = _locator.recent();
    try {
      here = await _whereYouAre(fix == null ? null : _mapFor(fix.at));
    } finally {
      _findingWayOut = false;
      waiting?.close();
    }
    if (!mounted) return;
    final from = here ?? _mapSpot;
    final map = _mapFor(from);
    if (map == null) return _needsMap('A way out needs', from);
    final places = await _readPlacesOf(map);
    if (!mounted) return;
    final hazards = _allHazards(), now = DateTime.now();
    final sides = await bothSides<Poi?>(
      _borders,
      from,
      (where) => wayOutFrom(from, places.pois, hazards, now: now, where: where),
      (poi) => [?poi],
    );
    if (!mounted) return;
    final mayCross = crossing ?? _borderChoice == BorderChoice.cross;
    final poi = mayCross ? sides.anywhere : sides.here ?? sides.anywhere;
    if (poi == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Nowhere on this map stays clear for the next six hours. Get indoors, or head for its edge.'),
        ),
      );
      return;
    }
    Feel.firm();
    final across = sides.isAcross(poi);
    _openDirections(
      poi.wayIn,
      poi.title,
      viewCenter: from,
      by: TravelMode.car,
      border: sides.here == null
          ? _WayOutBorder.onlyAcross
          : across
          ? _WayOutBorder.across
          : identical(sides.here, sides.anywhere)
          ? null
          : crossing == null && _borderChoice == BorderChoice.ask
          ? _WayOutBorder.asking
          : _WayOutBorder.stayed,
    );
  }

  /// The border's line on the route card.
  Widget? _routeBorderNote() => switch (_wayOutBorder) {
    null => null,
    _WayOutBorder.onlyAcross => const DeckNote(
      icon: Icons.flag_rounded,
      text: 'Nowhere on this side stays clear. This is across the border: check that you can cross.',
    ),
    final border => BorderNote(
      route: true,
      across: 1,
      crossing: border == _WayOutBorder.across,
      asking: border == _WayOutBorder.asking,
      onChoose: (cross) {
        if (!cross && border == _WayOutBorder.asking) {
          Feel.tick();
          return setState(() => _wayOutBorder = _WayOutBorder.stayed);
        }
        _wayOut(crossing: cross);
      },
    ),
  };

  /// The places of [map], a downloaded one that needn't be in view, or null
  /// before [_readPlacesOf] it.
  PoiIndex? _placesOf(Region? map) => map?.id == _regions.activeRegion?.id ? _pois : _otherPacks[map?.id]?.index;

  Future<PoiIndex> _readPlacesOf(Region map) async {
    if (_placesOf(map) case final places?) return places;
    final key = _loadedKey, dataKey = _regions.dataKey(map), index = await _regions.placesOf(map);
    if (index == null) return PoiIndex.empty;
    // Not if the maps changed meanwhile: this may be one that is gone.
    if (mounted && key == _loadedKey) {
      _requestedPacks.add(map.id);
      _otherPacks[map.id] = (region: map, index: index, streamed: false, key: dataKey);
    }
    return index;
  }

  void _focusPoi(Poi poi) {
    TrainingHooks.report(OpenedPlace(poi.category));
    // Remember the view before flying to the place: it is where a route
    // starts when the device has no location of its own.
    final viewBefore = _mapCentre;
    final from = _answerPlace.here ? _answerPlace.at : viewBefore;
    setState(() => _highlightedPoi = poi.id);
    _flyTo(LatLng(poi.latitude, poi.longitude), math.max(_map.camera.zoom, 15));
    final airports = poi.category == PoiCategory.airport ? _airports : const <Poi>[];
    final allImpacts = airportImpacts(_shownHazards().real, airports);
    final impacts = [
      for (final impact in allImpacts)
        if (impact.airport.id == poi.id) impact,
    ];
    final alternative = impacts.isEmpty ? null : nearestClearAirport(poi, airports, allImpacts);
    showPlaceSheet(
      context,
      poi,
      meters: distanceMeters(from.latitude, from.longitude, poi.latitude, poi.longitude),
      onDirections: () => _openDirections(poi.wayIn, poi.title, viewCenter: viewBefore),
      onAddStop: _directions.isOpen ? () => _addStop(TripStop(poi.wayIn, poi.title)) : null,
      impacts: impacts,
      alternative: alternative,
      onAlternative: alternative == null ? null : () => _focusPoi(alternative),
    ).whenComplete(() {
      if (mounted) setState(() => _highlightedPoi = null);
    });
    // Make sure the focused place is drawn even if its category is hidden.
    if (!_visiblePois.contains(poi)) setState(() => _visiblePois = [..._visiblePois, poi]);
  }

  // ---- Weather ---------------------------------------------------------------

  /// The official alerts. A drill puts its own in the place of the real ones
  /// (DrillWeather).
  late final WeatherAlerts? _weather = context.read<WeatherAlerts?>();

  /// Looks for a dangerous warning nobody has been told about.
  void _onWeather() {
    if (!mounted || widget.training) return;
    final weather = _weather, me = _meOnMap, notifications = context.read<Notifications?>();
    if (weather == null || me == null || notifications == null) return;
    tellAboutWeather(
      weather: weather,
      me: me,
      notifications: notifications,
      state: WidgetsBinding.instance.lifecycleState,
      now: DateTime.now(),
      clock: (t) => formatClock(context, t),
      explain: () {
        // Not on top of the warning about the same thing: after it.
        _askToNotify = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _onWarningShow());
      },
    );
  }

  bool _askToNotify = false;
  late final AppLifecycleListener _comeBack;

  // ---- The warning that fills the screen ---------------------------------------

  /// Shows it, and sends it to its line on the panel.
  late final _warningShow = WarningShow(this);

  /// What has been warned about. A drill forgets it at the end, and never
  /// writes it down among the real ones.
  late final _warningLog = widget.training
      ? WarningLog()
      : WarningLog(context.read<AppSettings>().warningsGiven, (given) {
          if (mounted) context.read<AppSettings>().warningsGiven = given;
        });

  /// Warns about what is new where you are, if this is a moment for it. When
  /// it isn't, it stays new, and the next look finds it again.
  ///
  /// [outlook] and [alerts] are about [you]. With the map on another place
  /// ([away]) it comes along, and only for what does reach you. Called while
  /// building: the showing starts after the frame.
  void _lookForWarning(LatLng you, Outlook outlook, List<WeatherAlert> alerts, {bool away = false}) {
    final current = warningsFor(
      outlook,
      alerts,
      isMine: _hazardRepo.isMine,
      direction: (t) => compassTo(you, LatLng(t.hazard.latitude, t.hazard.longitude)),
      clock: (t) => formatClock(context, t),
    );
    _warningLog.stillOn(current);
    final warning = _warningLog.next(current);
    if (warning == null || _warningShow.playing) return;
    // Under the intro it would be spent on nobody, over a form or a page in
    // the way, and with the menu open its line is covered.
    final state = WidgetsBinding.instance.lifecycleState;
    if (IntroOverlay.covers(context) ||
        _touring ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    // Behind the globe nobody would see it, and it would count as given. The
    // map comes to the front, and the look that follows finds it again: once
    // for each, or a half-made report, which it waits for, would keep the
    // globe away. Only to know something, nobody is taken away from what
    // they look at.
    if (widget.link case final link? when link.covered) {
      if (warning.level != WarningLevel.notice && !warning.subjects.contains(_cameForwardFor)) {
        _cameForwardFor = warning.subject;
        WidgetsBinding.instance.addPostFrameCallback((_) => link.comeForward());
      }
      return;
    }
    if (_draft != null || _radarRunning || _menu.isOpen) return;
    // What you only need to know waits until you are looking around again.
    final busy = away || _drive.active || _directions.isOpen || _view != HomeView.answer;
    if (busy && warning.level == WarningLevel.notice) return;
    _warningLog.give(current, outlook.now);
    _warningDue = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _warningDue = false;
      if (!mounted) return;
      // The panel says what is so now, as the warning does.
      if (_draft == null) _dial.value = 0;
      if (away) {
        _settleHere();
        _flyTo(you, math.max(_map.camera.zoom, 14));
      }
      _warningShow.start(warning, animate: Motion.enabledNow(context), driving: _drive.active);
    });
  }

  /// The [Warning.subject] this screen last came forward for.
  String? _cameForwardFor;

  /// One starts as soon as this frame is done.
  bool _warningDue = false;

  void _onWarningShow() {
    if (!mounted || _warningDue || _warningShow.playing || !_askToNotify) return;
    _askToNotify = false;
    final settings = context.read<AppSettings>();
    if (settings.notificationPermissionAsked) return;
    settings.notificationPermissionAsked = true;
    context.read<Notifications?>()?.requestPermission();
  }

  /// Where the map shows, between the bar at the top and the panel.
  Rect _warningRoom() {
    final screen = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    // The next turn stays in sight.
    final banner = _drive.active ? 116.0 : 0.0;
    return isWideLayout(context)
        ? Rect.fromLTRB(deckWideWidth + 32, safe.top + 12 + banner, screen.width - 16, screen.height - 16)
        : Rect.fromLTRB(0, safe.top + 8 + banner, screen.width, screen.height - _deckHeight.value + 24);
  }

  /// The middle of the panel's top, for a panel without a line about it.
  Offset _warningFallback() {
    final screen = MediaQuery.sizeOf(context);
    final middle = isWideLayout(context) ? 16 + deckWideWidth / 2 : screen.width / 2;
    return Offset(middle, screen.height - math.max(40, _deckHeight.value - 96));
  }

  void _openWeather() {
    if (_weather case final weather?) {
      TrainingHooks.report(const OpenedAlerts());
      showWeatherSheet(context, weather, _answerPlace.at);
    }
  }

  // ---- Hazards ---------------------------------------------------------------

  /// Someone confirmed one of our reports: say thank you, with the badge of
  /// the rank it helps build.
  void _onThanks() {
    final thanks = _hazardRepo.thanks.value;
    if (thanks == null || !mounted) return;
    final tier = Tier.of(_hazardRepo.myRecord);
    final people = thanks.confirmations == 1 ? 'Someone' : '${thanks.confirmations} people';
    // In front, the snackbar below says it; otherwise the system does.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      context.read<Notifications?>()?.show(
        NoticeKind.thanks,
        title: '$people confirmed your ${thanks.hazard.type.label.toLowerCase()} report',
        body: 'Thank you for reporting. Your reports now count ${thanks.multiplier.toStringAsFixed(1)}×.',
      );
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        // A message with a button stays until swiped away unless told not to,
        // and this one lies over "Way out".
        persist: false,
        content: Row(
          children: [
            AchievementBadge(
              icon: tier.icon,
              color: tier.color,
              size: 36,
              celebrate: true,
              animate: Motion.enabledNow(context),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '$people confirmed your ${thanks.hazard.type.label.toLowerCase()} report. Thank you! '
                'Your reports now count ${thanks.multiplier.toStringAsFixed(1)}×.',
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'See',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyReportingScreen())),
        ),
      ),
    );
  }

  Future<void> _openHazards() async {
    final hazard = await showHazardsSheet(
      context,
      from: _mapCentre,
      about: _answerPlace.at,
      weather: _weather == null ? null : (_weather, _answerPlace.at),
    );
    if (hazard == null || !mounted) return;
    widget.link?.comeForward();
    _flyTo(LatLng(hazard.latitude, hazard.longitude), math.max(_map.camera.zoom, 14));
    showHazardDetailsSheet(context, hazard.id);
  }

  // ---- In the command centre ---------------------------------------------------

  final _keys = FocusNode(debugLabel: 'map');

  @override
  void takeKeys() => _keys.requestFocus();

  @override
  void look() {
    if (mounted) setState(() {});
  }

  @override
  void flyTo(LatLng at, double zoom) {
    _home ??= (at: _mapCentre, zoom: _map.camera.zoom, untouched: _openedOn != null);
    widget.link?.away.value = true;
    _lookAt(at, zoom);
  }

  @override
  bool comeHome() {
    final home = _home;
    if (home == null) return true;
    if (_drive.active || _draft != null || _directions.isOpen) return false;
    if (_view != HomeView.answer) _closeNearest();
    _settleHere();
    _lookAt(home.at, home.zoom);
    if (home.untouched && (widget.link?.covered ?? false)) _openedOn = (at: home.at, zoom: home.zoom);
    return true;
  }

  /// Where the map was before the globe sent it somewhere else, and whether
  /// nobody had moved it yet.
  ({LatLng at, double zoom, bool untouched})? _home;

  /// Whatever begins on this screen has to be seen, also when it was begun
  /// from outside the app while the world is in front: by a widget, a link
  /// or the car.
  void _comeForward() => widget.link?.comeForward();

  /// From here on, where the map is is the person's own choice.
  void _settleHere() {
    _home = null;
    widget.link?.away.value = false;
  }

  /// Flies there, or is there at once while the globe hides the map: coming
  /// out from behind it, it should be over the same place already.
  void _lookAt(LatLng at, double zoom) {
    if (!(widget.link?.covered ?? false)) return _flyTo(at, zoom);
    _flight?.stop();
    _openedOn = null;
    _map.move(_cameraFor(at, zoom), zoom);
    _updateVisiblePois();
  }

  /// Zooming out this far, after coming in from the globe, leads back to it.
  static const _globeFrom = 5.0;
  double _lastZoom = 0;

  void _onZoomedOut(double zoom) {
    if (_home == null || zoom >= _globeFrom || _drive.active || _draft != null || _directions.isOpen) return;
    widget.link?.onWorld(_mapCentre);
  }

  @override
  void searchFor(String text) => _openSearch(text);

  @override
  void act(HomeAction action) {
    switch (action) {
      case HomeAction.report:
        if (_draft == null) _report();
      case HomeAction.nearest:
        if (_makeRoom()) _runRadar();
      case HomeAction.wayOut:
        if (_makeRoom()) unawaited(_wayOut());
      case HomeAction.directions:
        _openSearch();
      case HomeAction.hazards:
        unawaited(_openHazards());
      case HomeAction.weather:
        _openWeather();
      case HomeAction.layers:
        unawaited(_openLayers());
      case HomeAction.myPlace:
        unawaited(_goToMyLocation());
      case HomeAction.myMaps:
        unawaited(_openMyMaps());
      case HomeAction.maps:
        unawaited(_openRegions());
      case HomeAction.training:
        _openTraining();
      case HomeAction.settings:
        _openSettings();
    }
  }

  /// The bar above the map can ask for something while a route or a report
  /// is open; those make room, as they do for Back. A trip under way does
  /// not: it is ended where it is shown, on purpose.
  bool _makeRoom() {
    if (_onTrip()) return false;
    if (_draft != null) _stopPlacing();
    if (_directions.isOpen) _directions.close();
    return true;
  }

  /// Whether a trip is under way, which has to be ended first, and says so.
  bool _onTrip() {
    if (!_drive.active) return false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('End the trip first.'), persist: false));
    return true;
  }

  /// A place tapped in another app: the way there, or a search for it.
  Future<void> _openLink() async {
    // It keeps until the intro has gone: that would lie over the search.
    if (widget.training || IntroOverlay.covers(context)) return;
    unawaited(_openWorldEvent());
    unawaited(_openButton());
    final link = await takeGeoLink();
    if (link == null) return;
    while (!_regions.loaded) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!mounted || _onTrip()) return;
    if (link.at case final at?) {
      if (_draft != null) _stopPlacing();
      await _openDirections(at, link.words.isEmpty ? Nameless.opened : link.words, by: link.by);
    } else {
      if (link.near case final near?) _flyTo(near, 14);
      _openSearch(link.words);
    }
  }

  /// A button pressed on the home screen.
  Future<void> _openButton() async {
    final pressed = await WorldWidget.pressed();
    if (pressed == null) return;
    while (!_regions.loaded) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (pressed.report case final type?) {
      // On the road a report goes the moment it is picked, so it is picked
      // there, by somebody who sees what they do.
      _drive.active ? _reportFromTheRoad() : await _reportKind(type);
    } else if (pressed.nearest case final kind?) {
      if (!_onTrip()) await _nearestOf(kind);
    }
  }

  /// A report of [type] with the pin where you are. It waits for Report,
  /// however sure the spot is: a finger slips on a home screen.
  Future<void> _reportKind(HazardType type) async {
    if (_directions.isOpen) _directions.close();
    _startPlacing(anywhere: true);
    _placeQuick = false;
    if (type == HazardType.tsunami) _draft!.tsunamiOrigin = true;
    _draft!.chooseType(type);
    _onPlaceStep(type == HazardType.other ? PlaceStep.details : PlaceStep.pin);
    final draft = _draft;
    // The pin goes there by itself, unless it was moved in the meantime.
    if (await _findYou() != null || !mounted || !identical(draft, _draft) || _placeStart == null) return;
    // The panel says so itself, unless it is about the wind or the details.
    if (!type.spreadsWithWind && _placeStep == PlaceStep.pin) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Holdfast can\'t tell where you are. Put the pin in place before you report.'), persist: false),
    );
  }

  /// Where you are, for a button on the home screen. It says that it is
  /// looking, and asks for whatever is in the way.
  Future<Fix?> _findYou() async {
    if (_locator.recent() case final fix?) return fix;
    final messenger = ScaffoldMessenger.of(context);
    // One button after another: the first may still be looking.
    if (_findingYou != null) messenger.removeCurrentSnackBar();
    final waiting = _findingYou = messenger.showSnackBar(
      const SnackBar(content: Text('Finding where you are…'), duration: Duration(seconds: 15)),
    );
    unawaited(waiting.closed.then((_) => identical(waiting, _findingYou) ? _findingYou = null : null));
    try {
      return await locateMe(context, _locator);
    } finally {
      if (identical(waiting, _findingYou)) waiting.close();
    }
  }

  /// The message about it, while it shows.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _findingYou;

  /// The nearest of [kind] to where you are, asking for a position first if
  /// the last one is old: the map may show somewhere else altogether.
  Future<void> _nearestOf(PoiCategory kind) async {
    _comeForward();
    if (_draft != null) _stopPlacing();
    if (_directions.isOpen) _directions.close();
    // Without a map there is nothing to look on, and the panel says so.
    if (_regions.activeRegion == null && !_streaming(context.read<AppSettings>(), context.read<NetworkGate?>())) return;
    final fix = _locator.recent(maxAge: const Duration(minutes: 10)) ?? await _findYou();
    // They may have gone on to something else while it looked.
    if (!mounted || _draft != null || _onTrip()) return;
    if (fix != null) _flyTo(fix.at, math.max(_map.camera.zoom, 13));
    _categories
      ..clear()
      ..add(kind);
    _showNearest(from: fix?.at);
    _updateVisiblePois(drop: true);
  }

  /// An event tapped on the home screen.
  Future<void> _openWorldEvent() async {
    final tapped = await WorldWidget.take();
    if (tapped == null || !mounted || _onTrip()) return;
    final feed = context.read<WorldFeed?>();
    if (feed == null) return;
    if (tapped.picture case final picture?) feed.offer(picture);
    // Whatever was open is not what was asked for now.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await showWorldEvent(
      context,
      feed,
      id: tapped.id,
      kind: tapped.kind,
      onMap: (at) {
        // The pin of a half-made report goes where the map goes.
        if (_draft != null) _stopPlacing();
        _comeForward();
        _flyTo(at, 6);
      },
    );
  }

  /// Ctrl F. A key pressed by habit is no reason to lose a half-made report.
  void _searchByKey() {
    if (_draft == null) _openSearch();
  }

  /// Opens the search, with [text] in it. The search box makes way for a trip
  /// and for a report, so a half-made one is put away first, and the box is
  /// back a frame later.
  void _openSearch([String? text]) {
    if (_onTrip()) return;
    _comeForward();
    if (_draft != null) _stopPlacing();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_search.isAttached) return;
      if (text != null) _search.text = text;
      if (!_search.isOpen) _search.openView();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _openTraining() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrainingScreen()));

  /// Tells the centre what the panel says.
  void _tellNear(Outlook outlook, AirForecast? air, List<WeatherAlert> alerts, {required bool hasMap}) {
    final link = widget.link;
    if (link == null) return;
    final place = _answerPlace;
    final near = NearYou(
      at: place.at,
      here: place.here,
      hasMap: hasMap,
      says: homeStatement(
        outlook,
        outlook.now,
        here: place.here,
        clock: (t) => formatClock(context, t),
        air: air,
        weather: alerts,
      ).says,
    );
    if (near == link.near.value) return;
    // After the frame: what listens is built above this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) link.near.value = near;
    });
  }

  // ---- Directions ------------------------------------------------------------

  bool _isConfirmed(Hazard h) => _trip.isConfirmed(h);
  List<Hazard> _allHazards() => _trip.allHazards();
  List<Avoid> _avoidNow() => _trip.avoidNow();
  List<EstimatedZone> _zonesFor(List<Sample> samples) => _trip.zonesFor(samples);

  Future<void> _openDirections(
    LatLng to,
    String label, {
    LatLng? viewCenter,
    TravelMode? by,
    _WayOutBorder? border,
  }) async {
    _comeForward();
    if (_mapFor(to) == null) return _needsMap('Directions to $label need', to);
    _shownDestination = to;
    _wayOutBorder = border;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(); // It would lie over Go.
    _makeWayForRoute();
    await _trip.openDirections(to, label, viewCenter: viewCenter, by: by);
  }

  void _makeWayForRoute() {
    _leaveNearest();
    _dial.value = 0;
  }

  /// Rebuilds, and frames a newly planned route so the whole of it shows
  /// above the panel.
  void _onDirectionsChanged() {
    if (!mounted) return;
    // Asked for in the car.
    if (_directions.destination case final to? when to != _shownDestination && _directions.parkedAt == null) {
      _comeForward();
      _shownDestination = to;
      _wayOutBorder = null;
      _makeWayForRoute();
      if (_draft != null) _stopPlacing();
    }
    if (!_directions.isOpen) _shownDestination = null;
    setState(() {});
    final plan = _directions.plan;
    if (plan == null || identical(plan, _shownPlan)) return;
    _shownPlan = plan;
    final from = plan.legs.first.points.first, to = plan.legs.last.points.last;
    TrainingHooks.report(PlannedRoute(plan, wayOut: leadsOut(from, to, _avoidNow())));
    // A new route while guiding is a re-plan: the camera keeps following.
    if (!_drive.active) _framePlanSoon(plan);
  }

  /// Once the panel for it has been laid out: its height is what the route
  /// has to fit above.
  void _framePlanSoon(RoutePlan plan) => WidgetsBinding.instance.addPostFrameCallback(
    (_) => scheduleMicrotask(() {
      if (mounted && !_drive.active && identical(_directions.plan, plan)) _framePlan(plan);
    }),
  );

  /// The whole way there; or, just after parking was picked, the place and the
  /// parking around it, where the next one to compare is.
  void _framePlan(RoutePlan plan) => _pickedFor != null && _pickedFor == _tripNow
      ? _lookAtParking()
      : _frame([for (final leg in plan.legs) ...leg.points]);

  /// The trip parking was picked for. Any other question about it (a stop
  /// more, on foot instead) shows the whole way again.
  Object? _pickedFor;
  Object get _tripNow => (_directions.origin, _directions.door, _directions.parkedAt?.lot.id, _directions.mode, _directions.stops.length);
  List<LatLng> get _parkingPoints => [?_directions.door, for (final option in _directions.parking) option.lot.wayIn];

  void _park(ParkingOption? option) {
    Feel.tick();
    _directions.park(option);
    _pickedFor = _tripNow;
  }

  // Close enough to tell them apart, even if that leaves some off a small screen.
  void _lookAtParking() => _frame(_parkingPoints, minZoom: parkingSignsFrom + 0.2);

  void _frame(List<LatLng> points, {double minZoom = 0}) {
    if (points.length < 2) return;
    _openedOn = null;
    final safe = MediaQuery.paddingOf(context);
    _map.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: isWideLayout(context)
            ? const EdgeInsets.fromLTRB(deckWideWidth + 56, 48, 80, 48)
            : EdgeInsets.fromLTRB(40, safe.top + 96, 84, _deckHeight.value + 40),
        minZoom: minZoom,
        maxZoom: 17,
      ),
    );
    _updateVisiblePois();
  }

  // ---- Driving ---------------------------------------------------------------

  /// Sets off along the trip. One whose ends were swapped starts at a place,
  /// and guidance where you are in it.
  Future<void> _go() async {
    if (!_directions.fromMyLocation) await _directions.useMyLocation(true);
    if (mounted && _directions.fromMyLocation && !_drive.active) _startDrive(DriveSource.device);
  }

  /// Go (live, from the device) or Preview (played back along the route).
  void _startDrive(DriveSource source, {bool toDoor = false}) {
    if (_directions.plan == null) return;
    _finishReport();
    Feel.firm();
    _trip.start(source, toDoor: toDoor);
  }

  /// A trip has begun, here or in the car: the map takes to the road.
  void _enterDriveView() {
    _finishReport();
    _pickedFor = null;
    _lastNavState = null;
    _shownProblem = null;
    _puck.value = null;
    _look = null;
    // The panel is only heard from when its height changes. On to the next
    // trip from the last one, it is the same panel, and may not.
    if (!_wasDriving) _drivePanel = 0;
    _driveZoomNow = math.max(_map.camera.zoom, driveZoom(_drive.track!.plan.mode, null) - 1.5);
    ScreenAwake.keepOn(true);
    final settings = context.read<AppSettings>();
    if (!settings.sawVehicleHint && !widget.training) {
      settings.sawVehicleHint = true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          margin: _clearOfTrip(_vehicleHint),
          content: const Text(_vehicleHint),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(label: 'Pick', onPressed: () => showVehicleSheet(context)),
        ),
      );
    }
    _lastDriveTick = Duration.zero;
    (_driveTicker ??= createTicker(_onDriveTick))
      ..stop()
      ..start();
  }

  static const _vehicleHint = 'You can be any vehicle, in any colour.';

  /// Where a message that says [words] and has a button goes on a trip: under
  /// the next turn, clear of the panel, as End and Report are what you may need
  /// right now. On a wide screen it is beside the panel and its buttons.
  EdgeInsets? _clearOfTrip(String words) {
    if (!_drive.active) return null;
    if (isWideLayout(context)) return const EdgeInsets.fromLTRB(deckWideWidth + 140, 0, 16, 16);
    final screen = MediaQuery.sizeOf(context);
    final text = TextPainter(
      text: TextSpan(text: words, style: Theme.of(context).textTheme.bodyMedium),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(80, screen.width - 136));
    final height = math.max(48, text.height + 28);
    text.dispose();
    // Before the first turn is there to be measured, it has two lines.
    final turn = _turnKey.currentContext?.findRenderObject() as RenderBox?;
    final under = turn != null && turn.hasSize
        ? turn.localToGlobal(Offset(0, turn.size.height)).dy
        : MediaQuery.paddingOf(context).top + 140;
    return EdgeInsets.fromLTRB(12, 0, 12, math.max(8, screen.height - under - 12 - height));
  }

  final _turnKey = GlobalKey();

  /// Parked: guides on foot from here to the place the drive was for.
  void _walkFromParking() {
    final source = _drive.preview ? DriveSource.preview : DriveSource.device;
    final from = _directions.plan?.points.last;
    if (from == null) return;
    if (!_drive.preview) _parked?.leftAt(_drive.progress?.at ?? from);
    final panel = _deckHeight.value;
    _endDrive();
    if (_directions.walkFromParking(from) == null) return;
    _startDrive(source, toDoor: true);
    _drivePanel = panel;
  }

  /// What the map of the trip is too old to know, when it is.
  OldMap? get _oldMap {
    final door = _directions.door, map = _routeMap;
    if (door == null || map == null || widget.training) return null;
    final packs = placesAround(door);
    return OldMap(
      parking: packs.isNotEmpty && packs.every((pack) => !pack.index.knowsParking),
      signs: _directions.mapWithoutSigns == _regions.dataKey(map) && OldMap.predatesSigns(_regions.builtAt(map)),
      tolls:
          _directions.mode == TravelMode.car &&
          _directions.without.contains(RoadKind.toll) &&
          OldMap.predatesTolls(_regions.builtAt(map)),
      newer: NewerMap.of(_regions, map),
    );
  }

  /// Set when hotels are asked for around [at], and none of the maps there
  /// knows of any.
  OldMap? _withoutHotels(LatLng at) {
    if (!_categories.contains(PoiCategory.lodging) || widget.training) return null;
    final packs = placesAround(at);
    if (packs.isEmpty || packs.any((pack) => pack.index.knowsHotels)) return null;
    return OldMap(hotels: true, newer: NewerMap.of(_regions, packs.first.region));
  }

  // ---- The parked car --------------------------------------------------------

  ParkedCar? get _parked => _trip.parked;

  /// Saved or forgotten, here or by the car.
  void _onParkedCar() {
    if (mounted) setState(() {});
  }

  /// The car stands where you are.
  Future<void> _saveParkedHere() async {
    final onRoad = _drive.preview ? null : _drive.progress?.at;
    final at = onRoad ?? _surely(_locator.recent()) ?? await _whereNow();
    if (!mounted) return;
    if (at == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('This device doesn\'t know exactly where it is. ${secondaryPress[0].toUpperCase()}${secondaryPress.substring(1)} the spot on the map instead.')),
      );
      return;
    }
    _saveParked(at);
    // To see that it is there, and where that is.
    if (!_drive.active) _flyTo(at, math.max(_map.camera.zoom, 16));
  }

  Future<LatLng?> _whereNow() async => switch (await _locator.gps()) {
    Located(:final fix) => _surely(fix),
    LocateFailed() => null,
  };

  /// Where [fix] is, when that is good enough to find a car by: a phone mast
  /// can be kilometres off.
  static LatLng? _surely(Fix? fix) => fix == null || fix.approximate || fix.accuracyMeters > 60 ? null : fix.at;

  void _saveParked(LatLng at) {
    Feel.firm();
    _parked?.park(at);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          content: const Text('Your parking spot is saved on the map.'),
          action: SnackBarAction(label: 'Add a note', onPressed: _openParkedCar),
        ),
      );
  }

  Future<void> _openParkedCar() async {
    final car = _parked, spot = car?.spot;
    if (car == null || spot == null) return;
    final choice = await showParkedCarSheet(context, car, from: _locator.last?.at);
    if (!mounted) return;
    switch (choice) {
      case ParkedCarChoice.walk:
        _openDirections(spot.at, Nameless.parkedCar, by: TravelMode.walk);
      case ParkedCarChoice.here:
        await _saveParkedHere();
      case ParkedCarChoice.forget:
        car.forget();
      case null:
        break;
    }
  }

  /// Back to the route overview, north up.
  void _endDrive() {
    if (!_drive.active) return;
    _finishReport();
    _trip.end();
  }

  /// The trip is over, or was ended in the car.
  void _leaveDriveView() {
    _finishReport();
    _driveTicker?.stop();
    ScreenAwake.keepOn(false);
    _puck.value = null;
    _tilt.value = 0;
    _map.rotate(0);
    // Once the map is back to the size of the screen, which the fit uses.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _drive.active) return;
      if (_directions.plan case final plan?) _framePlanSoon(plan);
    });
  }

  /// Where the tilted map puts things on this screen. Your arrow sits low,
  /// above the panel, so most of what shows is ahead.
  TiltGeometry _tiltGeometry(Size screen) => TiltGeometry(
    viewport: screen,
    pivot: isWideLayout(context)
        ? Offset((screen.width + deckWideWidth) / 2, screen.height * 0.76)
        : Offset(
            screen.width / 2,
            (screen.height - math.max(_drivePanel, _reportPanel ? _deckHeight.value : 0) - 64).clamp(
              screen.height * 0.32,
              screen.height * 0.72,
            ),
          ),
    tilt: Curves.easeInOutCubic.transform(_tilt.value),
  );

  /// Leans the map over while it follows you facing the way you go, and
  /// lays it flat when you look around or turn it north up: panning a
  /// tilted map feels like dragging a rug.
  void _updateTilt() {
    final settings = context.read<AppSettings>();
    final tilted =
        _drive.active &&
        (_drive.following || _drive.peekMeters != null) &&
        _drive.headingUp &&
        settings.tiltedDriving &&
        !settings.batterySaver;
    final target = tilted ? 1.0 : 0.0;
    if (!Motion.enabledNow(context)) {
      _tilt.value = target;
    } else if (tilted) {
      _tilt.forward();
    } else {
      _tilt.reverse();
    }
  }

  void _onDriveChanged() {
    if (!mounted) return;
    // The screen around the map changes only when guidance starts or
    // stops; everything that moves during a trip listens to [_drive] itself.
    if (_drive.active && _drive.trips != _shownTrip) {
      _shownTrip = _drive.trips;
      _comeForward();
      _enterDriveView();
    } else if (!_drive.active && _wasDriving) {
      _leaveDriveView();
    }
    if (_drive.active != _wasDriving) {
      _wasDriving = _drive.active;
      setState(() {});
    }
    _updateTilt();
    final state = _drive.progress?.state;
    if (state != _lastNavState) {
      if (state == NavState.arrived) Feel.done();
      if (state == NavState.offRoute) Feel.warn();
      _lastNavState = state;
    }
    // Live guidance can't find the device: say why once, and offer the
    // preview so the route can still be seen moving.
    final problem = _drive.problem;
    if (problem != null && problem != _shownProblem) {
      _shownProblem = problem;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Guidance needs your location. Preview plays the trip along the route instead.'),
          duration: const Duration(seconds: 8),
          persist: false,
          action: SnackBarAction(label: 'Preview', onPressed: () => _startDrive(DriveSource.preview)),
        ),
      );
    }
  }

  /// One frame of guidance: ease the arrow towards the latest position and,
  /// while following, put the camera behind it facing the way you go.
  void _onDriveTick(Duration elapsed) {
    final progress = _drive.progress;
    final track = _drive.track;
    if (progress == null || track == null) return;
    final dt = ((elapsed - _lastDriveTick).inMicroseconds / 1e6).clamp(0.0, 0.25);
    _lastDriveTick = elapsed;
    // Under reduced motion the arrow jumps to each position as it comes.
    final ease = Motion.enabledNow(context) ? 1 - math.exp(-dt / 0.28) : 1.0;

    final previous = _puck.value;
    final target = progress.at;
    final far =
        previous == null ||
        distanceMeters(previous.at.latitude, previous.at.longitude, target.latitude, target.longitude) > 400;
    final at = far
        ? target
        : LatLng(
            previous.at.latitude + (target.latitude - previous.at.latitude) * ease,
            previous.at.longitude + (target.longitude - previous.at.longitude) * ease,
          );
    // Turn the short way round: from 350° to 10° is 20°, not 340°.
    final from = previous?.heading ?? progress.heading;
    final turn = ((progress.heading - from + 540) % 360) - 180;
    final heading = far ? progress.heading : (from + turn * ease + 360) % 360;
    _puck.value = (at: at, heading: heading);

    // The camera: on you, or down the road where the dial points.
    final peek = _drive.peekMeters;
    if (!_drive.following && peek == null) return;
    final goal = peek == null ? _puck.value! : (at: track.pointAt(peek), heading: track.bearingAt(peek + 1));
    if (peek != null) _gliding = true;
    final look = _look;
    if (look == null || !_gliding || !Motion.enabledNow(context)) {
      _look = goal;
    } else {
      final glide = 1 - math.exp(-dt / 0.16);
      final round = ((goal.heading - look.heading + 540) % 360) - 180;
      _look = (
        at: LatLng(
          look.at.latitude + (goal.at.latitude - look.at.latitude) * glide,
          look.at.longitude + (goal.at.longitude - look.at.longitude) * glide,
        ),
        heading: (look.heading + round * glide + 360) % 360,
      );
      final off = distanceMeters(_look!.at.latitude, _look!.at.longitude, goal.at.latitude, goal.at.longitude);
      if (peek == null && off < 3) _gliding = false;
    }
    // Tilted, the road ahead is squeezed towards the horizon but the road
    // under you is not: pull back a little so it doesn't fill the screen.
    final zoomTarget = driveZoom(track.plan.mode, _drive.speedMps) - _tilt.value;
    _driveZoomNow += (zoomTarget - _driveZoomNow) * ease * 0.5;
    final up = _drive.headingUp ? _look!.heading : 0.0;
    final geometry = _tiltGeometry(MediaQuery.sizeOf(context));
    final center = lookAhead(_look!.at, up, _driveZoomNow, geometry.lookAheadPixels);
    _map.moveAndRotate(center, _driveZoomNow, -up);
  }

  /// "Still there?" answered: a vote like any other, from where you are.
  void _answerAlert(HazardAhead alert, VoteKind? kind) {
    _trip.answer(alert, kind);
    if (kind == null) return;
    final hazard = alert.hazard;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(
          kind == VoteKind.confirm
              ? 'Thanks: ${hazard.type.label.toLowerCase()} confirmed for other travellers'
              : 'Thanks: marked as gone',
        ),
      ),
    );
  }

  /// Long-press (phone) or right-click (desktop) on the map: plan a route
  /// to the spot, report a hazard or add a reading there.
  Future<void> _openPointMenu(LatLng point, {String? title, String? address, String? hours}) async {
    Feel.firm();
    final places = context.read<SavedPlaces?>();
    final choice = await showSpotSheet(
      context,
      point,
      from: _locator.last?.at,
      canSave: _canSaveAreas,
      canKeep: places != null && !widget.training,
      canPark: _parked != null && !widget.training,
      canSign: !widget.training,
      onTrip: _directions.isOpen,
      title: title ?? 'This spot',
      address: address,
      hours: hours,
    );
    if (!mounted) return;
    switch (choice) {
      case SpotAction.directions:
        _openDirections(point, title ?? Nameless.marked);
      case SpotAction.stop:
        _addStop(TripStop(point, title ?? Nameless.marked));
      case SpotAction.parked:
        _saveParked(point);
      case SpotAction.keep:
        final kept = await showSavePlaceSheet(
          context,
          point,
          address: [?title, if (address?.isNotEmpty ?? false) address!].join(', '),
        );
        if (kept == null || !mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${kept.name} is saved. Find it at the top of the search.')),
        );
      case SpotAction.report:
        _startPlacing(at: point);
      case SpotAction.reading:
        showAddSampleSheet(context, latitude: point.latitude, longitude: point.longitude);
      case SpotAction.sign:
        await _addSignAt(point);
      case SpotAction.save:
        _saveArea(point);
      case null:
        break;
    }
  }

  /// A traffic light or a stop sign that the map lacks, at the junction that was
  /// pressed on.
  Future<void> _addSignAt(LatLng point) async {
    final reports = _trip.signReports, graph = await _trip.streetsAt(point);
    if (!mounted) return;
    if (graph == null) return _tellOfSign(SignReports.noStreets);
    final junction = junctionAt(graph, point);
    if (junction == null) {
      return _tellOfSign(const SignAnswer('There is no junction here. Zoom in, and press right on it.'));
    }
    final choice = await showAddSignSheet(
      context,
      junction,
      known: (sign, way) => junction.has(sign, way: way) || reports.isYours(sign, junction, way: way),
    );
    if (choice == null) return;
    final answer = await reports.add(choice.sign, junction, ways: choice.ways);
    if (!mounted) return;
    if (answer.done) Feel.done();
    _tellOfSign(answer);
  }

  /// The same with one tap, at the junction just passed: where you were when
  /// you pressed Report.
  Future<void> _addSignFromRoad(RoadSign sign) async {
    final track = _drive.track, from = _draft?.at;
    _stopPlacing();
    if (track == null || from == null) return;
    final answer = await _trip.signReports.addOnTheWay(sign, track, track.snap(from).alongMeters);
    if (!mounted) return;
    if (answer.done) {
      Feel.done();
      if (_drive.active) setState(() => _signCheer = sign);
    }
    _tellOfSign(answer);
  }

  void _tellOfSign(SignAnswer answer) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 7),
        margin: _clearOfTrip(answer.says),
        content: Text(answer.says),
        action: answer.done
            ? SnackBarAction(label: 'Undo', onPressed: () => _trip.signReports.undo(answer.added))
            : null,
      ),
    );

  // ---- Build -----------------------------------------------------------------

  /// How fast you go, next to how fast you may. Either can be missing: the map
  /// doesn't know every limit, and a computer doesn't know its speed.
  Widget _speedAndLimit(Axis direction) {
    final speed = _drive.speedMps, limit = _drive.speedLimit, at = _drive.progress?.at;
    if (_drive.track?.plan.mode == TravelMode.walk) return const SizedBox.shrink();
    return Flex(
      direction: direction,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (limit != null && at != null) ...[
          SpeedLimitSign(limit: limit, look: LimitLook.at(limit, at.latitude, at.longitude)),
          const SizedBox.square(dimension: 8),
        ],
        if (speed != null)
          SpeedBubble(kmh: speed * 3.6, miles: _drive.inMiles, over: _drive.overLimit),
      ],
    );
  }

  /// Back, or Esc: out of the innermost thing that is open.
  void _stepBack() {
    if (_menu.isOpen) return _menu.close();
    if (_draft != null) {
      _placeStep == PlaceStep.details ? _onPlaceStep(PlaceStep.pin) : _stopPlacing();
    } else if (_drive.active) {
      // With the car showing the trip too, this only puts the phone away.
      _trip.inCar ? SystemNavigator.pop() : _endDrive();
    } else if (_directions.isOpen) {
      _directions.close();
    } else if (_view != HomeView.answer) {
      _closeNearest();
    }
  }

  /// Something that sits on the panel, coming down with it when it folds. On
  /// a wide screen the panel is to one side and nothing sits on it.
  Widget _riding(Widget child, {double further = 0}) =>
      FoldRide(progress: _fold, drop: isWideLayout(context) ? 0 : _foldDrop + further, child: child);

  /// Puts an answer panel at the bottom of a phone, or the lower left of a
  /// wide window, and measures it.
  ///
  /// With an [icon] for its button, the panel can be folded away.
  Widget _deck(Widget Function(double dial) build, {IconData? icon}) {
    final wide = isWideLayout(context);
    final safe = MediaQuery.paddingOf(context);
    // Above the keyboard, and never taller than what that leaves.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final room = MediaQuery.sizeOf(context).height - keyboard - safe.top - 24;
    return HeightReporter(
      height: _deckHeight,
      child: Padding(
        padding: wide ? EdgeInsets.fromLTRB(16, 0, 16, safe.bottom + 16 + keyboard) : EdgeInsets.only(bottom: keyboard),
        child: Align(
          alignment: Alignment.bottomLeft,
          heightFactor: 1,
          child: SizedBox(
            width: wide ? deckWideWidth : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(160, room)),
              child: switch (WarningScope(
                show: _warningShow,
                child: ValueListenableBuilder(valueListenable: _dial, builder: (context, dial, _) => build(dial)),
              )) {
                final panel when icon != null => DeckFold(progress: _fold, icon: icon, child: panel),
                final panel => panel,
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final regions = context.watch<RegionStore>();
    final hazardsRepo = context.watch<HazardRepository>();
    final scheme = Theme.of(context).colorScheme;
    final colors = HoldfastColors.of(context);
    final mode = resolveThemeMode(settings.themeMode, MediaQuery.platformBrightnessOf(context));
    final nightVision = mode == AppThemeMode.nightVision;
    final animate = Motion.enabled(context);
    final active = regions.activeRegion;
    final streaming = _streaming(settings, context.watch<NetworkGate?>());
    final planet = streaming ? regions.streamUrl : null;

    final shownCategories = settings.hazardCategories;
    final all = _allHazards();
    final now = DateTime.now();
    final place = _answerPlace;
    final outlook = outlookFor(place.at, all, now: now, confirmed: _isConfirmed);
    final hazards = [
      for (final hazard in all)
        if (passesFilter(
          hazard,
          shownCategories,
          mine: hazardsRepo.isMine(hazard),
          warned: outlook.warnedOf.contains(hazard.id),
        ))
          (hazard: hazard, assessment: hazardsRepo.assess(hazard)),
    ];
    // Your own report behind what the panel says: the one to take back there.
    final myWarning = outlook.warnings.map((t) => t.hazard).where(hazardsRepo.canTakeBack).firstOrNull;
    // Readings belong to the chemical & radiological category's filter.
    final samples = shownCategories.isEmpty || shownCategories.contains(HazardCategory.chemical)
        ? hazardsRepo.liveSamples
        : const <Sample>[];
    final zones = _zonesFor(samples);
    // What is under the pin, until it is reported and on the map for real. A
    // planned release is drawn from when it starts.
    // On the road the map belongs to the way ahead, and the spot is already
    // known: only the panel changes.
    final placing = _draft != null && !_drive.active;
    final pinned = placing && _placeStep != PlaceStep.reported;
    final plannedFor = _draft?.type?.spreadsWithWind == true ? _draft?.startsAt : null;
    final previewFrom = plannedFor != null && plannedFor.isAfter(DateTime.now()) ? plannedFor : DateTime.now();
    final preview = pinned ? _draft?.preview(previewFrom) : null;
    // From when the drive view has been set up: opened in the middle of the
    // car's trip, this screen needs its map drawn once before that.
    final driving = _wasDriving;
    final crowded = driving ? const <String, int>{} : crowdedIds([for (final h in hazards) h.hazard], _zoom);
    final hasMap = !regions.loaded || active != null || streaming;
    final distant = hazards.where((h) => isDistant(h.hazard, place.at.latitude, place.at.longitude)).length;
    // The air where the panel is looking. A drill has its own weather.
    final airQuality = widget.training ? null : context.watch<AirQuality?>();
    if (hasMap) airQuality?.want(place.at);
    if (!widget.training) _hazardRepo.lookingAt?.call(place.at);
    final weather = context.watch<WeatherAlerts?>();
    if (hasMap) weather?.want(place.at);
    final alerts = weather?.at(place.at) ?? const <WeatherAlert>[];
    final alertsFrom = weather?.checkedAt(place.at);
    if (place.here && hasMap) {
      _lookForWarning(place.at, outlook, alerts);
    } else if (_locator.recent(maxAge: const Duration(minutes: 10)) case final fix?
        when hasMap && !widget.training && _spot != null && fix.accuracyMeters <= 1000) {
      final around = outlookFor(fix.at, all, now: now, confirmed: _isConfirmed);
      _lookForWarning(fix.at, around, const [], away: true);
    }
    _tellNear(outlook, airQuality?.forecastFor(place.at), alerts, hasMap: hasMap);
    // Only while the globe has the map somewhere, and there is a globe.
    final world = _home == null ? null : context.watch<WorldModel?>();
    final worldNear = world == null ? null : eventNear(world, [for (final h in hazards) h.hazard], place.at);
    final browsing = !driving && !placing;
    // A drill is about them, so there they always show.
    final showReach = widget.training || settings.showsLayer(MapLayer.reach);
    final reaching = [
      if (showReach)
        for (final h in hazards) ...h.hazard.everywhere,
    ];
    bool around(Hazard h) => metersToNearest(h, place.at.latitude, place.at.longitude) <= nearbyMeters;
    // Looking around, with no route or list open.
    final looking = browsing && !_directions.isOpen && _view == HomeView.answer;
    final wide = isWideLayout(context);
    final safe = MediaQuery.paddingOf(context);
    final fit = _fitIn(_mapRoom, kinds: looking && !_radarRunning);
    _toolsRight = fit.toolsRight;
    if ((driving || placing) != _focusMode) {
      _focusMode = !_focusMode;
      final focused = _focusMode;
      // After the frame: the listener rebuilds a widget above this one.
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onFocusMode?.call(focused));
    }

    // Keyboard shortcuts (desktop). The Focus takes focus when nothing else
    // has it, so they work as soon as the map shows; clicking a field moves
    // focus there as usual.
    return PopScope(
      // Back (or Esc) while placing cancels the placing, rather than
      // leaving the app with the pin still out.
      // So does Back while guiding: it ends the trip, back to the route.
      // And with a route or the nearest places open, it closes those.
      canPop: browsing && !_directions.isOpen && _view == HomeView.answer,
      onPopInvokedWithResult: (didPop, _) {
        // With the world in front, Back leads out of that.
        if (!didPop && !(widget.link?.covered ?? false)) _stepBack();
      },
      child: CallbackShortcuts(
        bindings: {
          ..._shortcuts,
          if (!browsing || _directions.isOpen || _view != HomeView.answer)
            const SingleActivator(LogicalKeyboardKey.escape): _stepBack,
        },
        child: Focus(
          focusNode: _keys,
          autofocus: true,
          child: MapFrame(
            reach: _reach,
            wide: wide,
            body: Stack(
              children: [
                AnimatedBuilder(
                  animation: _tilt,
                  builder: (context, map) =>
                      TiltedMap(geometry: driving ? _tiltGeometry(MediaQuery.sizeOf(context)) : null, child: map!),
                  child: CoachTarget(
                    'map',
                    child: FlutterMap(
                      mapController: _map,
                      options: MapOptions(
                        // Already on the active map when it is known, as in
                        // training; at launch it is still loading, and the
                        // world shows until [_loadRegion] moves here.
                        initialCenter: widget.openingAt ?? active?.center ?? const LatLng(45.42, -75.69),
                        initialZoom: active == null ? 3 : _openingZoom(active),
                        minZoom: 2,
                        maxZoom: BasemapLayer.maxMapZoom,
                        // Where there is no map: bare land, and never the
                        // colour of the sea.
                        backgroundColor: colors.map.land,
                        interactionOptions: const InteractionOptions(
                          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                        ),
                        onPositionChanged: (camera, hasGesture) {
                          _cameraMoved.value++;
                          if (hasGesture && camera.zoom < _lastZoom) _onZoomedOut(camera.zoom);
                          _lastZoom = camera.zoom;
                          // Moving the map yourself while guiding: look around;
                          // Re-centre brings the camera back.
                          if (hasGesture) _openedOn = null;
                          if (hasGesture && _drive.active) _drive.lookAround();
                          // The preview follows the pin as the map moves.
                          if (hasGesture && _draft != null && _placeStep != PlaceStep.reported && !_drive.active) {
                            _movePin(_mapCentre);
                          }
                          _viewportDebounce?.cancel();
                          _viewportDebounce = Timer(const Duration(milliseconds: 120), _updateVisiblePois);
                        },
                        onLongPress: (_, point) => _openPointMenu(point),
                        onSecondaryTap: (_, point) => _openPointMenu(point),
                      ),
                      children: [
                        if (_mapFiles.isEmpty && planet == null)
                          TopoBackground(animate: animate)
                        else
                          BasemapLayer(local: _mapFiles, remote: planet, revision: _sourcesKey, mode: mode),
                        // Not while driving: the road is what matters then.
                        if (!driving && settings.showsLayer(MapLayer.terrain))
                          if (context.read<Heights?>() case final heights?)
                            ReliefLayer(heights: heights, mode: mode, animate: animate),
                        // Streaming blurs where the device's maps end, so draw it.
                        if (streaming && settings.showsLayer(MapLayer.savedAreas))
                          ...savedAreaLayers(_downloaded, scheme, zoom: _zoom),
                        if (settings.showsLayer(MapLayer.alertAreas) && alerts.any((a) => a.rings.isNotEmpty))
                          alertAreaLayer(context, alerts),
                        NightFilter(
                          on: nightVision,
                          child: Stack(
                            children: [
                              if (settings.showsLayer(MapLayer.readings))
                                ...sampleZoneLayers(zones, labels: !driving, onTapLabel: (_) => _openHazards()),
                              ValueListenableBuilder(
                                valueListenable: _dial,
                                builder: (context, dial, _) => Stack(
                                  children: [
                                    ...spreadLayers(
                                      reaching,
                                      map: colors.map,
                                      now: now,
                                      ahead: dialTime(dial),
                                      clock: (t) => formatClock(context, t),
                                    ),
                                    if (preview != null)
                                      ...spreadLayers(
                                        [preview],
                                        map: colors.map,
                                        now: previewFrom,
                                        ahead: dialTime(dial),
                                        clock: (t) => formatClock(context, t),
                                      ),
                                  ],
                                ),
                              ),
                              nuclearRingsLayer([...reaching, ?preview], settings.nuclearView),
                              ...zoneLayers([...reaching, ?preview], zoom: _zoom),
                            ],
                          ),
                        ),
                        // The motion on top: wind, drifting motes, waves, the vent.
                        // Left out entirely when motion is off or nothing moves.
                        if (animate)
                          if ([...reaching, ?preview].where(hasEffects).toList() case final moving
                              when moving.isNotEmpty)
                            EffectsLayer(
                              hazards: moving,
                              nightVision: nightVision,
                              dark: Theme.of(context).brightness == Brightness.dark,
                            ),
                        // The route: the whole of it before setting off; while
                        // guiding, the road ahead bold and the road behind faded.
                        if (driving)
                          ListenableBuilder(
                            listenable: Listenable.merge([_drive, _trip.ways, _trip.detours]),
                            builder: (context, _) => switch (_drive.track) {
                              final track? => Stack(
                                children: [
                                  otherWaysLayer([..._trip.ways.ways, ?_trip.detours.offer?.way], colors.map),
                                  ...driveRouteLayers(track, _drive.progress?.alongMeters ?? 0, colors.map),
                                ],
                              ),
                              null => const SizedBox.shrink(),
                            },
                          )
                        else if (_directions.plan case final plan?)
                          ListenableBuilder(
                            listenable: _trip.traffic,
                            builder: (context, _) =>
                                Stack(children: routeLayers(plan, colors.map, track: _trip.traffic.planned(plan))),
                          ),
                        WorldMarkerLayer(
                          markers: [
                            // While driving, the road and what's wrong with it.
                            if (!driving && settings.showsLayer(MapLayer.places))
                              for (final (i, poi) in _visiblePois.indexed)
                                Marker(
                                  key: ValueKey(poi.id),
                                  point: LatLng(poi.latitude, poi.longitude),
                                  width: PoiMarker.width,
                                  height: PoiMarker.height,
                                  alignment: Alignment.topCenter,
                                  child: GestureDetector(
                                    onTap: () => _focusPoi(poi),
                                    child: PoiMarker(
                                      poi: poi,
                                      animate: animate && _dropping,
                                      highlighted: poi.id == _highlightedPoi,
                                      dropDelay: Duration(milliseconds: math.min(i, 30) * 18),
                                      nightVision: nightVision,
                                      streamed: _streamedPois.contains(poi.id),
                                      small: _dots.contains(poi.id) && poi.id != _highlightedPoi,
                                    ),
                                  ),
                                ),
                          ],
                        ),
                        // Every reading people took, where they took it.
                        if (settings.showsLayer(MapLayer.readings))
                          NightFilter(
                            on: nightVision,
                            child: sampleDotLayer(
                              samples,
                              disputed: (s) => hazardsRepo.assessSampleNow(s) == SampleStatus.disputed,
                              onTap: (s) => showSampleDetailsSheet(context, s.id),
                            ),
                          ),
                        if (!driving)
                          CrowdLayer(
                            crowd: [
                              for (final (:hazard, assessment: _) in hazards)
                                if (crowded[hazard.id] case final among?) (hazard: hazard, among: among),
                            ],
                            zoom: _zoom,
                            animate: animate,
                            night: nightVision,
                            onTap: (hazard) => showHazardDetailsSheet(context, hazard.id),
                          ),
                        // While driving they stand on the road with the map's own.
                        if (!driving)
                          AddedSignLayer(
                            signs: hazardsRepo.signs,
                            zoom: _zoom,
                            onTap: (spot) => showAddedSignSheet(context, spot, hazardsRepo),
                          ),
                        if (!driving) AlsoAtLayer(hazards: [for (final h in hazards) h.hazard]),
                        WorldMarkerLayer(
                          markers: [
                            // While driving they stand on the road: see below.
                            if (!driving)
                              for (final (:hazard, :assessment) in hazards)
                                if (!crowded.containsKey(hazard.id))
                                  Marker(
                                    key: ValueKey(hazard.id),
                                    point: LatLng(hazard.latitude, hazard.longitude),
                                    width: HazardMarker.size,
                                    height: HazardMarker.size,
                                    child: Center(
                                      child: CoachTarget.named(
                                        ['hazard.${hazard.type.name}', 'hazard.${hazard.id}'],
                                        child: GestureDetector(
                                          onTap: () => showHazardDetailsSheet(context, hazard.id),
                                          child: HazardMarker(
                                            hazard: hazard,
                                            assessment: assessment,
                                            animate: animate,
                                            nightVision: nightVision,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ],
                        ),
                        // Airports a hazard is likely to close, flagged whether or
                        // not airports are shown.
                        NightFilter(
                          on: nightVision,
                          child: affectedAirportLayer(
                            airportImpacts([...hazards.map((h) => h.hazard).real, ?preview], _airports),
                            animate: animate,
                            onTap: _focusPoi,
                          ),
                        ),
                        if (widget.link case final link? when !driving)
                          WorldOnMap(
                            link: link,
                            drawn: [for (final h in hazards) h.hazard],
                            zoom: _zoom,
                            night: nightVision,
                          ),
                        // Where the trip can end, over the places around there.
                        if (!driving && _directions.isOpen)
                          ParkingLayer(
                            directions: _directions,
                            map: colors.map,
                            onPick: _park,
                            onLook: _lookAtParking,
                          ),
                        if (_parked?.spot case final spot? when !widget.training)
                          WorldMarkerLayer(markers: [parkedCarMarker(context, spot, _openParkedCar)]),
                        // Last, so your own position is never hidden under a pin.
                        // While guiding, the arrow replaces the dot.
                        if (!driving) ...locationLayers(_locator.last, colors.map),
                      ],
                    ),
                  ),
                ),

                // The middle of the map you can see, for a drill to point at.
                // It draws nothing and takes no touches.
                if (widget.training && !driving)
                  Positioned(
                    left: _eye.dx - 26,
                    top: _eye.dy - 26,
                    child: IgnorePointer(
                      child: CoachTarget('map.middle', over: 'map', child: const SizedBox.square(dimension: 52)),
                    ),
                  ),

                // Driving: the haze at the horizon, and what stands upright
                // on the road: hazards, the destination and your arrow.
                if (driving)
                  ListenableBuilder(
                    listenable: Listenable.merge([_cameraMoved, _tilt, _puck]),
                    builder: (context, _) {
                      final geometry = _tiltGeometry(MediaQuery.sizeOf(context));
                      final puck = _puck.value;
                      return Stack(
                        children: [
                          HorizonHaze(geometry: geometry, color: Color.lerp(colors.map.land, colors.chrome, 0.6)!),
                          StandingSigns(
                            camera: _map.camera,
                            geometry: geometry,
                            signs: [
                              for (final (:hazard, :assessment) in hazards)
                                if (!isDistant(hazard, place.at.latitude, place.at.longitude))
                                  StandingSign(
                                    at: LatLng(hazard.latitude, hazard.longitude),
                                    size: const Size.square(HazardMarker.size),
                                    child: GestureDetector(
                                      onTap: () => showHazardDetailsSheet(context, hazard.id),
                                      child: HazardMarker(
                                        hazard: hazard,
                                        assessment: assessment,
                                        animate: animate,
                                        nightVision: nightVision,
                                      ),
                                    ),
                                  ),
                              if ((_drive.track, _drive.progress) case (final track?, final progress?)
                                  when progress.state == NavState.guiding)
                                for (final sign in track.signsAhead(progress.alongMeters))
                                  StandingSign(
                                    at: track.pointAt(sign.alongMeters),
                                    size: RoadSignMarker.size,
                                    yields: true,
                                    child: IgnorePointer(child: RoadSignMarker(sign.sign)),
                                  ),
                              // One thing at a time: not while a way round something is offered.
                              if (_trip.detours.offer == null)
                                for (final way in _trip.ways.ways)
                                  StandingSign(
                                    at: way.labelAt,
                                    size: OtherWaySign.size,
                                    child: OtherWaySign(
                                      way,
                                      onTap: () {
                                        Feel.tap();
                                        _trip.takeWay(way.plan);
                                      },
                                    ),
                                  ),
                              if (_drive.track?.points.lastOrNull case final end?)
                                StandingSign(
                                  at: end,
                                  size: const Size(44, 44),
                                  child: Icon(
                                    Icons.flag_rounded,
                                    size: 44,
                                    color: scheme.error,
                                    shadows: const [Shadow(blurRadius: 6, color: Color(0x66000000))],
                                  ),
                                ),
                              if (puck != null)
                                StandingSign(
                                  at: puck.at,
                                  size: const Size.square(DrivePuck.size),
                                  onGround: true,
                                  child: GestureDetector(
                                    onTap: () => showVehicleSheet(context),
                                    child: DrivePuck(
                                      turn: puck.heading + _map.camera.rotation,
                                      animate: animate,
                                      vehicle: Vehicle.on(
                                        _drive.track?.kindAt(_drive.progress?.alongMeters ?? 0) ?? LegKind.car,
                                        settings.vehicle,
                                      ),
                                      paint: settings.vehicleColor.color,
                                      moving: !_drive.paused && _drive.progress?.state == NavState.guiding,
                                      lean: geometry.lean,
                                      night: nightVision,
                                      lost: _drive.progress?.state == NavState.offRoute,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),

                if (_radarRunning)
                  // Round the middle of the map you can see.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: _eye.dy * 2,
                    child: RadarSweep(color: scheme.primary, onDone: () => _showNearest()),
                  ),

                // Not knowing where you are, the panel speaks of "this spot":
                // the ring says which.
                if (browsing && hasMap && !place.here && !_directions.isOpen && !_radarRunning && _spot != null)
                  Positioned(
                    left: _eye.dx - SpotRing.size / 2,
                    top: _eye.dy - SpotRing.size / 2,
                    child: SpotRing(color: colors.map.ink, halo: colors.map.halo),
                  ),

                // Placing: the pin stays in the middle while the map moves, with
                // the wind around it.
                if (pinned && _draft != null) ...[
                  if (preview != null && plumeDrifts(preview) && _placeStep == PlaceStep.pin)
                    () {
                      final scale = RingScale.within(_ringRoom(wide));
                      final box = WindRing.boxFor(scale);
                      return Positioned(
                        left: _eye.dx - box / 2,
                        top: _eye.dy - box / 2,
                        child: WindRing(
                          wind: _draft!.wind,
                          scale: scale,
                          onTurn: (from, kmh) => _draft?.turnWind(from: from, kmh: kmh),
                          ink: colors.map.ink,
                          onInk: colors.map.halo,
                          halo: colors.map.halo,
                        ),
                      );
                    }(),
                  Positioned(
                    left: _eye.dx - PlacementPin.width / 2,
                    top: _eye.dy - PlacementPin.height,
                    child: PlacementPin(type: _draft!.type),
                  ),
                ],

                // Top edge: search and filters, or the placing banner.
                SafeArea(
                  key: const ValueKey('top bar'),
                  // Only the search bar comes down with the panel: a turn and
                  // what to do with the pin are read, not touched.
                  child: WithinReach(
                    reach: wide || driving || placing ? null : _reach,
                    atStart: wide,
                    child: ModeSwitcher(
                      mode: driving
                          ? MapMode.driving
                          : !placing
                          ? MapMode.browse
                          : _placeSearch
                          ? MapMode.placing
                          : _placeStep,
                      fromTop: true,
                      animate: animate,
                      child: switch (_draft) {
                        // Guiding: the next turn, and any hazard ahead under it.
                        _ when driving => Padding(
                          padding: wide
                              ? const EdgeInsets.fromLTRB(16, 16, 0, 0)
                              : const EdgeInsets.fromLTRB(14, 10, 14, 0),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: wide ? deckWideWidth : 560),
                            child: ListenableBuilder(
                              listenable: _drive,
                              builder: (context, _) => Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ManeuverSign(
                                    key: _turnKey,
                                    progress: _drive.progress,
                                    destination: _directions.destinationLabel,
                                    problem: _drive.problem,
                                    rerouteFailed: _drive.rerouteFailed,
                                  ),
                                  const SizedBox(height: 10),
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 200),
                                    child: switch (_drive.signAhead) {
                                      final ahead? => SignWarning(
                                        ahead,
                                        key: ValueKey(ahead.at),
                                        // Reporting moves you up, close under it.
                                        slim: !wide && _draft != null,
                                      ),
                                      null => const SizedBox.shrink(),
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Nothing to search for once the pin is down.
                        _? when !_placeSearch => const SizedBox.shrink(),
                        final draft? => Padding(
                          padding: wide
                              ? const EdgeInsets.fromLTRB(16, 16, 0, 0)
                              : const EdgeInsets.fromLTRB(14, 10, 14, 0),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: wide ? deckWideWidth : 560),
                            child: PlacementBanner(
                              type: draft.type,
                              searchOffline: _searchOffline,
                              searchOnline: _searchOnline,
                              practice: widget.training,
                              onResult: (r) {
                                _movePin(r.point);
                                _flyTo(r.point, math.max(_map.camera.zoom, 14));
                              },
                              onCancel: _stopPlacing,
                            ),
                          ),
                        ),
                        null => Padding(
                          padding: wide
                              ? const EdgeInsets.fromLTRB(16, 16, 0, 0)
                              : const EdgeInsets.fromLTRB(14, 10, 14, 0),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: wide ? deckWideWidth : 560),
                            child: PlaceSearchBar(
                              index: _pois,
                              controller: _search,
                              onSelected: _focusPoi,
                              ground: _searchGround,
                              onSaved: widget.training ? null : (place) => _openDirections(place.at, place.name),
                              onRecent: widget.training ? null : (place) => _openDirections(place.at, place.label),
                              onAddress: _openAddress,
                              onSetPlace: widget.training ? null : _setPlace,
                              parked: widget.training ? null : _parked,
                              onParked: (open) => open ? _openParkedCar() : _saveParkedHere(),
                              calendar: widget.training ? null : context.read<CalendarTrips?>(),
                              onAppointment: (trip) => _openDirections(trip.to!.at, trip.appointment.name, by: trip.by),
                              near: () => _searchPlacesNear,
                              acrossBorder: (places) => _borders.acrossFrom(_searchPlacesNear, places),
                              menu: MapMenuButton(
                                controller: _menu,
                                mapStatus: regionStatus(
                                  region: active,
                                  offline: regions.files.storesOffline,
                                  updates: regions.updatable,
                                  streaming: streaming,
                                  centerRegion: _centerRegion,
                                ),
                                updates: regions.updatable.length,
                                sync: hazardsRepo.syncStatus,
                                unsent: hazardsRepo.waiting,
                                hazards: hazards.length - distant,
                                distant: distant,
                                filtered: shownCategories.isNotEmpty,
                                onMyMaps: _openMyMaps,
                                onMaps: _openRegions,
                                onHazards: _openHazards,
                                onSettings: _openSettings,
                                onTraining: widget.training ? null : _openTraining,
                              ),
                            ),
                          ),
                        ),
                      },
                    ),
                  ),
                ),

                // On a phone your speed has the other side, clear of your
                // arrow in the middle.
                if (driving && !wide && _mapRoom >= (_hazardRepo.isSandbox ? 438 : 378))
                  Positioned(
                    left: 12,
                    bottom: _deckHeight.value + 10,
                    child: _riding(
                      ListenableBuilder(listenable: _drive, builder: (_, _) => _speedAndLimit(Axis.vertical)),
                    ),
                  ),
                // On the right, the voice, which way up, and the way back
                // after looking around. A long list of steps can leave no
                // room for them under the sign; in a drill there is a second
                // bar up there as well.
                if (driving && !wide && _mapRoom < (_hazardRepo.isSandbox ? 438 : 378))
                  const SizedBox.shrink()
                else if (driving)
                  Positioned(
                    right: wide ? null : 12,
                    left: wide ? deckWideWidth + 28 : null,
                    bottom: wide ? safe.bottom + 16 : _deckHeight.value + 10,
                    child: _riding(
                      ListenableBuilder(
                        listenable: _drive,
                        builder: (context, _) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SoundButton(
                                sound: settings.driveSound,
                                wordsOnLeft: !wide,
                                onChanged: (sound) {
                                  settings.driveSound = sound;
                                  _trip.announcer.sample();
                                },
                              ),
                              const SizedBox(height: 12),
                              FloatingActionButton(
                                heroTag: 'compass',
                                elevation: 2,
                                tooltip: _drive.headingUp
                                    ? 'Heading up: tap for north up'
                                    : 'North up: tap for heading up',
                                backgroundColor: colors.chrome,
                                foregroundColor: colors.onChrome,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                onPressed: _drive.toggleHeadingUp,
                                child: Icon(_drive.headingUp ? Icons.navigation_rounded : Icons.explore_rounded),
                              ),
                              if (wide) ...[const SizedBox(height: 12), _speedAndLimit(Axis.horizontal)],
                            ],
                          );
                        },
                      ),
                    ),
                  )
                // Lower right, clear of the panel: zoom, and the way back to
                // where you are once the map has moved off it. They go when a
                // form and the keyboard leave no map to use them on.
                else if (wide || _mapRoom > 190)
                  Positioned(
                    right: wide ? 16 : 12,
                    bottom: wide ? safe.bottom + 44 : _deckHeight.value + MapButtonsFit.below,
                    child: _riding(
                      Column(
                        children: [
                          // Below the kinds of place, or not at all.
                          if (wide ? settings.zoomButtons || isDesktop : fit.zoom)
                            ZoomButtons(onZoomIn: () => _zoomBy(1), onZoomOut: () => _zoomBy(-1)),
                          if (_awayFromMe) ...[
                            SizedBox(height: wide ? 12 : MapButtonsFit.between),
                            MyLocationButton(
                              busy: _locator.busy,
                              located: _locator.last != null,
                              onPressed: _goToMyLocation,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                // Under the search bar: one kind of place at a tap. Then layers
                // and hazards, at the side that has the room.
                if (looking && !_radarRunning && (wide || _mapRoom > 230))
                  Positioned(
                    top: safe.top + (wide ? 19 : 68),
                    left: wide ? deckWideWidth + 30 : 0,
                    right: wide ? 84 : 0,
                    // Into the room the search bar leaves.
                    child: ListenableBuilder(
                      listenable: _reach,
                      builder: (context, kinds) =>
                          Transform.translate(offset: Offset(0, wide ? 0 : -60 * _reach.value), child: kinds),
                      child: PlaceFilters(
                        selected: _categories,
                        onToggle: _filterPlaces,
                        onAll: _showEveryPlace,
                        wrap: wide,
                      ),
                    ),
                  ),
                if (looking && !_radarRunning && (wide || fit.tools))
                  Positioned(
                    top: safe.top + (wide ? (_isLow ? 8 : 16) : mapToolsTop),
                    right: wide ? 16 : (fit.toolsRight ? 12 : null),
                    left: wide || fit.toolsRight ? null : 12,
                    child: MapTools(
                      low: _isLow,
                      hazards: hazards.where((h) => around(h.hazard)).length,
                      filtered: shownCategories.isNotEmpty,
                      onLayers: _openLayers,
                      onHazards: _openHazards,
                      onGlobe: switch (widget.onGlobe) {
                        final open? => () => open(_mapCentre, toolsLeft: !wide && !_toolsRight),
                        null => null,
                      },
                    ),
                  ),

                // The map's credit, which its licence asks to be on the map. Not
                // over what you are typing in.
                if (hasMap && !driving && MediaQuery.viewInsetsOf(context).bottom == 0 && (wide || _mapRoom > 60))
                  Positioned(
                    left: wide ? null : (looking && fit.creditAside && !fit.toolsRight ? 72 : 8),
                    right: wide ? 16 : null,
                    bottom: wide ? safe.bottom + 12 : _deckHeight.value + 6,
                    child: _riding(const AttributionChip()),
                  ),

                if (driving)
                  Positioned(
                    left: wide ? deckWideWidth : 0,
                    right: 0,
                    bottom: wide ? safe.bottom + 24 : _deckHeight.value + 18,
                    child: _riding(
                      ListenableBuilder(
                        listenable: _drive,
                        builder: (context, _) => _drive.following || _drive.peekMeters != null
                            ? const SizedBox.shrink()
                            : Center(
                                child: FloatingActionButton.extended(
                                  heroTag: 'recenter',
                                  backgroundColor: colors.chrome,
                                  foregroundColor: colors.onChrome,
                                  onPressed: _drive.recenter,
                                  icon: const Icon(Icons.navigation_rounded),
                                  label: const Text('Re-centre'),
                                ),
                              ),
                      ),
                      further: foldedSize,
                    ),
                  ),

                Positioned.fill(child: RepaintBoundary(child: WarningShade(_warningShow))),

                // Bottom edge: one panel that changes with the mode. Keyed, as
                // the search bar is: what sits above them in this list comes
                // and goes with the room there is, and without a key that
                // would start the panel afresh, forgetting what was open.
                Positioned(
                  key: const ValueKey('panel'),
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ModeSwitcher(
                    mode: _draft != null
                        ? _placeStep
                        : driving
                        ? MapMode.driving
                        : _directions.isOpen
                        ? MapMode.directions
                        : _view == HomeView.nearest
                        ? HomeView.nearest
                        : MapMode.browse,
                    fromTop: false,
                    animate: animate,
                    child: switch (_draft) {
                      // Reporting: what it is, then who it reaches if that is asked.
                      final draft? => _deck(
                        (dial) => PlaceDeck(
                          draft: draft,
                          step: _placeStep,
                          now: now,
                          dial: dial,
                          onDial: _onDial,
                          places: _pois.pois,
                          me: _meOnMap,
                          spot: _placeStart?.spot ?? ReportSpot.pin,
                          accuracy: _placeStart?.accuracy,
                          quick: _placeQuick,
                          onTakeBack: switch (_placed) {
                            final placed? when _hazardRepo.canTakeBack(placed) => _takeBackPlaced,
                            _ => null,
                          },
                          fetchingWind: _fetchingPlaceWind,
                          practice: widget.training,
                          reportedBefore: _placedBefore,
                          driving: _reportsTraffic,
                          waits:
                              const {SyncStatus.offline, SyncStatus.paused}.contains(hazardsRepo.syncStatus) &&
                              hazardsRepo.waiting > 0,
                          // Drills point at the buttons where they usually are.
                          order: widget.training
                              ? const []
                              : _reportsTraffic
                              ? settings.drivingReportOrder
                              : settings.reportOrder,
                          onArrange: widget.training || _reportsTraffic
                              ? null
                              : () => openScreen(context, const ArrangeReportsScreen()),
                          onStep: _onPlaceStep,
                          onReport: _reportPlaced,
                          onAnother: _report,
                          onDone: _stopPlacing,
                          onCancel: _stopPlacing,
                          onAddReading: _readingInstead,
                          onSign: _reportsTraffic &&
                                  !_drive.preview &&
                                  !widget.training &&
                                  _drive.progress?.state == NavState.guiding
                              ? _addSignFromRoad
                              : null,
                        ),
                      ),
                      // Guiding: whether you stay ahead of it, and the trip.
                      null when driving => _deck(
                        (_) => DriveDeck(
                          drive: _drive,
                          detours: _trip.detours,
                          closings: _trip.closings,
                          destination: _directions.destinationLabel,
                          hazards: all,
                          // Without a fix, these are about the middle of the map.
                          weather: place.here ? alerts : const [],
                          onEnd: _endDrive,
                          onAnswer: _answerAlert,
                          onReport: _report,
                          onWalkOn: _directions.parkedAt == null ? null : _walkFromParking,
                          onParked: _drive.preview || widget.training || _drive.track?.plan.mode != TravelMode.car
                              ? null
                              : _saveParkedHere,
                          onAddStop: widget.training ? null : _findStop,
                          onSkipStop: _trip.skipStop,
                          places: _directions.places,
                          onPlaces: (places) => _change(_trip.setPlaces(places)),
                          onBestOrder: _directions.parkedAt != null
                              ? null
                              : () => _change(_trip.findQuickestOrder(keepLast: _directions.places.length > 2)),
                          sooner: _directions.saved,
                          working: _directions.busy,
                        ),
                        icon: Icons.navigation_rounded,
                      ),
                      // A route: when to leave, how, and Go.
                      null when _directions.isOpen => _deck(
                        // What is known of the traffic arrives a moment after the route.
                        (dial) => ListenableBuilder(
                          listenable: Listenable.merge([_trip.traffic, _trip.closings]),
                          builder: (context, _) => DirectionsPanel(
                            directions: _directions,
                            closings: _trip.closings,
                            track: switch (_directions.plan) {
                              final plan? => _trip.traffic.planned(plan),
                              null => null,
                            },
                            onShareSpeed: _trip.asksToShareSpeed ? _askToShareSpeed : null,
                            onPark: _park,
                            oldMap: _oldMap,
                            onUpdateMap: _openMyMaps,
                            onStepTap: (step) => _flyTo(step.at, math.max(_map.camera.zoom, 16)),
                            onAddStop: widget.training ? null : _findStop,
                            onGo: _go,
                            onPreview: () => _startDrive(DriveSource.preview),
                            hazards: all,
                            outlook: outlook,
                            place: place.at,
                            here: _locator.last?.at,
                            canSwap: !widget.training,
                            dial: dial,
                            onDial: _onDial,
                            note: _streetsNote() ?? _routeBorderNote(),
                          ),
                        ),
                        icon: Icons.directions_rounded,
                      ),
                      null when _view == HomeView.nearest => _deck(
                        (dial) => NearestDeck(
                          outlook: outlook,
                          place: _hitsFrom ?? place.at,
                          hits: _hits,
                          hazards: all,
                          dial: dial,
                          onDial: _onDial,
                          selected: _categories,
                          onToggle: _toggleCategory,
                          onOpen: _focusPoi,
                          onBack: _closeNearest,
                          covered: placesAround(_hitsFrom ?? place.at).isNotEmpty,
                          looking: _lookingAround(_hitsFrom ?? place.at),
                          onGetMap: _openRegions,
                          oldMap: _withoutHotels(_hitsFrom ?? place.at),
                          onUpdateMap: _openMyMaps,
                          isAcross: _hitAcross,
                          short: _hitsAcross > 0 && _nearestCrosses == null && _borderChoice == BorderChoice.ask,
                          border: _hitsAcross == 0
                              ? null
                              : BorderNote(
                                  across: _hitsAcross,
                                  what: _acrossOnly?.label.toLowerCase(),
                                  crossing: _nearestCrosses ?? _borderChoice == BorderChoice.cross,
                                  asking: _nearestCrosses == null && _borderChoice == BorderChoice.ask,
                                  onChoose: _chooseNearestSide,
                                ),
                        ),
                        icon: Icons.radar_rounded,
                      ),
                      // Looking around: are you safe here, and for how long.
                      null => _deck(
                        (dial) => HomeDeck(
                          outlook: outlook,
                          place: place.at,
                          here: place.here,
                          away: world != null,
                          worldNear: worldNear == null
                              ? null
                              : (title: worldNear.event.title, meters: worldNear.meters),
                          dial: dial,
                          onDial: _onDial,
                          air: airQuality?.forecastFor(place.at),
                          weather: alerts,
                          weatherAge: switch (alertsFrom) {
                            (check: AlertCheck.unknown, at: final at?) => now.difference(at),
                            _ => null,
                          },
                          onWeather: _openWeather,
                          hasMap: hasMap,
                          hasPlaces: !_pois.isEmpty || placesAround(place.at).isNotEmpty,
                          onWayOut: _wayOut,
                          onNearest: _runRadar,
                          onReport: _report,
                          onHazards: _openHazards,
                          onGetMap: _openRegions,
                          reportHint: 'Report a hazard (or $secondaryPress the map${isDesktop ? '; R' : ''})',
                          notes: [
                            if (myWarning != null)
                              DeckNote(
                                icon: Icons.person_pin_circle_rounded,
                                text: 'Your report: ${myWarning.type.label.toLowerCase()}',
                                action: 'Take it back',
                                onAction: () {
                                  Feel.tap();
                                  takeBackReport(ScaffoldMessenger.of(context), _hazardRepo, myWarning);
                                },
                              ),
                            if (hazards.length < all.length)
                              DeckNote(
                                icon: Icons.filter_alt_rounded,
                                text:
                                    '${all.length - hazards.length} hazard${all.length - hazards.length == 1 ? '' : 's'} hidden by your filter',
                                action: 'Show all',
                                onAction: () => settings.hazardCategories = {},
                              ),
                            if (!showReach && hazards.any((h) => h.hazard.type.spreadsWithWind))
                              DeckNote(
                                icon: Icons.layers_clear_rounded,
                                text: 'The map leaves out how far hazards reach',
                                action: 'Show',
                                onAction: () => settings.showLayer(MapLayer.reach, true),
                              ),
                          ],
                        ),
                        icon: Icons.verified_user_rounded,
                      ),
                    },
                  ),
                ),

                if (_signCheer case final sign?)
                  Positioned.fill(
                    child: ReportCheer.sign(
                      sign,
                      to: _drive.following ? _tiltGeometry(MediaQuery.sizeOf(context)).pivot : _eye,
                      onDone: () => setState(() => _signCheer = null),
                    ),
                  ),
                if (_cheer case final reported?)
                  Positioned.fill(
                    child: ReportCheer(
                      key: ValueKey(reported.id),
                      type: reported.type,
                      // To you, where the report is, wherever you are on the screen.
                      to: _drive.following ? _tiltGeometry(MediaQuery.sizeOf(context)).pivot : _eye,
                      onDone: () => setState(() => _cheer = null),
                    ),
                  ),

                // Something new to know about, larger than anything else for
                // as long as it takes to read. On a layer of its own: the map isn't
                // drawn again for each of its frames.
                Positioned.fill(
                  child: RepaintBoundary(
                    child: WarningDisc(_warningShow, room: _warningRoom, fallback: _warningFallback),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the way out has to say about a border.
enum _WayOutBorder {
  /// A closer place is across, and nobody has said whether you can cross.
  asking,

  /// The same, but you stay on this side.
  stayed,

  /// It goes across, as you said it may.
  across,

  /// It goes across because nowhere on this side stays clear.
  onlyAcross,
}
