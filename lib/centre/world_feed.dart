/// Fetches the server's picture of the world for the command centre, and
/// keeps the last one, so that the globe opens with something on it and goes
/// on showing it, with its age, when the network is gone.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../net/network_gate.dart';
import 'world_event.dart';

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
  const WorldPicture({required this.now, required this.from, required this.sources, required this.events});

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
      );
    }
    throw const FormatException('Not a picture of the world');
  }

  final DateTime now, from;
  final List<WorldSource> sources;
  final List<WorldEvent> events;
}

class WorldFeed extends ChangeNotifier {
  WorldFeed({
    required this.prefs,
    required this.gate,
    http.Client? client,
    String server = Config.serverUrl,
    this.onAnswer,
  })
    : _client = client ?? GatedClient(gate),
      _url = Uri.parse('$server/v1/world') {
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
  }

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
    gate.removeListener(_again);
    super.dispose();
  }
}
