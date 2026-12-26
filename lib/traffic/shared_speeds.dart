/// The speeds that drivers share, by way of the map server: sending yours, if
/// you agreed to that, and getting everybody's.
///
/// Neither says who you are or where you are going. What is sent is one
/// stretch of road at a time, with nothing to connect it to the next one (see
/// server/speeds.go); what is asked for is whole squares of one degree, some
/// 100 km across.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../net/network_gate.dart';
import 'road_cells.dart';

class SharedSpeeds extends ChangeNotifier {
  SharedSpeeds({
    required this.gate,
    http.Client? client,
    this.server = Config.serverUrl,
    this.clock = DateTime.now,
  }) : _client = client ?? GatedClient(gate);

  final NetworkGate gate;
  final String server;
  final DateTime Function() clock;
  final http.Client _client;

  /// How long an answer is good for, and how long it counts when there is no
  /// newer one: a jam from before the tunnel may be long gone.
  static const every = Duration(minutes: 2), lasts = Duration(minutes: 10);

  /// As many as the server answers for at once: a day's drive.
  static const _most = 24;

  final _squares = <String, ({DateTime at, Map<String, double> slow})>{};
  bool _busy = false;
  DateTime? _tried;
  Timer? _again;

  /// How fast [cell] goes, as a share of its usual speed; null when nobody
  /// says that it is slow.
  double? paceOf(RoadCell cell) {
    final known = _squares[cell.square];
    if (known == null || clock().difference(known.at) > lasts) return null;
    return known.slow[cell.road];
  }

  /// [squares] are being looked at: gets what is missing or old. Tells its
  /// listeners when there is something new, and whoever still looks then asks
  /// again.
  void want(Iterable<String> squares) {
    if (!gate.online || _busy || squares.isEmpty) return;
    final now = clock();
    final wanted = squares.toSet().take(_most);
    final due = [
      for (final s in wanted)
        if (_squares[s] == null || now.difference(_squares[s]!.at) >= every) s,
    ];
    // After a failure it waits as long as after an answer.
    if (due.isEmpty || (_tried != null && now.difference(_tried!) < const Duration(seconds: 30))) return;
    unawaited(_fetch(due));
  }

  Future<void> _fetch(List<String> squares) async {
    _busy = true;
    _tried = clock();
    var changed = false;
    try {
      final answer = await _client
          .get(Uri.parse('$server/v1/traffic').replace(queryParameters: {'in': squares.join('_')}))
          .timeout(const Duration(seconds: 15));
      if (answer.statusCode == 200) {
        if (jsonDecode(answer.body) case {'slow': final Map all}) {
          final now = clock();
          for (final square in squares) {
            final slow = {
              if (all[square] case final Map roads)
                for (final MapEntry(:key, :value) in roads.entries)
                  if (key is String && value is num && value >= 0 && value < 1) key: value.toDouble(),
            };
            changed = changed || !mapEquals(slow, _squares[square]?.slow ?? const {});
            _squares[square] = (at: now, slow: slow);
          }
          _tried = null;
          _squares.removeWhere((_, known) => now.difference(known.at) > lasts);
        }
      }
    } on Object catch (e) {
      // Offline, or a server that is too old: the road keeps its colour.
      debugPrint('Traffic: $e');
    } finally {
      _busy = false;
    }
    if (_gone) return;
    // On a screen that otherwise stands still, somebody has to ask again.
    _again?.cancel();
    _again = Timer(every, notifyListeners);
    if (changed) notifyListeners();
  }

  /// Tells that [cell] just went at [pace] of its usual speed. Said now or
  /// never: it isn't kept for when there is a connection.
  Future<void> tell(RoadCell cell, double pace) async {
    if (!gate.online) return;
    try {
      await _client
          .post(
            Uri.parse('$server/v1/speeds'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'in': cell.square,
              'road': cell.road,
              'pace': (pace.clamp(0.0, 2.0) * 100).round() / 100,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on Object catch (e) {
      debugPrint('Traffic: not shared: $e');
    }
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    _again?.cancel();
    super.dispose();
  }
}
