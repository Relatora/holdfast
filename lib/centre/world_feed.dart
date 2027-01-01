/// Fetches the server's picture of the world for the command centre, and
/// keeps the last one, so that the globe opens with something on it and goes
/// on showing it, with its age, when the network is gone.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../net/network_gate.dart';
import '../terrain/height_shelf.dart';
import 'world_event.dart';
import 'sea_currents.dart';
import 'world_layer.dart';

/// One place the picture is put together from.
class WorldSource {
  const WorldSource({required this.name, required this.kinds, required this.ok});

  final String name;
  final List<WorldKind> kinds;

  /// When it last answered; null before it ever has.
  final DateTime? ok;

  /// Too long ago to speak of now. The slowest is asked every hour.
  bool isLate(DateTime now) => ok == null || now.difference(ok!) > const Duration(hours: 3);
}

class WorldPicture {
  const WorldPicture({
    required this.now,
    required this.from,
    required this.sources,
    required this.events,
    this.layers = const [],
  });

  /// Reads the server's answer. Throws a [FormatException] for anything that
  /// isn't one; an event it can't read is left out.
  factory WorldPicture.fromJson(Object? json) {
    if (json case {
      'now': final String now,
      'from': final String from,
      'sources': final List sources,
      'events': final List events,
    }) {
      final names = <WorldKind, String>{};
      final read = <WorldSource>[];
      for (final s in sources) {
        if (s case {'name': final String name, 'kinds': final List kinds}) {
          final known = [for (final k in kinds) ?WorldKind.values.asNameMap()[k]];
          for (final k in known) {
            names[k] = name;
          }
          final ok = s['ok'];
          read.add(WorldSource(name: name, kinds: known, ok: ok is String ? DateTime.tryParse(ok) : null));
        }
      }
      return WorldPicture(
        now: DateTime.parse(now),
        from: DateTime.parse(from),
        sources: read,
        events: [
          for (final e in events)
            ?WorldEvent.fromJson(e, source: names[WorldKind.values.asNameMap()[e is Map ? e['kind'] : null]] ?? ''),
        ],
        layers: switch (json['layers']) {
          final List all => [for (final l in all) ?WorldLayer.fromJson(l)],
          _ => const [], // from a server of before there were any
        },
      );
    }
    throw const FormatException('Not a picture of the world');
  }

  final DateTime now, from;
  final List<WorldSource> sources;
  final List<WorldEvent> events;

  /// The newest of each there is.
  final List<WorldLayer> layers;
}

class WorldFeed extends ChangeNotifier {
  WorldFeed({
    required this.prefs,
    required this.gate,
    http.Client? client,
    String? server,
    HeightShelf? shelf,
    this.onAnswer,
  })
    : _client = client ?? GatedClient(gate),
      _shelf = shelf ?? layerShelf(),
      _url = Uri.parse('${server ?? Config.serverUrl}/v1/world') {
    if (prefs.getString(_kLast) case final last?) {
      try {
        picture = WorldPicture.fromJson(jsonDecode(last));
      } on Object {
        prefs.remove(_kLast).ignore(); // from another version of the app
      }
    }
    gate.addListener(_again);
  }

  static const _kLast = 'worldPicture';
  static const _every = Duration(minutes: 5);

  final SharedPreferences prefs;
  final NetworkGate gate;
  final http.Client _client;
  final HeightShelf _shelf;
  final Uri _url;

  /// Gets every new answer of the server as it came.
  final void Function(String body)? onAnswer;

  /// The last one there was; null before the first.
  WorldPicture? picture;

  /// The last try to get a new one failed.
  bool failed = false;

  Timer? _timer;
  bool _centre = false, _watched = false, _busy = false, _gone = false;
  int _lookers = 0;

  /// Whether anyone is looking. Nothing is fetched otherwise: most of the
  /// time the app is on the map, or on a phone.
  bool get watched => _watched;

  /// The command centre is looking, or has stopped.
  set watched(bool value) {
    _centre = value;
    _watch();
    value ? unawaited(_loadLayers()) : _dropLayers();
  }

  // ---- Layers --------------------------------------------------------------------

  /// What is in memory, by the layer's name.
  final _layers = <String, ({WorldLayer layer, ui.Image? image, SeaCurrents? currents})>{};
  bool _loading = false;

