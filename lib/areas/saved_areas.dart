import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../map/map_files.dart';
import '../net/network_gate.dart';
import '../pois/poi_index.dart';
import '../regions/region_files.dart';
import '../regions/region_state.dart';
import '../routing/area_streets.dart';
import 'area_status.dart';
import 'saved_area.dart';

/// The areas on this device, and those on their way.
///
/// Saving one takes up to three steps, which it goes through by itself: the
/// server is asked for it, prepares what nobody has asked for before (which
/// can take a while), and then its squares are downloaded. All of it goes on
/// where it was after the connection drops or the app is closed.
///
/// Areas that overlap share squares. One is downloaded once, and goes when
/// the last area it is part of goes.
///
/// `RegionStore` passes on whatever it is asked about a [SavedArea], so the
/// rest of the app sees areas as maps like any other.
class SavedAreas extends ChangeNotifier {
  SavedAreas({required this.files, required this._client, this.network});

  final RegionFiles files;
  final http.Client _client;
  final NetworkGate? network;

  static const _kSaved = 'savedAreas';

  /// The file with the whole world at low zoom. Not "world": that is the
  /// name of the full planet.
  static const _overview = 'overview';

  /// An area this big or smaller downloads without asking again, when nobody
  /// could say how big it was going to be.
  static const quietBytes = 250000000;

  /// The server prepares squares anew after a month, when asked.
  static const _old = Duration(days: 30);

  /// Since then streets and places have their English names. What is older the
  /// server makes again, once it is asked to.
  static final _named = DateTime.utc(2027, 1, 1, 2);

  /// How often to ask how the preparing is going, and how long to wait after
  /// the connection drops.
  @visibleForTesting
  static Duration pollInterval = const Duration(seconds: 4), retryInterval = const Duration(seconds: 30);

  List<SavedArea> _areas = const [];
  List<SavedArea> get list => _areas;

  /// The squares on this device, and which of the server's builds each is.
  final Map<String, DateTime> _have = {};

  /// Those that have their streets, house numbers and businesses here too.
  /// Squares from before the app could use them came without.
  final Map<SidePack, Set<String>> _packs = {for (final pack in SquareStatus.packs.keys) pack: {}};

  /// Those with an empty file (see [RegionFiles.isDamaged]). They stay part of
  /// their area, and come again whole with its next update.
  final Set<String> _damaged = {};

  /// Which build a half-downloaded square is of.
  final Map<String, DateTime> _partOf = {};
  bool _haveOverview = false;

  final Map<String, RegionState> _states = {};
  final Map<String, String> _updateErrors = {};

  /// What the server said last about each area that is here.
  final Map<String, AreaStatus> _said = {};

  /// Counts the changes to each area's files; see [dataKey].
  final Map<String, int> _revisions = {};

  static int _bytes(Iterable<SquareStatus> squares) => squares.fold(0, (sum, s) => sum + s.bytes);

  /// What of [s] still has to come: all of it, only packs, or nothing.
  int _toGet(SquareStatus s) {
    if (!_have.containsKey(s.id) || _isNewer(s)) return s.bytes;
    return _lacking(s).fold(0, (sum, pack) => sum + s.packBytes[pack]!);
  }

  /// The packs that the server has for [s], and this device doesn't.
  Iterable<SidePack> _lacking(SquareStatus s) => s.packBytes.keys.where((pack) => !_packs[pack]!.contains(s.id));

  /// Notes which packs of the square [id] are here.
  Future<void> _countPacks(String id) async {
    for (final MapEntry(key: pack, value: here) in _packs.entries) {
      if (await files.packSource(id, pack) != null) here.add(id);
    }
  }

  int _allToGet(Iterable<SquareStatus> squares) => squares.fold(0, (sum, s) => sum + _toGet(s));

  final Map<String, DownloadCancel> _working = {};
  final Map<String, Future<void>> _work = {};

  /// Downloads take turns: they share one connection, and may share squares.
  Future<void> _turn = Future.value();

  bool get _offline => network?.online == false;

  // ---- Questions -------------------------------------------------------------

  SavedArea? byId(String? id) => _areas.where((a) => a.id == id).firstOrNull;

  /// All of it is on this device.
  bool isReady(SavedArea area) =>
      area.squares.isNotEmpty && area.squares.every(_have.containsKey) && byId(area.id) != null;

  RegionState stateOf(SavedArea area) {
    if (_states[area.id] case final state?) return state;
    if (isReady(area)) return const RegionState(RegionPhase.ready);
    return RegionState(_offline ? RegionPhase.unavailable : RegionPhase.available);
  }

