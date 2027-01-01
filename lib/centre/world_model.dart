/// What the command centre shows: everything going on in the world at the
/// moment looked at, in the person's order, and which of it is chosen.
library;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../arrange/arrange.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_engine.dart';
import '../hazards/hazard_repository.dart';
import '../settings/app_settings.dart';
import 'world_event.dart';
import 'world_feed.dart';

class WorldModel extends ChangeNotifier {
  WorldModel({required this.feed, required this.reports, required this.settings, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      _currents = settings.oceanCurrents {
    feed.addListener(_gather);
    reports.addListener(_gather);
    settings.addListener(_onSettings);
    _gather();
  }

  final WorldFeed feed;
  final HazardRepository reports;
  final AppSettings settings;
  final DateTime Function() _clock;

  /// Everything known, at any time in the picture.
  List<WorldEvent> _all = const [];
  List<FireGroup> _fires = const [];

  DateTime? _at;
  String? _chosen;
  List<WorldEvent> _events = const [];
  Map<WorldKind, int> _counts = const {};
  bool? _unverified;

  DateTime get now => _clock();

  /// How long ago the picture was made, in words, when that is too long to
  /// speak of now.
  String? get oldness => switch (feed.picture) {
    final picture? when now.difference(picture.now) > const Duration(minutes: 20) => ago(now.difference(picture.now)),
    _ => null,
  };

  /// As far back as the picture goes.
  DateTime get from => feed.picture?.from ?? now.subtract(const Duration(days: 7));

  /// The moment looked at, and whether that is now.
  DateTime get time => _at ?? now;
  bool get isLive => _at == null;

  /// Looks at another moment; null is now.
  set at(DateTime? value) {
    final last = now;
    _at = value == null || !value.isBefore(last)
        ? null
        : value.isBefore(from)
        ? from
        : value;
    _sort();
    gliding.value = null;
  }

  /// Moves on to [value] without looking again at what is going on then: for
  /// the pictures between two times that [at] is set. Only the globe follows.
  void glide(DateTime value) => gliding.value = _at = value;

  /// The moment the globe has come to since the last time everybody was told.
  final gliding = ValueNotifier<DateTime?>(null);

  /// What is on the globe, the most important first.
  List<WorldEvent> get events => _events;

  /// How many of each kind there are, watched or not.
  int count(WorldKind kind) => _counts[kind] ?? 0;

  /// The kinds in the person's order.
  List<WorldKind> get kinds => arranged(WorldKind.values, settings.watchOrder);
  bool watches(WorldKind kind) => !settings.watchHidden.contains(kind.name);

  void watch(WorldKind kind, bool on) {
    final hidden = settings.watchHidden;
    on ? hidden.remove(kind.name) : hidden.add(kind.name);
    settings.watchHidden = hidden;
  }

  /// Whether every kind is watched, and whether none is.
  bool get watchesAll => settings.watchHidden.isEmpty;
  bool get watchesNone => kinds.every((kind) => !watches(kind));

  /// Watches everything, or nothing: from there it takes one click to look at
  /// a single kind.
  void watchEvery(bool on) => settings.watchHidden = on ? const {} : {for (final kind in WorldKind.values) kind.name};

  void moveKind(int from, int to) => settings.watchOrder = moved(kinds, from, to);

  /// The one looked at closely. It goes when it is no longer going on.
  WorldEvent? get chosen => _events.where((e) => e.id == _chosen).firstOrNull;
  set chosen(WorldEvent? event) {
    if (event?.id == _chosen && _spot == null) return;
    _chosen = event?.id;
    _spot = null;
    notifyListeners();
  }

  /// The place in the sea that was asked about, in place of an event.
  LatLng? get spot => _spot;
  LatLng? _spot;
  set spot(LatLng? at) {
    if (at == _spot) return;
    _spot = at;
    if (at != null) _chosen = null;
    notifyListeners();
  }

  /// Every event that ever began in the picture, for the week at a glance.
  Iterable<WorldEvent> get all => _all;

  /// Whether the globe shows how the sea flows: as in Settings, or as the
  /// Layers menu has it until the app is closed.
  bool get showsCurrents => _currentsForNow ?? _currents ?? true;
  bool? _currentsForNow, _currents;
  set showsCurrents(bool on) {
    _currentsForNow = on;
    _spot = null;
    notifyListeners();
  }

  /// They are there to see, and nobody has said yet whether they should be.
  bool get asksAboutCurrents => _currents == null && showsCurrents && feed.currents != null;

  void _onSettings() {
    // What was just chosen for good counts from now on.
    if (settings.oceanCurrents != _currents) {
      _currents = settings.oceanCurrents;
      _currentsForNow = null;
      if (!showsCurrents) _spot = null;
    }
    // Which reports count as shown is a setting.
    if (settings.showUnverifiedHazards != _unverified) return _gather();
    _sort();
  }

  void _gather() {
    _unverified = settings.showUnverifiedHazards;
    final world = feed.picture?.events ?? const <WorldEvent>[];
    final fires = <WorldEvent>[], people = <WorldEvent>[];
    for (final hazard in reports.hazards) {
      if (!reports.shows(hazard, showUnverified: _unverified!)) continue;
      if (!hazard.official) {
        final confirmed = reports.assess(hazard).status == HazardStatus.verified;
        people.add(WorldEvent.ofHazard(hazard, confirmed: confirmed));
      } else if (hazard.type == HazardType.fire) {
        // The agencies' earthquakes are in the picture already.
        fires.add(WorldEvent.ofHazard(hazard, confirmed: true));
      }
    }
    _all = [...world, ...fires, ...people];
    _fires = FireGroup.of([...world.where((e) => e.kind == WorldKind.fire)], agencies: fires);
    _sort();
  }

  void _sort() {
    final at = time, order = kinds, counts = <WorldKind, int>{}, events = <WorldEvent>[];
    void add(WorldEvent event) {
      counts[event.kind] = (counts[event.kind] ?? 0) + event.count;
      if (watches(event.kind)) events.add(event);
    }

    for (final event in _all) {
      if (event.kind != WorldKind.fire && event.showsAt(at)) add(event);
    }
    for (final group in _fires) {
      if (group.at(at) case final event?) add(event);
    }
    // What the person put higher counts for a little more.
    double score(WorldEvent e) => e.rank(at) + (order.length - order.indexOf(e.kind)) * 1.5;
    final scores = {for (final e in events) e: score(e)};
    events.sort((a, b) => scores[b]!.compareTo(scores[a]!));
    _events = events;
    _counts = counts;
    notifyListeners();
  }

  @override
  void dispose() {
    feed.removeListener(_gather);
    reports.removeListener(_gather);
    settings.removeListener(_onSettings);
    gliding.dispose();
    super.dispose();
  }
}
