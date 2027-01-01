/// Holdfast: an offline survival map.
///
/// Start-up loads the three long-lived stores (settings, regions, hazards)
/// and hands them to the widget tree through `provider`. Each store is a
/// [ChangeNotifier], so screens rebuild exactly when the data they read
/// changes.
library;

import 'dart:async';
import 'weather/alert_ready.dart';
import 'weather/solar_service.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account/account_service.dart';
import 'air/air_service.dart';
import 'app.dart';
import 'car/car_link.dart';
import 'calendar/calendar_trips.dart';
import 'car/phone_trip.dart';
import 'centre/world_feed.dart';
import 'config.dart';
import 'favorites/favorites_store.dart';
import 'hazards/hazard_repository.dart';
import 'hazards/hazard_winds.dart';
import 'net/network_gate.dart';
import 'people/complaints.dart';
import 'legal/legal_text.dart';
import 'links/world_widget.dart';
import 'location/cell_pack.dart';
import 'location/locator.dart';
import 'location/tower_locator.dart';
import 'map/basemap_layer.dart';
import 'notify/notifications.dart';
import 'regions/map_updater.dart';
import 'regions/region_files.dart';
import 'regions/region_store.dart';
import 'regions/regions_screen.dart';
import 'regions/update_watcher.dart';
import 'reputation/my_reporting_screen.dart';
import 'settings/app_settings.dart';
import 'sync/sync_client.dart';
import 'parking/parked_car.dart';
import 'places/recent_places.dart';
import 'places/saved_places.dart';
import 'platform/frame_log.dart';
import 'platform/somebody_looking.dart';
import 'pois/known_airports.dart';
import 'terrain/heights.dart';
import 'traffic/road_works.dart';
import 'traffic/shared_speeds.dart';
import 'trip/app_trip.dart';
import 'weather/weather_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  freeTilesOffTheMap();

  final settings = await AppSettings.load();
  final favorites = await FavoritesStore.load();
  final prefs = await SharedPreferences.getInstance();
  final places = SavedPlaces.from(prefs);
  final recent = RecentPlaces.from(prefs);
  startFrameLog(() => settings.tiltedDriving && !settings.batterySaver ? 'tilted' : 'flat');

  // Every HTTP client goes through the gate, so offline mode really means
  // no network. The setting drives the gate for the app's whole life.
  final network = NetworkGate(online: !settings.offlineMode);
  settings.addListener(() => network.online = !settings.offlineMode);

  final regions = RegionStore(
    files: RegionFiles(newClient: () => GatedClient(network)),
    client: GatedClient(network),
    network: network,
  );
  final hazards = HazardRepository(
    deviceId: settings.deviceId,
    sync: SyncClient(Config.serverUrl, client: GatedClient(network)),
    network: network,
  );
  final complaints = Complaints(
    baseUrl: Config.serverUrl,
    deviceId: hazards.deviceId,
    client: GatedClient(network),
    network: network,
  );
  final accounts = Config.accountsUrl.isEmpty
      ? null
      : AccountService(
          Uri.parse(Config.accountsUrl),
          client: GatedClient(network),
          somethingElseAnswers: () async =>
              (await GatedClient(network).get(Uri.parse('${Config.serverUrl}/healthz'))).statusCode == 200,
        );
  // Tapping a notification opens the screen it is about, including one
  // that launched the app (before the navigator exists: retry after the
  // first frame).
  final navigator = GlobalKey<NavigatorState>();
  void open(NoticeKind kind) {
    final state = navigator.currentState;
    if (state == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => open(kind));
      return;
    }
    // The panel on the map is what a weather warning is about.
    if (kind.isWarning) return state.popUntil((route) => route.isFirst);
    state.push(
      MaterialPageRoute<void>(
        builder: (_) => switch (kind) {
          NoticeKind.mapUpdates => const RegionsScreen(),
          NoticeKind.thanks => const MyReportingScreen(),
          NoticeKind.weather || NoticeKind.nuclear => throw StateError('handled above'),
        },
      ),
    );
  }

  final notifications = await SystemNotifications.start(onTap: open);

  // Where you are: GPS first; when it can't get a fix, the towers the phone
  // hears, placed with the downloaded maps' tower packs. Read from the
  // device only: positioning must never wait on the network.
  final locator = DeviceLocator()
    ..addRoughSource(
      TowerLocator(
        loadPacks: () async {
          final packs = <CellPack>[];
          for (final region in regions.readyRegions) {
            try {
              if (await regions.files.readPack(region.id, SidePack.cells) case final bytes?) {
                packs.add(CellPack.decode(bytes));
              }
            } on Object catch (error) {
              debugPrint('Cell-tower pack for ${region.id} unreadable: $error');
            }
          }
          return packs;
        },
      ).locate,
    );

  // Regions finish loading in the background (the server check can be
  // slow); the home screen shows the map as soon as local state is ready.
  regions.load();
  // The hills under each downloaded map, for when there is no signal.
  final heights = Heights(gate: network);
  if (!kIsWeb) regions.addListener(() => unawaited(heights.keep(regions.readyRegions)));
  // Reports are sent and fetched every half minute, so they are the first to
  // notice that the map server can be reached again.
  hazards.addListener(() {
    if (hazards.syncStatus == SyncStatus.synced) unawaited(regions.serverAnswered());
  });
  await hazards.load();
  await complaints.load();

  // Most of what drifts arrives with no wind: an official wildfire is a
  // position and a size, and a report made by hand holds the wind of the
  // minute it was made. This looks the wind up for those places and keeps
  // a day of it, so their smoke has a cloud, a time it reaches you and
  // something moving in it, offline as well.
  final hazardWinds = HazardWinds(prefs: prefs, settings: settings, gate: network);
  hazards.localWind = hazardWinds.forHazard;
  hazards.lookingAt = hazardWinds.lookNear;
  hazardWinds.addListener(hazards.windsChanged);
  hazards.addListener(() => hazardWinds.want(hazards.hazards));
  hazards.windsChanged();
  hazardWinds.want(hazards.hazards);

  // Lives as long as the app does, by listening to the settings.
  WorldWidget(settings);

  final weather = WeatherAlerts(
    prefs: prefs,
    settings: settings,
    gate: network,
    solar: SolarStorms(prefs: prefs, settings: settings, gate: network),
    alertReady: AlertReady(prefs: prefs, settings: settings, gate: network),
  );
  // One trip for the phone and the car. The car gets it before there is a
  // screen: it may be all that was started (see lib/trip/app_trip.dart).
  final trip = AppTrip(
    regions: regions,
    hazardRepo: hazards,
    settings: settings,
    locator: locator,
    network: network,
    weather: weather,
    saved: places,
    recent: recent,
    parked: ParkedCar.from(prefs),
    favorites: favorites,
    speeds: SharedSpeeds(gate: network),
    works: RoadWorks(gate: network),
  );
  // Newer maps come by themselves on Wi-Fi; of the others there is word.
  final updater = MapUpdater(
    regions: regions,
    settings: settings,
    busy: () => trip.drive.active || trip.directions.destination != null,
  )..start();
  UpdateWatcher(regions: regions, settings: settings, notifications: notifications, updater: updater).start();
  // The car's screens have no room for the terms of use. Until they are agreed
  // to on the phone, the car says to open Holdfast there.
  if (CarLink.supported) settings.onceAgreed(termsVersion, () => unawaited(CarLink().attach(PhoneTrip.of(trip))));
  // Before there is a screen as well: Android starts the app for a new
  // appointment, to have the way there worked out.
  final calendar = CalendarTrips(prefs: prefs, trip: trip, saved: places, locator: locator, network: network);
  await somebodyLooking();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: network),
        ChangeNotifierProvider.value(value: favorites),
        ChangeNotifierProvider.value(value: regions),
        ChangeNotifierProvider.value(value: hazards),
        Provider<Complaints>.value(value: complaints),
        Provider<AccountService?>.value(value: accounts),
        ChangeNotifierProvider(
          create: (_) => AirQuality(prefs: prefs, settings: settings, gate: network),
        ),
        ChangeNotifierProvider.value(value: weather),
        // The whole world, made when somebody first looks at some of it.
        ChangeNotifierProvider(
          create: (_) => WorldFeed(prefs: prefs, gate: network, onAnswer: WorldWidget.picture),
        ),
        // One locator for the whole app, so the dot survives screen changes.
        ChangeNotifierProvider.value(value: locator),
        Provider<Heights?>.value(value: heights),
        // The active map's airports, for the hazard sheets.
        ChangeNotifierProvider(create: (_) => KnownAirports()),
        Provider<Notifications>.value(value: notifications),
        Provider<AppTrip?>.value(value: trip),
        ChangeNotifierProvider<SavedPlaces?>.value(value: places),
        ChangeNotifierProvider<RecentPlaces?>.value(value: recent),
        ChangeNotifierProvider<CalendarTrips?>.value(value: calendar),
      ],
      child: HoldfastApp(navigatorKey: navigator, showIntro: settings.showIntro && !trip.drive.active),
    ),
  );
}
