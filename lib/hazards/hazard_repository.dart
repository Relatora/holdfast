import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../contamination/contaminants.dart';
import '../contamination/sample.dart';
import '../net/network_gate.dart';
import '../people/blocked_person.dart';
import '../pois/poi.dart' show distanceMeters;
import '../routing/road_signs.dart';
import '../signs/added_sign.dart';
import '../sync/sync_client.dart';
import '../trust/identity.dart';
import '../trust/pass.dart';
import '../trust/trust.dart';
import 'demo_hazards.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_engine.dart';
import 'hazard_events.dart';
import 'reputation.dart';
import 'same_event.dart';

enum SyncStatus {
  idle,
  syncing,
  synced,

  /// The server couldn't be reached; reports wait in the outbox.
  offline,

  /// Offline mode is on: the app isn't trying to sync at all.
  paused,
}

/// Owns this device's hazard event log and keeps it in sync.
///
/// * Every report and vote is appended as a [HazardEvent] and saved locally
///   first, so nothing is lost when there's no connection.
/// * Events not yet accepted by the server sit in an outbox and are pushed
///   on the next successful sync.
/// * The visible hazards are always `joinReports(foldHazardEvents(log))`,
///   recomputed on change and once a minute so expiry and fade-out happen on
///   time.
class HazardRepository extends ChangeNotifier {
  HazardRepository({
    required String deviceId,
    this.identity,
    Trust? trust,
    this.sync,
    this.network,
    DateTime Function()? clock,
    this.persist = true,
  }) : deviceId = identity?.account ?? deviceId,
       _trust = trust ?? Trust(),
       sandboxWind = null,
       _clock = clock ?? DateTime.now {
    network?.addListener(_onNetworkChanged);
  }

  /// Offline mode: while it is on, nothing is sent or fetched. Reports and
  /// votes still save on this device and wait in the outbox.
  final NetworkGate? network;

  /// Offline mode switched: pause, or sync at once to catch up.
  void _onNetworkChanged() {
    if (network!.online) {
      unawaited(syncNow());
    } else if (syncStatus != SyncStatus.syncing) {
      syncStatus = SyncStatus.paused;
      notifyListeners();
    }
  }

  /// A throwaway repository for training: nothing is read from or written to
  /// storage and nothing is synced, so practice reports can never reach the
  /// real map or anyone else.
  HazardRepository.sandbox({required this.deviceId, DateTime Function()? clock, Wind? wind})
      : identity = null,
        _trust = Trust(),
        sync = null,
        network = null,
        persist = false,
        sandboxWind = wind,
        _clock = clock ?? DateTime.now;

  /// The wind in the pretend world of a sandbox, used instead of a live
  /// forecast; null when the scenario has none. Always null on the real map.
  final Wind? sandboxWind;

  /// False for [HazardRepository.sandbox]: the log lives in memory only.
  final bool persist;

  /// A training sandbox. Its pretend reports are shown whether or not
  /// they're verified: the point is to practise with them.
  bool get isSandbox => !persist;

  /// Called with every event this device records (a report or vote made
  /// here). Training uses it to check the player's objectives.
  void Function(HazardEvent event)? onRecorded;

  /// The name this phone speaks under, in reports, votes and track records:
  /// the account's when somebody is signed in, so that all of a person's
  /// phones are one person, and otherwise one of its own.
  final String deviceId;

  /// Who is signed in. What they say is signed as it goes out.
  final Identity? identity;

  final Trust _trust;

  /// Null in tests and when running fully offline.
  final SyncClient? sync;
  final DateTime Function() _clock;
  final _uuid = const Uuid();

  static const _kLog = 'hazardLog';
  static const _kOutbox = 'hazardOutbox';
  static const _kCursor = 'hazardCursor';
  static const _kKinds = 'hazardKinds';
  static const _kBlocked = 'blockedPeople';

  final List<HazardEvent> _log = [];
  final Set<String> _logIds = {};
  final Set<String> _outbox = {};
  int _cursor = 0;

  /// Whom this device doesn't listen to, by the name they speak under.
  final Map<String, BlockedPerson> _blocked = {};

  /// Every report as it was made, with the votes cast on it. For what is about
  /// one person's report: taking it back, storage.
  Map<String, Hazard> _reports = const {};

  /// What there is on the map: reports of the same event are one. By the id
  /// of the first report; [_eventOf] finds it by any of the others.
  Map<String, Hazard> _hazards = const {};
  Map<String, String> _eventOf = const {};

