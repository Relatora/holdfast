import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../net/network_gate.dart';
import '../areas/saved_area.dart';
import '../areas/saved_areas.dart';
import '../map/map_files.dart';
import '../pois/poi_index.dart';
import '../routing/area_streets.dart';
import '../routing/streets_file.dart';
import 'region.dart';
import 'region_files.dart';
import 'region_state.dart';

export 'region_state.dart';

/// Why a region can't be downloaded right now.
enum UnavailableReason {
  /// The user turned on offline mode.
  offlineMode,
  serverUnreachable,
  tooBig,
  notHosted,
}

/// The catalog of regions, what the server hosts, and what's on this device.
///
/// Region availability comes from the server's `index.json`, which lists the
/// files it actually has with their real sizes, plus how large a region it
/// is willing to build on request. The catalog shipped inside the app
/// supplies names, bounding boxes and measured sizes, so the list still
/// renders (marked unavailable) when the server can't be reached.
///
/// Getting a region the server doesn't host yet is two steps that look like
/// one to the user: ask the server to prepare it (following its progress),
/// then download it as usual. See [download].
///
/// Downloaded maps age. The server rebuilds hosted regions from fresh
/// OpenStreetMap data and reports each one's `builtAt`; the store remembers
/// which build every map on this device came from and offers an update when
/// the server's is newer ([updateAvailable], [update]).
class RegionStore extends ChangeNotifier {
  RegionStore({RegionFiles? files, http.Client? client, this.network})
      : files = files ?? RegionFiles(),
        _client = client ?? http.Client() {
    network?.addListener(_onNetworkChanged);
    areas.addListener(_onAreasChanged);
  }

  final RegionFiles files;
  final http.Client _client;

  /// The places saved outside the catalog. Whatever is asked here about a
  /// [SavedArea] is answered by it.
  late final SavedAreas areas = SavedAreas(files: files, client: _client, network: network);

  /// The first map on a device becomes the active one, also when it is an
  /// area.
  void _onAreasChanged() {
    if (loaded && _activeId == null) {
      _activeId = readyRegions.firstOrNull?.id;
      if (_activeId != null) unawaited(_persist());
    }
    notifyListeners();
  }

  /// Offline mode: while it is on, nothing is downloaded, prepared or
  /// updated, and the server isn't asked what it hosts. Maps already on the
  /// device are unaffected.
  final NetworkGate? network;

  bool get offlineMode => network?.online == false;

  /// Back online: find out what changed while the app was offline.
  void _onNetworkChanged() {
    if (offlineMode) {
      for (final cancel in _cancels.values) {
        cancel.cancel();
      }
      areas.pause();
      notifyListeners();
    } else {
      refreshHosted();
    }
  }

  @override
  void dispose() {
    network?.removeListener(_onNetworkChanged);
    areas.dispose();
    super.dispose();
  }

  static const _kReady = 'readyRegions';
  static const _kActive = 'activeRegion';

  /// The last [planetUrl] the server gave.
  static const _kPlanet = 'planetUrl';

  /// The server build each downloaded map came from: {id: ISO time}.
  static const _kBuiltAt = 'regionBuiltAt';

  /// The server build a partial download belongs to: {id: ISO time}.
  static const _kPartOf = 'regionPartBuiltAt';

  /// Maps somebody asked for that aren't all here.
  static const _kWanted = 'regionsWanted';

  List<Region> regions = const [];
  final Map<String, int> _hostedBytes = {};
  final Map<String, bool> _hostedPois = {};
  /// Side packs the server hosts, per region id, and their bytes.
  final Map<String, Map<SidePack, int>> _hostedPacks = {};

  /// When the server last built each region it hosts.
  final Map<String, DateTime> _hostedBuiltAt = {};

  /// When the server built each region's basemap, which can be older than its
  /// places, and how many bytes there are besides it.
  final Map<String, DateTime> _hostedMapBuiltAt = {};
  final Map<String, int> _hostedExtras = {};

  /// Which server build each map on this device is.
  Map<String, DateTime> _builtAt = {};

  /// Which server build each partial download belongs to.
  Map<String, DateTime> _partOf = {};

  Set<String> _wanted = {};

  /// Whether the download of [region] was cut off, by a lost connection or
  /// because the app was closed, and nobody has called it off.
  bool isUnfinished(Region region) =>
      _wanted.contains(region.id) &&
      !_ready.contains(region.id) &&
      switch (stateOf(region).phase) {
        RegionPhase.downloading || RegionPhase.preparing || RegionPhase.updating => false,
        _ => true,
      };

