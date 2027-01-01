/// What the map server knows of the roads, by squares of one degree.
///
/// Whole squares, some 100 km across, so that asking doesn't say which road
/// somebody is on.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../net/network_gate.dart';

/// Gets [path] of the server for the squares that are looked at, and keeps the
/// answers for a while.
abstract class SquareFeed<T> extends ChangeNotifier {
  SquareFeed({
    required this.gate,
    required this.path,
    required this.every,
    required this.lasts,
    http.Client? client,
    String? server,
    this.clock = DateTime.now,
  }) : server = server ?? Config.serverUrl,
       client = client ?? GatedClient(gate);

  final NetworkGate gate;
  final String server, path;
  final DateTime Function() clock;

  @protected
  final http.Client client;

  /// How long an answer is good for, and how long it counts when there is no
  /// newer one.
  final Duration every, lasts;

  /// As many as the server answers for at once: a day's drive.
  static const _most = 24;

  final _squares = <String, ({DateTime at, T known})>{};
  bool _busy = false, _gone = false;
  DateTime? _failed;
  Timer? _again;

  /// What a whole answer says of each square.
  @protected
  Map<String, T> read(Object? json);

  /// What it means that an answer doesn't mention a square.
  @protected
  T get nothing;

  @protected
  bool same(T a, T b);

  /// What is known of [square] now.
  @protected
  T of(String square) {
    final known = _squares[square];
    return known == null || clock().difference(known.at) > lasts ? nothing : known.known;
  }

  /// [squares] are being looked at: gets what is missing or old. Tells its
  /// listeners when there is something new, and when it is time to ask again.
  void want(Iterable<String> squares) {
    if (!gate.online || _busy) return;
    final now = clock();
    if (_failed case final failed? when now.difference(failed) < const Duration(seconds: 30)) return;
    final due = [
      for (final s in squares.toSet().take(_most))
        if (_squares[s] == null || now.difference(_squares[s]!.at) >= every) s,
    ];
    if (due.isNotEmpty) unawaited(_fetch(due));
  }

  Future<void> _fetch(List<String> squares) async {
    _busy = true;
    var changed = false;
    try {
      final answer = await client
          .get(Uri.parse('$server$path').replace(queryParameters: {'in': squares.join('_')}))
          .timeout(const Duration(seconds: 15));
      if (answer.statusCode != 200) throw http.ClientException('HTTP ${answer.statusCode}');
      final all = read(jsonDecode(answer.body)), now = clock();
      for (final square in squares) {
        final known = all[square] ?? nothing;
        changed = changed || !same(known, of(square));
        _squares[square] = (at: now, known: known);
      }
      _squares.removeWhere((_, known) => now.difference(known.at) > lasts);
      _failed = null;
    } on Object catch (e) {
      // Offline, or a server that is too old: what was known stays.
      _failed = clock();
      debugPrint('$path: $e');
    } finally {
      _busy = false;
    }
    if (_gone) return;
    // On a screen that otherwise stands still, somebody has to ask again.
    _again?.cancel();
    _again = Timer(every, notifyListeners);
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _again?.cancel();
    super.dispose();
  }
}