  /// Contamination readings, folded from the same log.
  Map<String, Sample> _samples = const {};

  /// The traffic lights and stop signs that people have added, folded from the
  /// same log: those on this device's map. Another list when they change, and
  /// the same one until then.
  List<SignSpot> _signs = const [];
  String _signsAre = '';

  /// Every device's track record, rebuilt with the hazards.
  Map<String, ReporterRecord> _reputation = const {};

  /// For this device's own reports: how many other devices have confirmed
  /// each, last time we looked. A rise means someone just backed us up.
  Map<String, int>? _confirmationsSeen;

  /// The latest "thank you": other people confirmed one of this device's
  /// reports. The map shows it as a toast.
  final thanks = ValueNotifier<ThankYou?>(null);
  Timer? _syncTimer;
  Timer? _clockTimer;

  SyncStatus syncStatus = SyncStatus.idle;
  DateTime? lastSynced;

  DateTime get now => _clock();

  Iterable<Hazard> get hazards => _hazards.values;

  /// The hazard that report [id] is about: with others' reports of the same
  /// event, if there are any.
  Hazard? byId(String id) => _hazards[_eventOf[id] ?? id];

  List<SignSpot> get signs => _signs;

  /// The added sign that goes by [id], which may be of any who added it.
  SignSpot? signById(String id) => _signs.where((s) => s.ids.contains(id)).firstOrNull;

  Iterable<Sample> get samples => _samples.values;
  Sample? sampleById(String id) => _samples[id];

  /// Where a sample stands now, with reputation-weighted votes.
  SampleStatus assessSampleNow(Sample sample) =>
      assessSample(sample, now, reputation: (device) => weightOf(_reputation, device));

  /// Samples to draw: not expired, and not rejected by others.
  List<Sample> get liveSamples => [
        for (final s in _samples.values)
          if (assessSampleNow(s) case SampleStatus.shown || SampleStatus.disputed) s,
      ];
  /// Assesses with reputation: reliable reporters' votes count for more.
  HazardAssessment assess(Hazard hazard) =>
      assessHazard(hazard, now, reputation: (device) => weightOf(_reputation, device));

  /// Whether this device reported it, the first or not.
  bool isMine(Hazard hazard) => hazard.reports.any((r) => r.reportedBy == deviceId);

  /// How many other people reported the same as [report].
  int othersWhoReported(Hazard report) => {
    for (final r in (byId(report.id) ?? report).reports)
      if (r.reportedBy != report.reportedBy) r.reportedBy,
  }.length;

  /// How many reports this device ever made.
  int get reportsMade => _reports.values.where((r) => r.reportedBy == deviceId).length;

  /// Whether [hazard] belongs on this device's map. Your own reports always
  /// do, confirmed or not: you saw it, and "all clear" would be wrong.
  bool shows(Hazard hazard, {required bool showUnverified}) =>
      isVisible(assess(hazard), showUnverified: showUnverified || isSandbox || isMine(hazard));

  /// Whether this device can take its report of [hazard] back: a live one,
  /// which nobody else has answered with "still there". If others reported the
  /// same, theirs stay on the map.
  bool canTakeBack(Hazard hazard) {
    final event = byId(hazard.id) ?? hazard;
    if (event.official || !isMine(event) || !assess(event).status.isActive) return false;
    // All of them: with one left that is no longer ours to take back, it
    // would look as if nothing had happened.
    return _toTakeBack(event).length == event.reports.where((r) => r.reportedBy == deviceId).length;
  }

  /// This device's reports of [event] that are still its own to take back.
  Iterable<Hazard> _toTakeBack(Hazard event) => event.reports
      .where((r) => r.reportedBy == deviceId)
      .map((r) => _reports[r.id] ?? r)
      .where((r) => assessHazard(r, now).witnesses == 0);

  /// A device's track record (empty for one never seen).
  ReporterRecord recordFor(String device) => _reputation[device] ?? ReporterRecord();

  ReporterRecord get myRecord => recordFor(deviceId);

  /// Takes in events from a source other than sync: a training scenario
  /// today, a mesh or radio link later. They are folded like synced events
  /// and not re-sent.
  void receive(Iterable<HazardEvent> events) {
    events.forEach(_append);
    _refold();
    notifyListeners();
    unawaited(_save());
  }