  /// The maps of [isUnfinished] that can go on now.
  List<Region> get unfinished => [
    if (serverReachable && !offlineMode)
      for (final id in _wanted)
        if (byId(id) case final region? when isUnfinished(region)) region,
  ];

  /// All that comes with [region] when it is downloaded: a country's streets
  /// and house numbers are half as much again as its map.
  int downloadSizeOf(Region region) =>
      region is SavedArea ? sizeOf(region) : sizeOf(region) + (_hostedExtras[region.id] ?? 0);

  /// Counts the updates applied to each region in this session. Anything
  /// that caches a region's data keys it by [dataKey], which includes this,
  /// so an update makes the caches load the new files.
  final Map<String, int> _revisions = {};

  /// Why the last update of a region failed. The old map is still there.
  final Map<String, String> _updateErrors = {};
  final Map<String, RegionState> _states = {};
  final Map<String, DownloadCancel> _cancels = {};

  /// Regions whose server-side preparation this store is following.
  final Set<String> _watching = {};

  /// Largest region the server builds on demand; null when it doesn't.
  int? prepareMaxBytes;

  /// The newest Protomaps planet build, as the server last reported it.
  /// Online, the map streams the world from it. Builds are deleted within
  /// days, so the catalog's own URL for the world soon stops working.
  ///
  /// Remembered between runs: the world streams from Protomaps, not from
  /// the map server, so it can be shown while that one is out of reach.
  String? planetUrl;

  /// How often to ask the server how a preparation is going.
  @visibleForTesting
  static Duration pollInterval = const Duration(seconds: 1);
  Set<String> _ready = {};
  String? _activeId;
  bool loaded = false;
  bool serverReachable = false;

  /// Loads the bundled catalog and local state, then asks the server what it
  /// hosts. Never throws: a dead server just means fewer downloadable regions.
  Future<void> load({AssetBundle? bundle}) async {
    try {
      final raw = await (bundle ?? rootBundle).loadString('assets/regions/catalog.json');
      final json = jsonDecode(raw) as Map<String, Object?>;
      regions = [
        for (final item in json['regions']! as List<Object?>)
          Region.fromJson((item! as Map).cast<String, Object?>()),
      ];
    } catch (error) {
      // A broken catalog must not block start-up: the map, hazards and any
      // already-downloaded region keep working without it.
      debugPrint('Region catalog failed to load: $error');
    }

    final prefs = await SharedPreferences.getInstance();
    _ready = (prefs.getStringList(_kReady) ?? const []).toSet();
    if (files.storesOffline) {
      // Trust the disk over the preference: files may have been cleared.
      for (final id in _ready.toList()) {
        final hasBasemap = await files.isDownloaded(id);
        if (await files.isDamaged(id)) {
          _damaged[id] = (basemap: !hasBasemap);
        } else if (!hasBasemap) {
          _ready.remove(id);
        }
      }
    }
    await _lookForStreets();
    _builtAt = _readTimes(prefs, _kBuiltAt);
    _partOf = _readTimes(prefs, _kPartOf);
    _wanted = {...?prefs.getStringList(_kWanted)}..removeAll(_ready);
    await areas.load();
    _activeId = prefs.getString(_kActive);
    planetUrl = prefs.getString(_kPlanet);
    if (_activeId != null && !_isReady(_activeId)) _activeId = null;
    _activeId ??= _firstReady;

    loaded = true;
    notifyListeners();
    await refreshHosted();
  }

  /// Something else got through to the map server. If it was out of reach
  /// when it was last asked what it has, it is asked again: an app opened
  /// with no signal would otherwise not know until the next check, hours
  /// later, and show no world and no updates till then.
  Future<void> serverAnswered() async {
    if (!loaded || serverReachable || _asking) return;
    await refreshHosted();
  }

  bool _asking = false;

  Future<void> _rememberPlanet(String? url) async {
    // A server that has only just started may not have looked yet.
    if (url == null || url == planetUrl) return;
    planetUrl = url;
    await (await SharedPreferences.getInstance()).setString(_kPlanet, url);
  }