  bool _isNewer(SquareStatus s) {
    final built = s.builtAt, have = _have[s.id];
    return s.state == SquareState.ready &&
        built != null &&
        have != null &&
        (built.isAfter(have) || _damaged.contains(s.id));
  }

  /// The squares the server has prepared anew since they were downloaded, and
  /// those that are here damaged or without some of their packs.
  List<SquareStatus> _newer(SavedArea area) => _offline || !isReady(area)
      ? const []
      : [
          ...?_said[area.id]?.squares.where((s) => s.state == SquareState.ready && (_isNewer(s) || _lacking(s).isNotEmpty)),
        ];

  /// What an area with this [status] still takes to download: not what other
  /// areas have brought already.
  int bytesToGet(AreaStatus status) =>
      _allToGet(status.squares) + (_haveOverview ? 0 : status.worldBytes);

  /// The world from afar is here. It comes with the first area.
  bool get hasOverview => _haveOverview;

  bool updateAvailable(SavedArea area) => _newer(area).isNotEmpty;
  int updateSizeOf(SavedArea area) => _allToGet(_newer(area));

  /// What the update brings to an area that was saved without it: "for
  /// directions", "with house numbers and businesses". Null when it is a newer
  /// map altogether, or there is none.
  String? updateBrings(SavedArea area) {
    final newer = _newer(area);
    if (newer.isEmpty || newer.any(_isNewer)) return null;
    final packs = {for (final s in newer) ..._lacking(s)};
    if (packs.contains(SidePack.routing)) return 'for directions';
    return 'with ${[
      if (packs.contains(SidePack.addresses)) 'house numbers',
      if (packs.contains(SidePack.businesses)) 'businesses',
    ].join(' and ')}';
  }

  /// When its newest square was prepared on the server.
  DateTime? hostedAt(SavedArea area) =>
      _newer(area).map((s) => s.builtAt!).fold(null, (a, b) => a == null || b.isAfter(a) ? b : a);

  /// When the oldest of its squares here was prepared.
  DateTime? builtAt(SavedArea area) =>
      area.squares.map((s) => _have[s]).nonNulls.fold(null, (a, b) => a == null || b.isBefore(a) ? b : a);

  String? updateError(SavedArea area) => _updateErrors[area.id];

  String dataKey(SavedArea area) => '${area.id}#${_revisions[area.id] ?? 0}';

  /// The map files of every area that is here, or null when there are none.
  Future<SquareFiles?> mapFiles() async {
    final ids = {for (final area in _areas) if (isReady(area)) ...area.squares};
    if (ids.isEmpty) return null;
    return SquareFiles(
      {
        for (final id in ids)
          if (!_damaged.contains(id) || await files.isDownloaded(id)) id: await files.basemapSource(id),
      },
      overview: _haveOverview ? await files.basemapSource(_overview) : null,
    );
  }

  /// The places in all of an area's squares; null when they can't be read.
  Future<PoiIndex?> placesOf(SavedArea area) async {
    final packs = [
      for (final id in area.squares)
        ?await files.readPois(id),
    ];
    if (packs.isEmpty) return null;
    // Reading a big city's takes seconds on a phone. Not on this thread.
    final long = packs.fold(0, (sum, p) => sum + p.length) > 200000;
    return long ? compute(PoiIndex.fromPacks, packs) : PoiIndex.fromPacks(packs);
  }

  /// The streets of an area, for directions; null when it came without.
  Future<AreaStreets?> streetsOf(SavedArea area) async {
    final packs = {
      for (final id in area.squares) id: ?await files.packSource(id, SidePack.routing),
    };
    return packs.isEmpty ? null : AreaStreets(packs);
  }

  /// Notes in each area whether its streets are here.
  void _countStreets() => _areas = [
    for (final a in _areas) a.copyWith(hasStreets: isReady(a) && a.squares.every(_packs[SidePack.routing]!.contains)),
  ];

  // ---- Starting up -----------------------------------------------------------

  Future<void> load() async {
    if (!files.storesOffline) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      final saved = (jsonDecode(prefs.getString(_kSaved) ?? '{}') as Map).cast<String, Object?>();
      _areas = [
        for (final item in (saved['areas'] as List?) ?? const [])
          SavedArea.fromJson((item as Map).cast<String, Object?>()),
      ];
      _readTimes(saved['squares'], _have);
      _readTimes(saved['parts'], _partOf);
      _haveOverview = saved['overview'] == true;
    } on Object catch (error) {
      debugPrint('Saved areas unreadable: $error');
    }
    // The files decide, not the list: they may have been cleared.
    for (final id in _have.keys.toList()) {
      final damaged = await files.isDamaged(id);
      if (damaged || await files.isDownloaded(id)) {
        if (damaged) _damaged.add(id);
        await _countPacks(id);
      } else {
        _have.remove(id);
      }
    }
    _countStreets();
    _haveOverview = _haveOverview && await files.isDownloaded(_overview);
    await _sweep();
    notifyListeners();
  }

  /// Goes on with what isn't finished, and looks whether there is anything
  /// newer than what is here.
  Future<void> refresh() async {
    if (_offline) return notifyListeners();
    for (final area in _areas) {
      if (isReady(area)) {
        if (_working.containsKey(area.id)) continue;
        try {
          final built = builtAt(area)!;
          final old = DateTime.now().difference(built) > _old || built.isBefore(_named);
          // Asked to, a server makes the parts that came after this map.
          final bare = !area.squares.every((id) => _packs.values.every((here) => here.contains(id)));
          _said[area.id] = await askAboutArea(_client, area.center, area.km, prepare: old || bare);
        } on Object {
          // What it said before still stands.
        }
      } else if (area.wanted) {
        _start(area);
      }
    }
    notifyListeners();
  }

  // ---- Doing -----------------------------------------------------------------

  /// Keeps the area [km] around [center]. [shownBytes] is the size they saw
  /// when they said yes, if there was one to see.
  Future<SavedArea> save(LatLng center, int km, String name, {int? shownBytes}) async {
    final area = SavedArea(
      id: _newId(),
      name: name,
      // As exact as the question to the server is.
      center: LatLng(_round(center.latitude).clamp(-85, 85), _round((center.longitude + 180) % 360 - 180)),
      km: km,
      upTo: shownBytes == null || shownBytes < quietBytes ? quietBytes : (shownBytes * 1.2).round(),
      approxBytes: shownBytes ?? 0,
    );
    _areas = [..._areas, area];
    await _persist();
    if (!_offline) _start(area);
    notifyListeners();
    return area;
  }

  static double _round(double degrees) => (degrees * 10000).round() / 10000;

  /// Goes on with an area that stopped, or downloads what is newer of one
  /// that is here. Whoever asks for this has seen its size.
  Future<void> download(SavedArea area) async {
    final now = byId(area.id);
    if (now == null || _offline || _working.containsKey(area.id)) return;
    _replace(now.copyWith(wanted: true, upTo: () => null));
    await _persist();
    _start(now);
    await _work[area.id];
  }

  /// Stops getting an area. What has arrived stays, for when it goes on.
  Future<void> stop(SavedArea area) async {
    _working[area.id]?.cancel();
    if (byId(area.id) case final now? when !isReady(now)) _replace(now.copyWith(wanted: false));
    await _persist();
    notifyListeners();
  }

  Future<void> remove(SavedArea area) async {
    if (byId(area.id) case final now?) _replace(now.copyWith(wanted: false));
    _working[area.id]?.cancel();
    await _work[area.id];
    _areas = [for (final a in _areas) if (a.id != area.id) a];
    for (final map in <Map<String, Object?>>[_states, _updateErrors, _said, _revisions]) {
      map.remove(area.id);
    }
    // The map lets go of the files first: Windows won't delete one in use.
    notifyListeners();
    await _persist();
    await _sweep();
  }

  /// The time, or as soon after it as there is no area with that name yet:
  /// clocks can say the same twice.
  String _newId() {
    var stamp = DateTime.now().microsecondsSinceEpoch;
    while (byId('area-$stamp') != null) {
      stamp++;
    }
    return 'area-$stamp';
  }

  /// No connection from now on: whatever is on its way waits for the next
  /// [refresh].
  void pause() {
    for (final cancel in _working.values) {
      cancel.cancel();
    }
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final cancel in _working.values) {
      cancel.cancel();
    }
    super.dispose();
  }

  // Work that is under way ends a moment after it is told to.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Deletes the squares that no area has any more.
  Future<void> _sweep() async {
    final used = {for (final area in _areas) ...area.squares};
    for (final id in {..._have.keys, ..._partOf.keys}.difference(used)) {
      if (!await _delete(id)) continue; // the next start tries again
      _have.remove(id);
      for (final here in _packs.values) {
        here.remove(id);
      }
      _partOf.remove(id);
    }
    if (_areas.isEmpty && _haveOverview && await _delete(_overview)) _haveOverview = false;
    await _persist();
  }

  Future<bool> _delete(String id) async {
    for (var attempt = 1; attempt <= 5; attempt++) {
      try {
        await files.delete(id);
        return true;
      } on Exception {
        await Future<void>.delayed(Duration(milliseconds: 60 * attempt));
      }
    }
    return false;
  }

  void _start(SavedArea area) {
    if (_working.containsKey(area.id)) return;
    final cancel = _working[area.id] = DownloadCancel();
    _updateErrors.remove(area.id);
    _work[area.id] = _get(area.id, cancel).whenComplete(() {
      _working.remove(area.id);
      _work.remove(area.id);
      // The connection was back before this had noticed it was gone.
      if (cancel.isCancelled && !_offline && !_disposed) {
        if (byId(area.id) case final now? when now.wanted && !isReady(now)) _start(now);
      }
      notifyListeners();
    });
  }

  /// Takes one area from wherever it is to being here.
  Future<void> _get(String id, DownloadCancel cancel) async {
    final updating = isReady(byId(id)!);
    // The server forgets who asked when it restarts, so it is asked again
    // whenever it says that nobody did.
    var ask = !updating, rebuilt = 0;
    _show(
      id,
      updating
          ? RegionState(RegionPhase.updating, total: updateSizeOf(byId(id)!))
          : const RegionState(RegionPhase.preparing),
    );
    while (true) {
      try {
        final area = byId(id)!;
        final status = _said[id] = await askAboutArea(_client, area.center, area.km, prepare: ask);
        if (cancel.isCancelled) throw const DownloadCancelledException();
        ask = false;
        _replace(
          area.copyWith(squares: [for (final s in status.squares) s.id], approxBytes: status.ready ? status.bytes : null),
        );
        await _persist();
        if (!status.ready && !updating) {
          final failed = status.squares.where((s) => s.state == SquareState.failed);
          final moving = status.squares.any((s) => s.state == SquareState.waiting || s.state == SquareState.preparing);
          if (!moving && failed.isNotEmpty) {
            throw AreaRefused(failed.first.error ?? "The server couldn't prepare it");
          }
          ask = !moving;
          _show(id, _preparing(status));
          await _pause(pollInterval, cancel);
          continue;
        }
        final upTo = area.upTo;
        if (!updating && upTo != null && bytesToGet(status) > upTo) {
          // Bigger than anybody could tell them. It waits, with its size.
          _replace(byId(id)!.copyWith(wanted: false));
          await _persist();
          _states.remove(id);
          return;
        }
        await _inTurn(() => _download(id, status, updating, cancel));
        _replace(byId(id)!.copyWith(wanted: false));
        await _persist();
        _states.remove(id);
        return;
      } on DownloadCancelledException {
        _states.remove(id);
        return;
      } on AreaRefused catch (no) {
        return _failed(id, updating, no.reason);
      } on _Rebuilt {
        // It may be half of each. Ask what there is now, and get that.
        if (++rebuilt > 3) return _failed(id, updating, 'The map kept changing while it was downloaded');
        _partOf.clear();
      } on Object catch (error) {
        if (cancel.isCancelled) {
          _states.remove(id);
          return;
        }
        if (isFull(error)) return _failed(id, updating, noRoom);
        if (updating) return _failed(id, updating, 'No connection to the map server');
        debugPrint('Area $id waits: $error');
        _show(
          id,
          const RegionState(RegionPhase.preparing, note: 'No connection to the map server. It goes on by itself.'),
        );
        try {
          await _pause(retryInterval, cancel);
        } on DownloadCancelledException {
          _states.remove(id);
          return;
        }
        ask = true;
      }
    }
  }

  static RegionState _preparing(AreaStatus status) {
    final done = status.readySquares, all = status.squares.length;
    final before = status.ahead - status.squares.where((s) => s.state != SquareState.ready).length + 1;
    return RegionState(
      RegionPhase.preparing,
      received: done,
      total: all,
      note: [
        'The server is preparing it: $done of $all parts',
        if (before > 0) before == 1 ? '1 other comes first' : '$before others come first',
        'goes on if you close the app',
      ].join(' · '),
    );
  }

  void _failed(String id, bool updating, String why) {
    if (updating) {
      _states.remove(id);
      _updateErrors[id] = why;
    } else {
      _show(id, RegionState(RegionPhase.failed, error: why));
    }
  }

  /// No room left, as Android, Windows and the others say it. Matched by the
  /// text: the file errors of `dart:io` don't exist on the web.
  Future<void> _download(String id, AreaStatus status, bool updating, DownloadCancel cancel) async {
    // Looked up now, not before its turn: another area may have brought some.
    final needed = [for (final s in status.squares) if (_toGet(s) > 0) s];
    final overview = _haveOverview ? 0 : status.worldBytes;
    final left = _allToGet(needed), total = overview + (updating ? left : _bytes(status.squares));
    var done = total - overview - left;

    /// Gets [bytes] in all: the world, a square, or only what a square lacks.
    Future<void> fetch(String name, String remote, int bytes, {SquareStatus? square, DateTime? built}) async {
      if (cancel.isCancelled) throw const DownloadCancelledException();
      final onlyPacks = square != null && _have.containsKey(name) && !_isNewer(square);
      var size = 0, packs = 0;
      void show(int map) => _show(
        id,
        RegionState(
          updating ? RegionPhase.updating : RegionPhase.downloading,
          received: math.min(total, done + packs + map),
          total: total,
        ),
      );
      // Squares prepared twice are different files: the rest of the one
      // doesn't fit the start of the other.
      final restart = _partOf[name] != null && _partOf[name] != built;
      if (built != null) {
        _partOf[name] = built;
        await _persist();
      }
      await files.download(
        regionId: name,
        basemap: onlyPacks ? null : Uri.parse('${Config.squaresUrl}/$remote.pmtiles'),
        pois: square == null || onlyPacks ? null : Uri.parse('${Config.squaresUrl}/$remote.pois.json'),
        packs: {
          if (square != null)
            for (final pack in onlyPacks ? _lacking(square) : square.packBytes.keys)
              pack: Uri.parse('${Config.squaresUrl}/${pack.fileName(remote)}'),
        },
        cancel: cancel,
        restart: restart,
        onProgress: (received, all) {
          size = all;
          show(received);
        },
        onPacks: (received) {
          packs = received;
          show(0);
        },
      );
      done += bytes;
      if (!onlyPacks && size != (square?.mapBytes ?? bytes)) throw const _Rebuilt();
    }

    if (overview > 0) {
      await fetch(_overview, 'world', overview);
      _haveOverview = true;
      await _persist();
    }
    for (final s in needed) {
      final built = s.builtAt ?? DateTime.now().toUtc();
      await fetch(s.id, s.id, _toGet(s), square: s, built: built);
      _have[s.id] = built;
      _damaged.remove(s.id);
      await _countPacks(s.id);
      _partOf.remove(s.id);
      await _persist();
    }
    _countStreets();
    if (needed.isEmpty) return;
    // Areas that share a square have new data too.
    final changed = {for (final s in needed) s.id};
    for (final area in _areas) {
      if (area.id == id || area.squares.any(changed.contains)) {
        _revisions[area.id] = (_revisions[area.id] ?? 0) + 1;
      }
    }
  }

  Future<void> _inTurn(Future<void> Function() what) {
    final mine = _turn.then((_) => what());
    _turn = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  /// Waits, but not any longer than until it is stopped.
  static Future<void> _pause(Duration time, DownloadCancel cancel) async {
    final stopped = Completer<void>();
    cancel.onCancel(() => stopped.isCompleted ? null : stopped.complete());
    final timer = Timer(time, () => stopped.isCompleted ? null : stopped.complete());
    await stopped.future;
    timer.cancel();
    if (cancel.isCancelled) throw const DownloadCancelledException();
  }

  void _show(String id, RegionState state) {
    _states[id] = state;
    notifyListeners();
  }

  void _replace(SavedArea area) => _areas = [for (final a in _areas) a.id == area.id ? area : a];

  // ---- Remembering -------------------------------------------------------------

  static void _readTimes(Object? json, Map<String, DateTime> into) {
    for (final MapEntry(:key, :value) in ((json as Map?) ?? const {}).entries) {
      if (DateTime.tryParse('$value') case final time?) into['$key'] = time;
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, String> times(Map<String, DateTime> all) => {
      for (final MapEntry(:key, :value) in all.entries) key: value.toUtc().toIso8601String(),
    };
    await prefs.setString(
      _kSaved,
      jsonEncode({
        'areas': [for (final area in _areas) area.toJson()],
        'squares': times(_have),
        'parts': times(_partOf),
        'overview': _haveOverview,
      }),
    );
  }
}

/// A square changed on the server between hearing its size and getting it.
class _Rebuilt implements Exception {
  const _Rebuilt();
}