  /// The people blocked here, the latest first.
  List<BlockedPerson> get blockedPeople => _blocked.values.toList()..sort((a, b) => b.since.compareTo(a.since));

  /// Stops listening to [person]: what they report, measure and vote is as
  /// good as never said, here and nowhere else. A hazard that others reported
  /// too stays, on their word. [about] is what the list in Settings calls them.
  Future<void> block(String person, {required String about}) async {
    if (person == deviceId) return;
    _blocked[person] = BlockedPerson(id: person, since: now.toUtc(), about: about);
    await _blockedChanged();
  }

  /// Listens to them again, with all they said in the last 60 days.
  Future<void> unblock(String person) async {
    if (_blocked.remove(person) != null) await _blockedChanged();
  }

  Future<void> _blockedChanged() async {
    // Confirmations that come back are no news to be thanked for.
    _confirmationsSeen = null;
    _refold();
    notifyListeners();
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBlocked, jsonEncode([for (final p in _blocked.values) p.toJson()]));
  }

  /// Whether [event] comes from somebody blocked here. Never an official
  /// report: anybody can put an agency's name under a report of their own, and
  /// blocking that must not silence the agency. Only of reports does the
  /// server make sure that nobody else calls theirs official.
  bool _isBlocked(HazardEvent event) =>
      _blocked.isNotEmpty &&
      !(event.kind == HazardEventKind.report && event.payload['official'] == true) &&
      (_blocked.containsKey(event.deviceId) || _blocked.containsKey(event.payload['reportedBy']));

  /// Publishes that this device finished every training scenario. Other
  /// devices give it a small, capped head start (see [ReporterRecord]).
  Future<void> publishTrainingCredential(List<String> scenarios) async {
    if (myRecord.trained) return;
    await _record(HazardEvent.trainingCredential(_uuid.v4(), deviceId, now.toUtc(), scenarios));
  }

  Future<void> load() async {
    if (!persist) {
      _refold();
      _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        _refold();
        notifyListeners();
      });
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_kBlocked) case final saved?) {
      for (final item in jsonDecode(saved) as List<Object?>) {
        if (BlockedPerson.fromJson(item) case final person?) _blocked[person.id] = person;
      }
    }
    final raw = prefs.getString(_kLog);
    Wind? air;
    if (raw != null) {
      for (final item in jsonDecode(raw) as List<Object?>) {
        final event = HazardEvent.tryFromJson((item! as Map).cast<String, Object?>());
        if (event == null) continue;
        _append(_lacksDemoWind(event) ? event.withDetails({'wind': (air ??= _demoWind()).toJson()}) : event);
      }
      // Checked when they came in; this is to know the passes again.
      await _trust.admit(_log.where(Pass.isIn).toList());
    }
    _outbox.addAll(prefs.getStringList(_kOutbox) ?? const []);
    // The server never sent what an earlier version couldn't read, and the
    // place in its list has moved past it. Once from the start, then.
    _cursor = prefs.getString(_kKinds) == HazardEventKind.supported ? prefs.getInt(_kCursor) ?? 0 : 0;
    _refold();
    // Kept, or the smoke would blow another way after every restart.
    if (air != null) await _save();

    // Re-assess once a minute so hazards expire and fade without a restart.
    // Hazards expire and settle with time, which also moves reputations.
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _refold();
      notifyListeners();
    });
    if (sync != null) {
      unawaited(syncNow());
      _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) => syncNow());
    }
  }

  @override
  void dispose() {
    network?.removeListener(_onNetworkChanged);
    _syncTimer?.cancel();
    _clockTimer?.cancel();
    thanks.dispose();
    super.dispose();
  }

  /// Files a new report from this device and returns it.
  Future<Hazard> report({
    required HazardType type,
    required HazardSeverity severity,
    required double latitude,
    required double longitude,
    String description = '',
    Map<String, Object?> details = const {},
    double? distanceMeters,
  }) async {
    final hazard = Hazard(
      id: _newId(),
      type: type,
      severity: severity,
      latitude: latitude,
      longitude: longitude,
      description: description.trim(),
      reportedBy: deviceId,
      reportedAt: now.toUtc(),
      details: {...details, if (distanceMeters != null) reporterDistanceKey: roughDistance(distanceMeters)},
    );
    await _record(HazardEvent.report(_uuid.v4(), hazard));
    return hazard;
  }

  /// Adds a contamination reading from this device and returns it.
  Future<Sample> addSample({
    required Contaminant contaminant,
    required double value,
    required SampleMethod method,
    required double latitude,
    required double longitude,
    DateTime? takenAt,
    double? depthCm,
    String note = '',
  }) async {
    final sample = Sample(
      id: _newId(),
      contaminant: contaminant,
      value: value,
      method: method,
      latitude: latitude,
      longitude: longitude,
      reportedBy: deviceId,
      reportedAt: now.toUtc(),
      takenAt: takenAt?.toUtc(),
      depthCm: depthCm,
      note: note.trim(),
    );
    await _record(HazardEvent.sample(
      _uuid.v4(),
      sampleId: sample.id,
      deviceId: deviceId,
      at: sample.reportedAt,
      payload: sample.toJson(),
    ));
    return sample;
  }

  /// Puts a traffic light or a stop sign on the map that isn't there, and
  /// returns it. [way] is for a stop sign: which way you come to it.
  Future<AddedSign> addSign(RoadSign sign, LatLng at, {int? way, List<LatLng> also = const []}) async {
    final added = AddedSign(id: _newId(), sign: sign, at: at, also: also, way: way, by: deviceId, when: now.toUtc());
    await _record(
      HazardEvent.sign(_uuid.v4(), signId: added.id, deviceId: deviceId, at: added.when, payload: added.toJson()),
    );
    return added;
  }

  /// Says of the sign [id] that it is there, or that it isn't: of your own that
  /// takes it back.
  Future<void> voteSign(String id, {required bool there}) =>
      _vote(id, there ? VoteKind.confirm : VoteKind.clear);

  /// Records this device's "still there" or "it's gone" vote. On a sample
  /// it means "matches what I measured" or "looks wrong".
  Future<void> vote(String hazardId, VoteKind kind, {double? distanceMeters}) =>
      _vote(_eventOf[hazardId] ?? hazardId, kind, distanceMeters: distanceMeters);

  /// The same on exactly the report [id], and not on the event it is part of.
  Future<void> _vote(String id, VoteKind kind, {double? distanceMeters}) => _record(
        HazardEvent.vote(
          _uuid.v4(),
          id,
          HazardVote(deviceId: deviceId, kind: kind, at: now.toUtc(), distanceMeters: distanceMeters == null ? null : roughDistance(distanceMeters)),
        ),
      );

  /// Takes back a report made here, on every device (see `assessHazard`).
  ///
  /// It is sent as the reporter's own "it's gone" vote rather than as a new
  /// kind of event: servers up to 0.9.2 refuse the whole batch an unknown
  /// kind arrives in, which would hold up this phone's other reports.
  ///
  /// Somebody who doesn't see their report appear makes it again. So with
  /// [doubles], the same thing reported from here on the same spot goes too:
  /// otherwise it would stay, and it would look as if nothing had happened.
  /// Not for undoing a slip of the finger, which is about that one report.
  ///
  /// [hazardId] may be an event that somebody else reported first: only what
  /// was reported from here goes.
  Future<void> takeBack(String hazardId, {bool doubles = false}) async {
    final event = byId(hazardId);
    final asked = _reports[hazardId];
    final own = asked != null && asked.reportedBy == deviceId;
    final ids = {
      if (own) hazardId,
      if (event != null && (doubles || !own)) ...{
        for (final report in _toTakeBack(event)) report.id,
        // A drill doesn't join them.
        for (final other in hazards)
          if (_isDouble(other, event) && canTakeBack(other))
            for (final report in _toTakeBack(other)) report.id,
      },
    }.toList();
    _takenTogether[hazardId] = ids;
    await Future.wait([for (final id in ids) _vote(id, VoteKind.clear)]);
  }

  /// Undoes [takeBack], for all that went with it.
  Future<void> putBack(String hazardId) =>
      Future.wait([for (final id in _takenTogether.remove(hazardId) ?? [hazardId]) _vote(id, VoteKind.confirm)]);

  final _takenTogether = <String, List<String>>{};

  /// As far apart as two positions of a phone that lies still.
  static const _sameSpotMeters = 50.0;

  static bool _isDouble(Hazard a, Hazard b) =>
      a.type == b.type && distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude) <= _sameSpotMeters;

  /// What this device reported that is on the map now, the latest first: when
  /// and where it was reported from here, whoever else did.
  List<Hazard> get myLiveReports => [
    for (final h in hazards)
      if (!h.official && shows(h, showUnverified: true)) ?h.reports.where((r) => r.reportedBy == deviceId).lastOrNull,
  ]..sort((a, b) => b.reportedAt.compareTo(a.reportedAt));

  /// The latest vote this device cast on a hazard, if any.
  VoteKind? myVote(Hazard hazard) {
    HazardVote? latest;
    for (final vote in hazard.votes) {
      if (vote.deviceId == deviceId && (latest == null || vote.at.isAfter(latest.at))) latest = vote;
    }
    return latest?.kind;
  }

  /// The wind the app looked up for a hazard that arrived without one, or
  /// null to leave it as it is. Set by `main`, from [HazardWinds]; null in
  /// a sandbox and in tests, which then see the reports exactly as stored.
  Wind? Function(Hazard hazard)? localWind;

  /// Told where the map is being looked at, so the hazards near there get
  /// their wind first. Set by `main`, like [localWind].
  void Function(LatLng place)? lookingAt;

  /// Called when that wind changes, so the map draws the new clouds.
  void windsChanged() {
    _refold();
    notifyListeners();
  }

  /// The hazards as the map should show them: those that drift and came
  /// with no wind are given the one looked up for their place.
  ///
  /// Only the copies handed out change. Nothing is written to the log, the
  /// outbox or the map server, so no report is ever rewritten, and a wind
  /// its reporter gave always wins (see [HazardWinds.forHazard]).
  Map<String, Hazard> _withLookedUpWind(Map<String, Hazard> hazards) {
    final lookUp = localWind;
    if (lookUp == null) return hazards;
    Hazard given(Hazard hazard) => switch (lookUp(hazard)) {
      final wind? => hazard.copyWith(details: {...hazard.details, 'wind': wind.toJson()}),
      null => hazard,
    };
    return {
      for (final MapEntry(:key, :value) in hazards.entries)
        // Each place it was reported at has its own wind: one fire can be
        // two marks a county apart.
        key: given(value).copyWith(alsoAt: [for (final place in value.alsoAt) given(place)]),
    };
  }

  /// The demo hazards on this device's map.
  List<Hazard> get demoHazards => [
        for (final h in _hazards.values)
          if (h.isDemo && assess(h).status.isActive) h,
      ];

  /// Shows what the map does without waiting for real reports, in place of
  /// any demos already there. They stay on this device: nothing about them
  /// enters the outbox.
  ///
  /// [wind] is the weather where they stand, for those of them that drift:
  /// without it they would sit there with no cloud and nothing moving. They
  /// are all within a few kilometres of each other, so one wind does for all.
  /// Null offline or when the setting is off, and then one is made up, which
  /// is no less true of the rest of a pretend hazard. So it is on a still day,
  /// when there would be nothing to see.
  Future<void> addDemoHazards(List<(DemoHazard, LatLng)> placed, {Wind? wind}) async {
    _forgetDemos();
    final random = math.Random();
    final weather = _demoWind(wind);
    for (final (i, (demo, at)) in placed.indexed) {
      final reportedAt = now.toUtc().subtract(Duration(minutes: 20 + random.nextInt(90)));
      final hazard = Hazard(
        id: _uuid.v4(),
        type: demo.type,
        severity: demo.severity,
        latitude: at.latitude,
        longitude: at.longitude,
        description: demo.text,
        reportedBy: '${Hazard.demoReporter}$i',
        reportedAt: reportedAt,
        details: {if (demo.type.spreadsWithWind) 'wind': weather.toJson()},
      );
      _append(HazardEvent.report(_uuid.v4(), hazard));
      for (var c = 0; c < (demo.confirmed ? 2 : 1); c++) {
        final vote = HazardVote(
          deviceId: 'demo-witness-$i-$c',
          kind: VoteKind.confirm,
          at: reportedAt.add(Duration(minutes: 5 + c * 7)),
          distanceMeters: 300,
        );
        _append(HazardEvent.vote(_uuid.v4(), hazard.id, vote));
      }
    }
    _refold();
    notifyListeners();
    await _save();
  }

  /// The wind for demo hazards: [real], what blows where they stand, or one
  /// made up when that is unknown or too weak to show anything drifting.
  static Wind _demoWind([Wind? real]) {
    if (real != null && real.speedKmh >= 6) return real;
    final random = math.Random();
    return Wind(
      fromDegrees: real?.fromDegrees ?? random.nextInt(36) * 10.0,
      // Enough to carry a cloud somewhere, and not a gale.
      speedKmh: 11 + random.nextInt(14).toDouble(),
    );
  }

  /// Whether [event] put a demo on the map that should drift and can't:
  /// before 0.35.1 they were placed without a wind. They are only on this
  /// device, so they can be mended where they are kept.
  static bool _lacksDemoWind(HazardEvent event) =>
      event.kind == HazardEventKind.report &&
      event.deviceId.startsWith(Hazard.demoReporter) &&
      HazardType.parse('${event.payload['type']}').spreadsWithWind &&
      Wind.fromJson((event.payload['details'] as Map?)?['wind']) == null;

  /// Takes every demo hazard off the map, and out of the log.
  Future<void> removeDemoHazards() async {
    _forgetDemos();
    _refold();
    notifyListeners();
    await _save();
  }

  /// Drops the demos and all that was said about them, expired ones too.
  /// Earlier versions let people vote on them, and queued it for the server.
  void _forgetDemos() {
    final demos = {
      for (final h in _hazards.values)
        if (h.isDemo) h.id,
    };
    _log.removeWhere((event) {
      if (!demos.contains(event.hazardId)) return false;
      _logIds.remove(event.id);
      _outbox.remove(event.id);
      return true;
    });
  }

  /// Pushes the outbox, then pulls everything new. Failures just mark the
  /// status offline; the outbox keeps the events for next time.
  Future<void> syncNow() async {
    final sync = this.sync;
    if (sync == null || syncStatus == SyncStatus.syncing) return;
    if (network?.online == false) {
      if (syncStatus != SyncStatus.paused) {
        syncStatus = SyncStatus.paused;
        notifyListeners();
      }
      return;
    }
    syncStatus = SyncStatus.syncing;
    notifyListeners();
    try {
      final pending = [for (final e in _log) if (_outbox.contains(e.id)) e];
      final signs = [for (final e in pending) if (e.kind == HazardEventKind.sign) e];
      await _push(sync, [for (final e in pending) if (e.kind != HazardEventKind.sign) e]);
      // On their own: a server from before them refuses all that comes with
      // one, and reports must get through. They wait for it to be updated.
      try {
        await _push(sync, signs);
      } on PushRefused catch (e) {
        debugPrint('$e');
      }

      final pulled = await sync.pull(_cursor);
      (await _trust.admit(pulled.events)).forEach(_receive);
      _cursor = pulled.cursor;
      _refold();
      await _save();
      syncStatus = SyncStatus.synced;
      lastSynced = now;
    } on OfflineModeException {
      // Offline mode came on mid-sync; the gated client refused.
      syncStatus = SyncStatus.paused;
    } catch (_) {
      syncStatus = SyncStatus.offline;
    }
    notifyListeners();
  }

  Future<void> _push(SyncClient sync, List<HazardEvent> pending) async {
    final sent = [for (final e in pending) await _sign(_withReturn(e))];
    await sync.push([if (sent.any((e) => e.proof != null)) identity!.pass, ...sent]);
    _outbox.removeAll(pending.map((e) => e.id));
    for (final e in sent) {
      _log[_log.indexWhere((old) => old.id == e.id)] = e;
    }
  }

  /// How long a report has to have waited before it was the connection that
  /// held it up, and not the time it takes to send.
  static const _heldUp = Duration(minutes: 5);

  /// [event] as it goes out: a report of no internet that had to wait for
  /// some says when it came back.
  HazardEvent _withReturn(HazardEvent event) =>
      event.kind == HazardEventKind.report &&
          event.payload['type'] == HazardType.noInternet.name &&
          now.difference(event.at) >= _heldUp
      ? event.withDetails({Hazard.backAtKey: now.toUtc().toIso8601String()})
      : event;

  /// Signed only now, since until it goes out it can still change.
  Future<HazardEvent> _sign(HazardEvent event) async => switch (identity) {
    final me? when event.deviceId == me.account => me.sign(event),
    _ => event,
  };

  /// An id for something reported here. An account's start with its number,
  /// so that nobody else can claim one (see [Trust]).
  String _newId() => identity == null ? _uuid.v4() : '$deviceId:${_uuid.v4()}';

  /// How many reports, readings and signs made here nobody else has yet.
  int get waiting => _log
      .where((e) => _outbox.contains(e.id) && e.kind != HazardEventKind.vote && e.kind != HazardEventKind.credential)
      .length;

  Future<void> _record(HazardEvent event, {bool outbox = true}) async {
    _append(event);
    onRecorded?.call(event);
    if (outbox) _outbox.add(event.id);
    _refold();
    notifyListeners();
    await _save();
    if (outbox) unawaited(syncNow());
  }

  /// Adds what the server has. Of a report from here, its copy is the one
  /// everybody else reads: if the answer to an earlier try got lost, ours has
  /// a later [Hazard.backAt] than what was sent.
  void _receive(HazardEvent event) {
    if (event.deviceId == deviceId && event.payload['type'] == HazardType.noInternet.name) {
      final mine = _log.indexWhere((e) => e.id == event.id);
      if (mine >= 0) _log[mine] = event;
    }
    _append(event);
  }

  void _append(HazardEvent event) {
    if (_logIds.add(event.id)) _log.add(event);
  }

  void _refold() {
    final heard = _blocked.isEmpty ? _log : [for (final e in _log) if (!_isBlocked(e)) e];
    _reports = foldHazardEvents(heard);
    // A drill is about the reports it was written with, each on its own.
    final joined = isSandbox ? null : joinReports(_reports);
    _hazards = _withLookedUpWind(joined?.events ?? _reports);
    _eventOf = joined?.eventOf ?? const {};
    _samples = foldSamples(heard);
    final signs = [for (final spot in foldSigns(heard, now: now)) if (spot.isFor(deviceId)) spot];
    final are = [
      for (final s in signs) '${s.ids}${s.at}${s.corners.length}${s.isFrom(deviceId)}${s.people}',
    ].join();
    if (are != _signsAre) {
      _signs = signs;
      _signsAre = are;
    }
    _reputation = computeReputation(_hazards.values, now, trained: trainedDevices(heard));
    _noticeNewConfirmations();
  }

  /// Raises [thanks] when other devices newly confirm one of our reports, by
  /// a vote or by reporting the same. The first pass only records the counts,
  /// so history never toasts.
  void _noticeNewConfirmations() {
    final counts = {
      for (final h in _hazards.values)
        if (h.reports.where((r) => r.reportedBy == deviceId).firstOrNull case final mine?)
          mine.id: backersOf(h, mine).length,
    };
    final seen = _confirmationsSeen;
    _confirmationsSeen = counts;
    if (seen == null) return;
    for (final MapEntry(key: id, value: count) in counts.entries) {
      final before = seen[id] ?? 0;
      if (count > before) {
        thanks.value = ThankYou(hazard: byId(id)!, confirmations: count, multiplier: myRecord.multiplier);
      }
    }
  }

  Future<void> _save() async {
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    // Drop events for hazards that ended more than 60 days ago, so the local
    // log can't grow forever. Settled hazards are kept that long because
    // reporters' reputations are built from them. The server keeps the
    // full history. A feed's reports build nobody's reputation and arrive by
    // the hundred, so they go as soon as they expire, and earlier versions of
    // one go at once.
    final cutoff = now.subtract(const Duration(days: 60));
    final stale = {
      for (final hazard in _hazards.values)
        if (assess(hazard) case final a when !a.status.isActive && a.expiresAt.isBefore(hazard.official ? now : cutoff))
          for (final report in hazard.reports) report.id,
    };
    // A blocked person's report can't be seen to end, so it and the votes on
    // it go by their own age.
    final unheard = {
      for (final e in _log)
        if (e.kind == HazardEventKind.report && _isBlocked(e) && !_reports.containsKey(e.hazardId)) e.hazardId,
    };
    bool forgotten(HazardEvent e) => unheard.contains(e.hazardId) && e.at.isBefore(cutoff);
    final keep = [
      for (final e in _log)
        // However old, what nobody else has yet still has to go out.
        if (_outbox.contains(e.id) || !stale.contains(e.hazardId) && !forgotten(e) && !isSuperseded(e, _reports)) e.toJson(),
    ];
    await prefs.setString(_kLog, jsonEncode(keep));
    await prefs.setStringList(_kOutbox, _outbox.toList());
    await prefs.setInt(_kCursor, _cursor);
    await prefs.setString(_kKinds, HazardEventKind.supported);
  }
}

/// Other people confirmed one of this device's reports.
class ThankYou {
  const ThankYou({required this.hazard, required this.confirmations, required this.multiplier});

  final Hazard hazard;

  /// How many other devices have now confirmed it.
  final int confirmations;

  /// This device's current vote weight, to show the reward.
  final double multiplier;
}