  /// Re-reads the server's `index.json`.
  Future<void> refreshHosted() async {
    if (offlineMode) {
      notifyListeners();
      return;
    }
    _asking = true;
    try {
      final response = await _client
          .get(Uri.parse('${Config.regionsUrl}/index.json'))
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) throw StateError('HTTP ${response.statusCode}');
      final body = jsonDecode(response.body) as Map<String, Object?>;
      final index = body['regions']! as Map;
      _hostedBytes.clear();
      _hostedPois.clear();
      _hostedPacks.clear();
      _hostedBuiltAt.clear();
      _hostedMapBuiltAt.clear();
      _hostedExtras.clear();
      index.forEach((id, value) {
        final entry = (value as Map).cast<String, Object?>();
        _hostedBytes[id as String] = (entry['pmtilesBytes']! as num).toInt();
        // Servers before 0.4 don't send it: no updates are offered.
        if (DateTime.tryParse(entry['builtAt'] as String? ?? '') case final built?) {
          _hostedBuiltAt[id] = built;
        }
        if (DateTime.tryParse(entry['mapBuiltAt'] as String? ?? '') case final built?) {
          _hostedMapBuiltAt[id] = built;
        }
        _hostedExtras[id] = [
          for (final key in ['poisBytes', for (final pack in SidePack.values) pack.indexKey])
            if (entry[key] case final num bytes) bytes.toInt(),
        ].fold(0, (sum, bytes) => sum + bytes);
        _hostedPois[id] = entry['poisBytes'] != null;
        _hostedPacks[id] = {
          for (final pack in SidePack.values)
            if (entry[pack.indexKey] case final num bytes) pack: bytes.toInt(),
        };
      });
      // Older servers send neither key: no on-demand preparation.
      final prepare = (body['prepare'] as Map?)?.cast<String, Object?>();
      prepareMaxBytes = prepare?['enabled'] == true ? (prepare!['maxBytes'] as num?)?.toInt() : null;
      await _rememberPlanet(body['planet'] as String?);
      serverReachable = true;
      // Maps downloaded before the app tracked builds have no record. Take
      // them to be the build the server has now: the alternative, offering
      // every old map as an update at once, would ask for gigabytes on the
      // strength of a guess. The next real rebuild is then offered as usual.
      var adopted = false;
      for (final id in _ready) {
        if (!_builtAt.containsKey(id) && _hostedBuiltAt[id] != null) {
          _builtAt[id] = _hostedBuiltAt[id]!;
          adopted = true;
        }
      }
      if (adopted) await _persist();
      // Pick up work started before the app last closed, so its progress
      // shows instead of a plain download button.
      final jobs = (body['jobs'] as Map?)?.cast<String, Object?>() ?? const {};
      jobs.forEach((id, value) {
        final state = (value as Map)['state'];
        final region = byId(id);
        if (region != null && (state == 'queued' || state == 'running') && !_watching.contains(id)) {
          download(region);
        }
      });
    } catch (_) {
      serverReachable = false;
    } finally {
      _asking = false;
    }
    notifyListeners();
    await areas.refresh();
    unawaited(fillIn());
  }

  /// The largest file that comes without asking: a few seconds, also on a
  /// phone's own connection.
  static const _smallPack = 6 << 20;
  bool _filling = false;

  /// What didn't arrive whole, by file name and announced size. Not asked for
  /// again until the app restarts or the server has another: this runs with
  /// every look at the server, also on somebody's mobile data.
  final Set<(String, int)> _broken = {};

  /// Gets the small files that maps on this device were saved without,
  /// because there were none then: whoever has a map expects to find the
  /// shops on it, and wouldn't think of updating the map for that.
  ///
  /// Only what is missing. A newer one of what is here is an update, and
  /// comes when that is asked for.
  @visibleForTesting
  Future<void> fillIn() async {
    if (_filling || !files.storesOffline || offlineMode || !serverReachable) return;
    _filling = true;
    try {
      for (final id in _ready.toList()) {
        for (final MapEntry(key: pack, value: bytes) in {...?_hostedPacks[id]}.entries) {
          if (bytes > _smallPack || offlineMode || !_ready.contains(id) || _states.containsKey(id)) continue;
          final file = (pack.fileName(id), bytes);
          if (_broken.contains(file) || await files.packSource(id, pack) != null) continue;
          final response = await _client
              .get(Uri.parse('${Config.regionsUrl}/${pack.fileName(id)}'))
              .timeout(const Duration(seconds: 60));
          // Half a file would find half the shops, for good.
          if (response.statusCode != 200 || response.bodyBytes.length != bytes) {
            _broken.add(file);
            continue;
          }
          // The map may have been deleted meanwhile, or be on its way anew.
          if (!_ready.contains(id) || _states.containsKey(id)) continue;
          await files.savePack(id, pack, response.bodyBytes);
          if (pack == SidePack.streets) _withoutStreets.remove(id);
        }
      }
    } on Exception catch (e) {
      debugPrint('Not all files of the maps are here: $e'); // The next look tries again.
    } finally {
      _filling = false;
    }
  }

  // ---- Queries -------------------------------------------------------------

  bool _isReady(String? id) => switch (areas.byId(id)) {
    final area? => areas.isReady(area),
    null => _ready.contains(id),
  };

  String? get _firstReady => _ready.firstOrNull ?? readyRegions.firstOrNull?.id;

  /// The catalog and the saved areas.
  Iterable<Region> get everyMap => areas.list.cast<Region>().followedBy(regions);

  Region? byId(String? id) {
    if (areas.byId(id) case final area?) return area;
    for (final region in regions) {
      if (region.id == id) return region;
    }
    return null;
  }

  List<Region> atLevel(RegionLevel level) => [
        for (final region in regions)
          if (region.level == level) region,
      ];

  /// Regions on this device (or chosen for streaming on the web).
  List<Region> get readyRegions => [
        for (final region in regions)
          if (_ready.contains(region.id)) region,
        ...areas.list.where(areas.isReady),
      ];

  Region? get activeRegion => byId(_activeId);

  bool isHosted(Region region) => region.remoteUrl != null || _hostedBytes.containsKey(region.id);

  /// Where to stream the planet build from, or null when the server named
  /// none. Phones and desktops read it straight from Protomaps' CDN.
  /// Browsers can't (Protomaps sends no CORS headers), so the web app reads
  /// it through the server's proxy, which passes on small range requests.
  String? get streamUrl {
    final planet = planetUrl;
    if (planet == null) return null;
    return files.storesOffline ? planet : '${Config.regionsUrl}/planet.pmtiles';
  }

  /// Where a region that streams from its own source (the whole world)
  /// really is: the server's current planet build when it named one.
  String? remoteUrlOf(Region region) =>
      region.remoteUrl == null ? null : (region.level == RegionLevel.world ? streamUrl : null) ?? region.remoteUrl;

  /// The real size if the server reported it, else the catalog estimate.
  int sizeOf(Region region) => _hostedBytes[region.id] ?? region.approxBytes;

  /// True when [sizeOf] is an estimate rather than the server's number.
  bool isEstimate(Region region) => region is! SavedArea && !_hostedBytes.containsKey(region.id);

  /// The maps here with an empty file, and whether it is the basemap. An
  /// update brings it back, also when the server has nothing newer.
  final Map<String, ({bool basemap})> _damaged = {};

  /// Countries on this device without the streets that should come with them:
  /// they were downloaded before there were any.
  final Set<String> _withoutStreets = {};

  Future<void> _lookForStreets() async {
    _withoutStreets.clear();
    for (final region in regions) {
      if (region.sources.isEmpty || !_ready.contains(region.id)) continue;
      if (await files.packSource(region.id, SidePack.streets) == null) _withoutStreets.add(region.id);
    }
  }

  /// Whether there are streets on this device to find a way with in [region].
  /// A browser reads a city's from the server, and no country's.
  bool streetsHere(Region region) => region.hasStreets && !_withoutStreets.contains(region.id);

  bool _canHaveStreets(Region region) =>
      _withoutStreets.contains(region.id) && (_hostedPacks[region.id]?.containsKey(SidePack.streets) ?? false);

  /// True when the server has a newer build of a map stored on this device,
  /// or what is missing from it.
  /// Never on the web, which streams the server's current files anyway.
  bool updateAvailable(Region region) {
    if (region is SavedArea) return areas.updateAvailable(region);
    if (offlineMode || !files.storesOffline || !_ready.contains(region.id)) return false;
    final hosted = _hostedBuiltAt[region.id];
    final local = _builtAt[region.id];
    return hosted != null && (_damaged.containsKey(region.id) || _canHaveStreets(region) || local != null && hosted.isAfter(local));
  }

  /// Whether the update waiting for [region] leaves its basemap as it is:
  /// new places or cell towers, a few megabytes where the map can be
  /// gigabytes. Servers before 0.19 don't say, so there it never does.
  bool isSmallUpdate(Region region) {
    final map = _hostedMapBuiltAt[region.id], local = _builtAt[region.id];
    if (_damaged[region.id]?.basemap ?? false) return false;
    return updateAvailable(region) && map != null && local != null && !map.isAfter(local);
  }

  /// How much there is to download for the update waiting for [region].
  int updateSizeOf(Region region) => region is SavedArea
      ? areas.updateSizeOf(region)
      : isSmallUpdate(region) ? _hostedExtras[region.id] ?? 0 : sizeOf(region);

  /// What the update brings that an area was saved without, in words; null
  /// when it is a newer map. See [SavedAreas.updateBrings]. Of other maps only
  /// a country can lack something: its streets.
  String? updateBrings(Region region) => region is SavedArea
      ? areas.updateBrings(region)
      : isSmallUpdate(region) && _canHaveStreets(region) ? 'for directions' : null;

  /// Maps on this device with an update waiting, in [deviceRegions] order.
  List<Region> get updatable => [
        for (final region in deviceRegions)
          if (updateAvailable(region) && stateOf(region).phase == RegionPhase.ready) region,
      ];

  /// When the copy of [region] on this device was built by the server, if
  /// known.
  DateTime? builtAt(Region region) => region is SavedArea ? areas.builtAt(region) : _builtAt[region.id];

  /// Names the newer build waiting for [region], so a notification about it
  /// goes out once: `<id>@<server build time>`. Null when none is waiting.
  String? updateKey(Region region) {
    if (!updateAvailable(region)) return null;
    final built = region is SavedArea ? areas.hostedAt(region) : _hostedBuiltAt[region.id];
    return '${region.id}@${built!.toUtc().toIso8601String()}';
  }

  /// Why the last update of [region] failed, if it did.
  String? updateError(Region region) =>
      region is SavedArea ? areas.updateError(region) : _updateErrors[region.id];

  /// Changes whenever [region]'s files on this device are replaced. Use it
  /// (not the id) as the key for anything decoded from them.
  String dataKey(Region region) =>
      region is SavedArea ? areas.dataKey(region) : '${region.id}#${_revisions[region.id] ?? 0}';

  RegionState stateOf(Region region) {
    if (region is SavedArea) return areas.stateOf(region);
    final explicit = _states[region.id];
    if (explicit != null) return explicit;
    if (_ready.contains(region.id)) return const RegionState(RegionPhase.ready);
    if (offlineMode) return const RegionState(RegionPhase.unavailable);
    if (isHosted(region)) return const RegionState(RegionPhase.available);
    return RegionState(unavailableReason(region) == null ? RegionPhase.preparable : RegionPhase.unavailable);
  }

  /// Why [region] can be neither downloaded nor prepared, or null if it can.
  UnavailableReason? unavailableReason(Region region) {
    if (offlineMode) return UnavailableReason.offlineMode;
    if (isHosted(region)) return null;
    if (!serverReachable) return UnavailableReason.serverUnreachable;
    final max = prepareMaxBytes;
    if (max == null) return UnavailableReason.notHosted;
    if (region.approxBytes > max) return UnavailableReason.tooBig;
    return null;
  }

  /// Regions stored on, or on their way to, this device: the "On this
  /// device" list, with the active map first.
  List<Region> get deviceRegions {
    final list = [
      for (final region in regions)
        if (_ready.contains(region.id) || _states.containsKey(region.id) || _wanted.contains(region.id)) region,
      ...areas.list,
    ];
    // Stable sort: only the active map moves; the rest keep catalog order.
    final active = list.where((r) => r.id == _activeId).toList();
    return [...active, ...list.where((r) => r.id != _activeId)];
  }

  /// Regions whose name, or whose parent's name, contains [query]
  /// ("ontario" also finds Ottawa and Sarnia).
  List<Region> search(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    bool matches(Region? r) => r != null && r.name.toLowerCase().contains(needle);
    return [
      for (final region in everyMap)
        if (matches(region) || matches(byId(region.parentId))) region,
    ];
  }

  /// The basemaps of everything that can be drawn without asking anybody:
  /// the maps on this device (on the web, those chosen for streaming), the
  /// active one first.
  Future<MapFiles> mapFiles() async => MapFiles(
        [
          for (final region in deviceRegions)
            if (region is! SavedArea)
              if (stateOf(region).phase case RegionPhase.ready || RegionPhase.updating)
                // One that can't be opened would keep all the others shut.
                if (!files.storesOffline || await files.isDownloaded(region.id)) await basemapSource(region),
        ],
        squares: await areas.mapFiles(),
      );

  /// A path or URL the map can open for [region].
  Future<String> basemapSource(Region region) async {
    if (files.storesOffline && await files.isDownloaded(region.id)) {
      return files.basemapSource(region.id);
    }
    return remoteUrlOf(region) ?? '${Config.regionsUrl}/${region.id}.pmtiles';
  }

  /// The places on the map of [region]; null when it has none, or they can't
  /// be had now.
  ///
  /// Whoever asks gets the same ones, for as long as somebody has them: the
  /// map and the trip each keep the places they need, once in memory.
  Future<PoiIndex?> placesOf(Region region) {
    final key = dataKey(region);
    if (_places[key]?.target case final places?) return Future.value(places);
    return _readingPlaces[key] ??= _readPlaces(region).then((places) {
      if (places != null) _places[key] = WeakReference(places);
      return places;
    }).whenComplete(() {
      _readingPlaces.remove(key);
    });
  }

  final Map<String, WeakReference<PoiIndex>> _places = {};
  final Map<String, Future<PoiIndex?>> _readingPlaces = {};

  Future<PoiIndex?> _readPlaces(Region region) async {
    if (region is SavedArea) return areas.placesOf(region);
    final raw = await poisJson(region);
    try {
      return raw == null ? null : PoiIndex.fromPack(jsonDecode(raw) as Map<String, Object?>);
    } on FormatException catch (error) {
      debugPrint('The places of ${region.id} are unreadable: $error');
      return null; // The map itself still works.
    }
  }

  /// The streets of a region that has them in squares, as a saved area does.
  Future<AreaStreets?> streetsOf(Region region) async {
    if (region is SavedArea) return areas.streetsOf(region);
    final file = await files.packSource(region.id, SidePack.streets);
    final squares = file == null ? const <String, String>{} : squaresIn(file);
    return squares.isEmpty ? null : AreaStreets(squares);
  }

  /// Where the [pack]s of [region] are on this device, for `readSource`: one
  /// for a map, and for an area one for each of its squares that has it.
  Future<List<String>> packSources(Region region, SidePack pack) async => [
    for (final id in region is SavedArea ? region.squares : [region.id]) ?await files.packSource(id, pack),
  ];

  /// The region's POI pack, from disk or (on the web) from the server.
  Future<String?> poisJson(Region region) async {
    if (files.storesOffline) {
      final local = await files.readPois(region.id);
      if (local != null) return local;
    }
    try {
      final response = await _client
          .get(Uri.parse('${Config.regionsUrl}/${region.id}.pois.json'))
          .timeout(const Duration(seconds: 15));
      return response.statusCode == 200 ? utf8.decode(response.bodyBytes) : null;
    } catch (_) {
      return null;
    }
  }

  /// One of the region's side packs, from disk or (on the web) from the
  /// server. Null when the region has none.
  Future<Uint8List?> sidePack(Region region, SidePack pack) async {
    // An area has them by the square: see [streetsOf].
    if (region is SavedArea) return null;
    if (files.storesOffline) {
      final local = await files.readPack(region.id, pack);
      if (local != null) return local;
    }
    try {
      final response = await _client
          .get(Uri.parse('${Config.regionsUrl}/${pack.fileName(region.id)}'))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) return null;
      // Keep it: next time it works with no network.
      if (files.storesOffline && _ready.contains(region.id)) {
        await files.savePack(region.id, pack, response.bodyBytes);
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  // ---- Actions -------------------------------------------------------------

  /// Downloads [region], first asking the server to prepare it when it
  /// doesn't host it yet.
  Future<void> download(Region region) async {
    if (region is SavedArea) return areas.download(region);
    // Two at once would write to the same files.
    if (!_starting.add(region.id)) return;
    try {
      await _download(region);
    } finally {
      _starting.remove(region.id);
      _paused.remove(region.id);
    }
  }

  final Set<String> _starting = {};

  Future<void> _download(Region region) async {
    final phase = stateOf(region).phase;
    if (phase case RegionPhase.downloading || RegionPhase.preparing || RegionPhase.updating) return;
    if (offlineMode) return;
    // Downloading a map that is already here is an update: it keeps working
    // (and showing as ready) while the new build arrives beside it.
    final updating = _ready.contains(region.id);
    if (!updating && _wanted.add(region.id)) await _persist();
    if (!updating && (!isHosted(region) || _missingSupplies(region))) {
      final prepared = await _prepare(region);
      if (!prepared) return;
    }
    final keepsMap = updating && isSmallUpdate(region);
    final downloadingPhase = updating ? RegionPhase.updating : RegionPhase.downloading;
    _updateErrors.remove(region.id);

    // A partial download of an older build can't be continued: its bytes
    // and the new build's would make one corrupt file.
    final build = _hostedBuiltAt[region.id];
    final restart = build != null && _partOf[region.id] != null && _partOf[region.id] != build;
    if (build != null) {
      _partOf[region.id] = build;
      await _persist();
    }

    final cancel = _cancels[region.id] = DownloadCancel();
    final total = updating && keepsMap ? updateSizeOf(region) : downloadSizeOf(region);
    var packs = 0;
    _states[region.id] = RegionState(downloadingPhase, total: total);
    notifyListeners();
    try {
      await files.download(
        regionId: region.id,
        basemap: keepsMap ? null : Uri.parse(remoteUrlOf(region) ?? '${Config.regionsUrl}/${region.id}.pmtiles'),
        pois: (_hostedPois[region.id] ?? false)
            ? Uri.parse('${Config.regionsUrl}/${region.id}.pois.json')
            : null,
        packs: {
          for (final pack in _hostedPacks[region.id]?.keys ?? const <SidePack>[])
            pack: Uri.parse('${Config.regionsUrl}/${pack.fileName(region.id)}'),
        },
        cancel: cancel,
        restart: restart,
        onPacks: (received) {
          packs = received;
          _states[region.id] = RegionState(downloadingPhase, received: received, total: math.max(total, received));
          notifyListeners();
        },
        onProgress: (received, map) {
          _states[region.id] = RegionState(downloadingPhase, received: packs + received, total: packs + map);
          notifyListeners();
        },
      );
      _states.remove(region.id);
      _wanted.remove(region.id);
      _ready.add(region.id);
      _activeId ??= region.id; // the first map becomes the active one
      _partOf.remove(region.id);
      _damaged.remove(region.id);
      if (build != null) _builtAt[region.id] = build;
      if (updating) _revisions[region.id] = (_revisions[region.id] ?? 0) + 1;
      await _lookForStreets();
      await _persist();
    } on DownloadCancelledException {
      _states.remove(region.id);
      await _calledOff(region);
    } catch (error) {
      final full = isFull(error);
      if (full) {
        _wanted.remove(region.id);
        // Half a map would hold on to the last room there is.
        _partOf.remove(region.id);
        await files.discardParts(region.id).catchError((_) {});
      }
      final why = full ? noRoom : '$error';
      if (updating) {
        // The old map is untouched: keep it usable and say why the update
        // didn't happen.
        _states.remove(region.id);
        _updateErrors[region.id] = why;
      } else {
        _states[region.id] = RegionState(RegionPhase.failed, error: why);
      }
    } finally {
      _cancels.remove(region.id);
      notifyListeners();
    }
  }

  /// A hosted region missing a side pack the server can build for it: a
  /// city or province without its supply list, or a city without its
  /// routing or population pack (Overpass is a shared service and
  /// sometimes overloaded).
  /// Asking the server to prepare it again builds just what is missing, so
  /// the download isn't a map with no supplies or directions.
  bool _missingSupplies(Region region) {
    if (prepareMaxBytes == null || region.remoteUrl != null || !_hostedBytes.containsKey(region.id)) return false;
    final city = region.level == RegionLevel.city;
    final supplies = city || region.level == RegionLevel.province;
    final packs = _hostedPacks[region.id]?.keys ?? const <SidePack>[];
    return (supplies && !(_hostedPois[region.id] ?? false)) ||
        (city && !packs.contains(SidePack.routing)) ||
        (supplies && !packs.contains(SidePack.population));
  }

  /// Asks the server to build [region] and follows its progress. Returns
  /// true once the files are hosted.
  ///
  /// The server-side job can't be cancelled from here (another device may
  /// want the same region), so cancelling only stops waiting; the region
  /// then shows as available once the server finishes.
  Future<bool> _prepare(Region region) async {
    final cancel = _cancels[region.id] = DownloadCancel();
    _watching.add(region.id);
    _states[region.id] = RegionState(RegionPhase.preparing, total: region.approxBytes, step: 'queued');
    notifyListeners();
    final url = Uri.parse('${Config.regionsUrl}/${region.id}/prepare');
    try {
      var response = await _client.post(url).timeout(const Duration(seconds: 15));
      while (true) {
        final job = (jsonDecode(response.body) as Map).cast<String, Object?>();
        if (response.statusCode >= 400) {
          throw StateError(job['error'] as String? ?? 'HTTP ${response.statusCode}');
        }
        switch (job['state']) {
          case 'done':
            _states.remove(region.id);
            await refreshHosted();
            return isHosted(region);
          case 'failed':
            throw StateError(job['error'] as String? ?? 'Preparation failed');
        }
        _states[region.id] = RegionState(
          RegionPhase.preparing,
          received: (job['bytesDone'] as num? ?? 0).toInt(),
          total: (job['bytesTotal'] as num? ?? region.approxBytes).toInt(),
          step: job['state'] == 'queued' ? 'queued' : job['step'] as String?,
        );
        notifyListeners();
        await Future<void>.delayed(pollInterval);
        if (cancel.isCancelled) {
          _states.remove(region.id);
          await _calledOff(region);
          return false;
        }
        response = await _client.get(url).timeout(const Duration(seconds: 15));
      }
    } on StateError catch (error) {
      // The server said no: asking again by itself won't change that.
      _states[region.id] = RegionState(RegionPhase.failed, error: '$error');
      _wanted.remove(region.id);
      await _persist();
      return false;
    } catch (error) {
      _states[region.id] = RegionState(RegionPhase.failed, error: '$error');
      return false;
    } finally {
      _watching.remove(region.id);
      _cancels.remove(region.id);
      notifyListeners();
    }
  }

  /// Replaces [region]'s files with the server's newer build.
  Future<void> update(Region region) => download(region);

  /// Updates every map in [updatable], one after another: they share one
  /// connection, so running them side by side would only slow each down.
  Future<void> updateAll() async {
    for (final region in updatable) {
      await update(region);
    }
  }

  final Set<String> _paused = {};

  /// [region] was stopped: for good, unless it was only for now.
  Future<void> _calledOff(Region region) async {
    if (_paused.contains(region.id)) return;
    _wanted.remove(region.id);
    await _persist();
  }

  /// Stops the download of [region]. Only [forNow], it goes on by itself.
  void cancelDownload(Region region, {bool forNow = false}) {
    if (region is SavedArea) return unawaited(areas.stop(region));
    final cancel = _cancels[region.id];
    if (cancel == null) return;
    if (forNow) _paused.add(region.id);
    cancel.cancel();
  }

  Future<void> remove(Region region) async {
    if (region is SavedArea) {
      await areas.remove(region);
    } else {
      await files.delete(region.id);
    }
    _ready.remove(region.id);
    _states.remove(region.id);
    _builtAt.remove(region.id);
    _partOf.remove(region.id);
    _wanted.remove(region.id);
    _updateErrors.remove(region.id);
    if (_activeId == region.id) _activeId = _firstReady;
    await _persist();
    notifyListeners();
  }

  Future<void> activate(Region region) async {
    if (!_isReady(region.id)) return;
    _activeId = region.id;
    await _persist();
    notifyListeners();
  }

  static Map<String, DateTime> _readTimes(SharedPreferences prefs, String key) {
    try {
      final raw = jsonDecode(prefs.getString(key) ?? '{}') as Map<String, Object?>;
      return {
        for (final MapEntry(:key, :value) in raw.entries) key: ?DateTime.tryParse(value as String? ?? ''),
      };
    } on FormatException {
      return {};
    }
  }

  static String _writeTimes(Map<String, DateTime> times) =>
      jsonEncode({for (final MapEntry(:key, :value) in times.entries) key: value.toUtc().toIso8601String()});

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kReady, _ready.toList());
    await prefs.setString(_kBuiltAt, _writeTimes(_builtAt));
    await prefs.setString(_kPartOf, _writeTimes(_partOf));
    await prefs.setStringList(_kWanted, _wanted.toList());
    if (_activeId == null) {
      await prefs.remove(_kActive);
    } else {
      await prefs.setString(_kActive, _activeId!);
    }
  }
}