  /// The one that is there to be shown, and its picture.
  WorldLayer? layer(String id) => _layers[id]?.layer;
  ui.Image? get ice => _layers[WorldLayer.seaIce]?.image;
  SeaCurrents? get currents => _layers[WorldLayer.seaCurrents]?.currents;

  /// Gets what the picture speaks of, from the device or else the server.
  Future<void> _loadLayers() async {
    if (_loading || !_centre) return;
    _loading = true;
    try {
      for (final layer in picture?.layers ?? const <WorldLayer>[]) {
        // One from a server that knows more than this app.
        if (layer.id != WorldLayer.seaIce && layer.id != WorldLayer.seaCurrents) continue;
        if (layer.file == _layers[layer.id]?.layer.file) continue;
        if (layer.isWorthless(DateTime.now())) continue;
        try {
          var bytes = await _shelf.read(layer.file);
          if (bytes == null) {
            if (!gate.online) continue;
            final response = await _client.get(_url.resolve('world/layers/${layer.file}')).timeout(const Duration(seconds: 30));
            if (response.statusCode != 200) continue; // there is a newer one by now
            bytes = response.bodyBytes;
            await _shelf.write(layer.file, bytes);
            await _shelf.trim(limit: 1 << 20);
          }
          final codec = await ui.instantiateImageCodec(bytes);
          final image = (await codec.getNextFrame()).image;
          codec.dispose();
          // Of the currents only the numbers in the picture are wanted.
          final isIce = layer.id == WorldLayer.seaIce, currents = isIce ? null : await SeaCurrents.read(image);
          if (!isIce || !_centre || _gone) image.dispose();
          if (!_centre || _gone) return;
          if (!isIce && currents == null) continue;
          _layers[layer.id] = (layer: layer, image: isIce ? image : null, currents: currents);
          notifyListeners();
        } on Object catch (error) {
          debugPrint('World layer ${layer.id}: $error');
        }
      }
    } finally {
      _loading = false;
    }
  }

  /// Not disposed of: a globe on its way out may still be drawing one. The
  /// last to let go of it frees it.
  void _dropLayers() => _layers.clear();

  /// A line or a page somewhere shows some of it, until [lookAway]. There can
  /// be several at once, beside the command centre.
  void look() {
    _lookers++;
    _watch();
  }

  void lookAway() {
    _lookers--;
    _watch();
  }

  void _watch() {
    final value = _centre || _lookers > 0;
    if (value == _watched || _gone) return;
    _watched = value;
    _timer?.cancel();
    _timer = value ? Timer.periodic(_every, (_) => refresh()) : null;
    if (value && (picture == null || DateTime.now().difference(picture!.now) > _every)) unawaited(refresh());
  }

  void _again() {
    if (_watched && gate.online) unawaited(refresh());
  }

  /// Takes a picture that came another way (the home screen widget's), if it
  /// is newer than the one there is.
  void offer(String body) {
    try {
      final other = WorldPicture.fromJson(jsonDecode(body));
      if (picture?.now.isBefore(other.now) == false) return;
      picture = other;
      prefs.setString(_kLast, body).ignore();
      notifyListeners();
    } on FormatException catch (error) {
      debugPrint('World picture: $error');
    }
  }

  Future<void> refresh() async {
    if (_busy || !gate.online) return;
    _busy = true;
    try {
      final response = await _client.get(_url).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw http.ClientException('HTTP ${response.statusCode}', _url);
      final body = utf8.decode(response.bodyBytes);
      picture = WorldPicture.fromJson(jsonDecode(body));
      failed = false;
      unawaited(_loadLayers());
      prefs.setString(_kLast, body).ignore();
      onAnswer?.call(body);
      // A server that has only just started has some of it still to come.
      if (_watched && !_gone && picture!.sources.any((s) => s.ok == null)) {
        Timer(const Duration(seconds: 15), () {
          if (_watched) unawaited(refresh());
        });
      }
    } on Object catch (error) {
      debugPrint('World picture: $error');
      failed = true;
    } finally {
      _busy = false;
      if (!_gone) notifyListeners();
    }
  }

  @override
  void dispose() {
    _gone = true;
    _watched = false;
    _timer?.cancel();
    _centre = false;
    _dropLayers();
    gate.removeListener(_again);
    super.dispose();
  }
}
