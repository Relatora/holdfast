/// Telling whoever runs Holdfast about a report that shouldn't be there.
///
/// A complaint isn't an event: nobody else gets to see it, and it changes
/// nothing on any map by itself. If it did, a few people could clear away a
/// true warning by complaining about it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../net/network_gate.dart';

/// Why. The names go to the server, so they never change.
enum ComplaintReason {
  untrue('It isn\'t true', 'Made up, or in the wrong place on purpose'),
  abuse('Insults, threats or hate', 'Against anybody'),
  private('It\'s about somebody private', 'A name, a number plate, where a person lives'),
  spam('Advertising or nonsense', 'Not a hazard at all'),
  other('Something else', 'Say what below');

  const ComplaintReason(this.label, this.about);
  final String label;
  final String about;
}

/// What a complaint is about: a report or a reading, as it is shown here.
class ComplaintSubject {
  const ComplaintSubject({required this.id, required this.person, required this.kind, required this.words});

  final String id;

  /// Who made it.
  final String person;

  /// What it says it is, such as "Flood".
  final String kind;

  /// What they wrote with it.
  final String words;
}

/// What became of a complaint so far.
enum ComplaintState {
  sent,

  /// Kept here until the server can be reached.
  waiting,

  /// The server couldn't make sense of it, and trying again wouldn't help.
  refused,
}

class Complaints {
  Complaints({required this.baseUrl, required this.deviceId, http.Client? client, this.network, DateTime Function()? clock})
    : _client = client ?? http.Client(),
      _clock = clock ?? DateTime.now {
    network?.addListener(_flushIfOnline);
  }

  final String baseUrl;
  final String deviceId;
  final NetworkGate? network;
  final http.Client _client;
  final DateTime Function() _clock;

  static const _kWaiting = 'complaintsWaiting';
  static const _timeout = Duration(seconds: 8);
  static const maxNote = 500;

  /// The rest was written by the person complained about, who mustn't get out
  /// of it by making something too long to be sent.
  static const _maxId = 200, _maxWords = 1000;

  static String _short(String text, int length) => text.length > length ? text.substring(0, length) : text;

  final _waiting = <Map<String, Object?>>[];
  final _refused = <Object?>{};
  Timer? _again;
  Future<void>? _sending;

  /// How many haven't reached the server yet.
  int get waiting => _waiting.length;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_kWaiting) case final raw?) {
      _waiting.addAll([for (final item in jsonDecode(raw) as List<Object?>) (item! as Map).cast<String, Object?>()]);
    }
    unawaited(flush());
  }

  void dispose() {
    network?.removeListener(_flushIfOnline);
    _again?.cancel();
  }

  /// Keeps the complaint, and sends it now or as soon as there is a
  /// connection.
  Future<ComplaintState> file(ComplaintSubject about, ComplaintReason reason, {String note = ''}) async {
    final complaint = {
      'id': const Uuid().v4(),
      'about': _short(about.id, _maxId),
      'person': _short(about.person, _maxId),
      'kind': about.kind,
      'words': _short(about.words, _maxWords),
      'reason': reason.name,
      'note': _short(note.trim(), maxNote),
      'by': deviceId,
      'at': _clock().toUtc().toIso8601String(),
    };
    _waiting.add(complaint);
    await _save();
    await flush();
    return _waiting.contains(complaint)
        ? ComplaintState.waiting
        : _refused.remove(complaint['id'])
        ? ComplaintState.refused
        : ComplaintState.sent;
  }

  void _flushIfOnline() {
    if (network!.online) unawaited(flush());
  }

  /// Sends what is waiting. What the server can't make sense of is dropped,
  /// since trying again wouldn't help; anything else is kept for later.
  Future<void> flush() => _sending ??= _flush().whenComplete(() => _sending = null);

  Future<void> _flush() async {
    if (network?.online == false) return;
    try {
      while (_waiting.isNotEmpty) {
        final complaint = _waiting.first;
        final response = await _client
            .post(
              Uri.parse('$baseUrl/v1/complaints'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(complaint),
            )
            .timeout(_timeout);
        if (response.statusCode != 204 && response.statusCode != 400) break;
        if (response.statusCode == 400) _refused.add(complaint['id']);
        _waiting.remove(complaint);
        await _save();
      }
    } on Object catch (error) {
      debugPrint('A complaint waits: $error');
    }
    _again?.cancel();
    _again = _waiting.isEmpty ? null : Timer(const Duration(minutes: 5), flush);
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWaiting, jsonEncode(_waiting));
  }
}
