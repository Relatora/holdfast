import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_filter.dart';
import '../platform/feel.dart';
import '../car/car_theme.dart';
import '../vehicle/vehicle.dart';
import '../map/map_layers.dart';
import '../borders/border_note.dart';
import '../placement/search_order.dart';
import '../routing/road_kinds.dart';
import '../routing/usual_way.dart';
import '../theme/app_theme_mode.dart';
import '../voice/cues.dart' show DriveSound;

/// User preferences that survive restarts, exposed as a [ChangeNotifier] so
/// widgets rebuild when a setting changes.
///
/// Everything is stored in [SharedPreferences]: these are a handful of small
/// values, and keeping them out of the hazard/region stores means a corrupt
/// map download can never reset someone's theme or onboarding choice.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs, {required this.isFirstLaunch});

  /// Loads settings and records that the app has now been opened once.
  static Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final firstLaunch = !(prefs.getBool(_kLaunchedBefore) ?? false);
    await prefs.setBool(_kLaunchedBefore, true);
    if (prefs.getString(_kDeviceId) == null) {
      await prefs.setString(_kDeviceId, const Uuid().v4());
    }
    final settings = AppSettings._(prefs, isFirstLaunch: firstLaunch);
    Feel.on = settings.touchFeedback;
    return settings;
  }

  static const _kLaunchedBefore = 'launchedBefore';
  static const _kThemeMode = 'themeMode';
  static const _kBatterySaver = 'batterySaver';
  static const _kWarningsGiven = 'warningsGiven';
  static const _kShowIntro = 'showIntro';
  static const _kTermsAgreed = 'termsAgreed';
  static const _kTermsAgreedAt = 'termsAgreedAt';
  static const _kTiltedDriving = 'tiltedDriving';
  static const _kNudgeAtLights = 'nudgeAtLights';
  static const _kShareSpeed = 'shareSpeed';
  static const _kVehicle = 'vehicle';
  static const _kVehicleColor = 'vehicleColor';
  static const _kSawVehicleHint = 'sawVehicleHint';
  static const _kCarTheme = 'carTheme';
  static const _kCarLight = 'carLight';
  static const _kTouchFeedback = 'touchFeedback';
  static const _kSpokenDirections = 'spokenDirections', _kDriveSound = 'driveSound';
  static const _kZoomButtons = 'zoomButtons';
  static const _kBorders = 'borders';
  static const _kSearchOrder = 'search_order';
  static const _kUsualWay = 'usualWay';
  static const _kParkFirst = 'parkFirst';
  static const _kKeepOff = 'keepOff';
  static const _kHiddenLayers = 'hiddenLayers';
  static const _kShownLayers = 'shownLayers';
  static const _kOnboardingDismissed = 'onboardingDismissed';
  static const _kShowUnverified = 'showUnverifiedHazards';
  static const _kHazardCategories = 'hazardCategories';
  static const _kNuclearView = 'nuclearView';
  static const _kFetchWind = 'fetchWind';
  static const _kFetchAir = 'fetchAir';
  static const _kWeatherAlerts = 'weatherAlertsOn';
  static const _kSolarAlerts = 'solarAlertsOn';
  static const _kNuclearAlerts = 'nuclearAlertsOn';
  static const _kOfflineMode = 'offlineMode';
  static const _kStreamWorld = 'streamWorld';
  static const _kUpdateNotices = 'updateNotices';
  static const _kUpdateMapsOnWifi = 'updateMapsOnWifi';
  static const _kAnnouncedUpdates = 'announcedUpdates';
  static const _kLastUpdateNotice = 'lastUpdateNotice';
  static const _kNotificationPermissionAsked = 'notificationPermissionAsked';
  static const _kTrainingStars = 'trainingStars';
  static const _kTasksShown = 'trainingTasksShown';
  static const _kCelebrated = 'celebratedAchievements';
  static const _kDeviceId = 'deviceId';
  static const _kStartWithWorld = 'startWithWorld';
  static const _kWatchOrder = 'watchOrder';
  static const _kWatchHidden = 'watchHidden';
  static const _kPanelOrder = 'centrePanels';
  static const _kGlobeOff = 'globeOff', _kCurrents = 'oceanCurrents';
  static const _kReportOrder = 'reportOrder';
  static const _kDrivingOrder = 'drivingReportOrder';
  static const _kHazardOrder = 'hazardOrder';
  static const _kHazardSort = 'hazardSort';

  final SharedPreferences _prefs;

  /// True only during the very first session after install.
  final bool isFirstLaunch;

  /// Random, stable identifier for this install. Hazard votes are counted
  /// once per device, so this is what stops one phone from verifying its own
  /// report. (Signed device keys replace it in a later milestone.)
  String get deviceId => _prefs.getString(_kDeviceId)!;

  AppThemeMode get themeMode => AppThemeMode.parse(_prefs.getString(_kThemeMode));
  set themeMode(AppThemeMode value) {
    _prefs.setString(_kThemeMode, value.name);
    notifyListeners();
  }

  /// Battery saver turns off decorative animation and pulsing markers. It is
  /// the "emergency mode" switch: looking good must never cost battery when
  /// it matters.
  bool get batterySaver => _prefs.getBool(_kBatterySaver) ?? false;
  set batterySaver(bool value) {
    _prefs.setBool(_kBatterySaver, value);
    notifyListeners();
  }

  /// While driving, the map leans towards the horizon. Battery saver keeps
  /// it flat whatever this says: a tilted map loads more of the road ahead.
  bool get tiltedDriving => _prefs.getBool(_kTiltedDriving) ?? true;
  set tiltedDriving(bool value) {
    _prefs.setBool(_kTiltedDriving, value);
    notifyListeners();
  }

  /// A sign and a soft sound a few seconds before traffic lights.
  bool get nudgeAtLights => _prefs.getBool(_kNudgeAtLights) ?? true;
  set nudgeAtLights(bool value) {
    _prefs.setBool(_kNudgeAtLights, value);
    notifyListeners();
  }

  /// Whether a drive tells others how fast the road is; null until you were
  /// asked. Nothing is shared before you say yes.
  bool? get shareSpeed => _prefs.getBool(_kShareSpeed);
  set shareSpeed(bool? value) {
    value == null ? _prefs.remove(_kShareSpeed) : _prefs.setBool(_kShareSpeed, value);
    notifyListeners();
  }

  /// Buttons, dials and warnings can be felt (see feel.dart).
  bool get touchFeedback => _prefs.getBool(_kTouchFeedback) ?? true;
  set touchFeedback(bool value) {
    _prefs.setBool(_kTouchFeedback, value);
    Feel.on = value;
    notifyListeners();
  }

  /// What you are on the road, for a trip by car.
  Vehicle get vehicle => Vehicle.values.asNameMap()[_prefs.getString(_kVehicle)] ?? Vehicle.car;
  set vehicle(Vehicle value) {
    _prefs.setString(_kVehicle, value.name);
    notifyListeners();
  }

  VehicleColor get vehicleColor =>
      VehicleColor.values.asNameMap()[_prefs.getString(_kVehicleColor)] ?? VehicleColor.amber;
  set vehicleColor(VehicleColor value) {
    _prefs.setString(_kVehicleColor, value.name);
    notifyListeners();
  }

  /// The colours of the car's own screen.
  CarTheme get carTheme => CarTheme.values.asNameMap()[_prefs.getString(_kCarTheme)] ?? CarTheme.sunny;
  set carTheme(CarTheme value) {
    _prefs.setString(_kCarTheme, value.name);
    notifyListeners();
  }

  /// Whether they are light or dark with the car, or always the same.
  CarLight get carLight => CarLight.values.asNameMap()[_prefs.getString(_kCarLight)] ?? CarLight.car;
  set carLight(CarLight value) {
    _prefs.setString(_kCarLight, value.name);
    notifyListeners();
  }

  /// Told once that a tap on yourself changes your vehicle.
  bool get sawVehicleHint => _prefs.getBool(_kSawVehicleHint) ?? false;
  set sawVehicleHint(bool value) => _prefs.setBool(_kSawVehicleHint, value);

  /// How turns, hazards ahead and the arrival are told while driving. Before
  /// there were short sounds it was a voice or nothing.
  DriveSound get driveSound =>
      DriveSound.values.asNameMap()[_prefs.getString(_kDriveSound)] ??
      (_prefs.getBool(_kSpokenDirections) ?? true ? DriveSound.voice : DriveSound.off);
  set driveSound(DriveSound value) {
    _prefs.setString(_kDriveSound, value.name);
    notifyListeners();
  }

  /// In a wide desktop window the app opens on the globe, rather than on the
  /// map of where you are.
  bool get startWithWorld => _prefs.getBool(_kStartWithWorld) ?? true;
  set startWithWorld(bool value) {
    _prefs.setBool(_kStartWithWorld, value);
    notifyListeners();
  }

  /// The person's own order of things in the command centre, by name. What an
  /// update adds is not in it, and comes after.
  List<String> get watchOrder => _prefs.getStringList(_kWatchOrder) ?? const [];
  set watchOrder(List<String> value) => _setNames(_kWatchOrder, value);
  List<String> get panelOrder => _prefs.getStringList(_kPanelOrder) ?? const [];
  set panelOrder(List<String> value) => _setNames(_kPanelOrder, value);

  /// The report buttons as the person likes them, usually and while driving:
  /// names of kinds of hazard, the first ones first. Empty for the usual order.
  List<String> get reportOrder => _prefs.getStringList(_kReportOrder) ?? const [];
  set reportOrder(List<String> value) => _setNames(_kReportOrder, value);
  List<String> get drivingReportOrder => _prefs.getStringList(_kDrivingOrder) ?? const [];
  set drivingReportOrder(List<String> value) => _setNames(_kDrivingOrder, value);

  /// The same for the groups in the Hazards list, and how that list is sorted.
  List<String> get hazardOrder => _prefs.getStringList(_kHazardOrder) ?? const [];
  set hazardOrder(List<String> value) => _setNames(_kHazardOrder, value);
  HazardSort get hazardSort =>
      HazardSort.values.asNameMap()[_prefs.getString(_kHazardSort)] ?? HazardSort.nearest;
  set hazardSort(HazardSort value) {
    _prefs.setString(_kHazardSort, value.name);
    notifyListeners();
  }

  /// The kinds of events not watched, and what is switched off on the globe.
  Set<String> get watchHidden => {...?_prefs.getStringList(_kWatchHidden)};
  set watchHidden(Set<String> value) => _setNames(_kWatchHidden, [...value]);
  Set<String> get globeOff => {...?_prefs.getStringList(_kGlobeOff)};
  set globeOff(Set<String> value) => _setNames(_kGlobeOff, [...value]);

  /// Whether the globe shows how the sea flows. Null until somebody has said
  /// so: then it does, and asks. Up to 0.56 it was one of [globeOff].
  bool? get oceanCurrents => _prefs.getBool(_kCurrents) ?? (globeOff.contains('currents') ? false : null);
  set oceanCurrents(bool? value) {
    value == null ? _prefs.remove(_kCurrents) : _prefs.setBool(_kCurrents, value);
    globeOff = globeOff..remove('currents');
  }

  void _setNames(String key, List<String> names) {
    _prefs.setStringList(key, names);
    notifyListeners();
  }

  /// What the map shows. Kept as what differs from how each layer starts, so
  /// one that comes with an update starts as it should.
  bool showsLayer(MapLayer layer) => layer.atFirst
      ? !(_prefs.getStringList(_kHiddenLayers) ?? const []).contains(layer.name)
      : (_prefs.getStringList(_kShownLayers) ?? const []).contains(layer.name);
  void showLayer(MapLayer layer, bool on) {
    final key = layer.atFirst ? _kHiddenLayers : _kShownLayers;
    final changed = {...?_prefs.getStringList(key)};
    on == layer.atFirst ? changed.remove(layer.name) : changed.add(layer.name);
    _prefs.setStringList(key, changed.toList());
    notifyListeners();
  }

  /// What to do when a place or a way out is in another country. Asked at
  /// first; not everybody can cross.
  BorderChoice get borders => BorderChoice.parse(_prefs.getString(_kBorders));
  set borders(BorderChoice value) {
    _prefs.setString(_kBorders, value.name);
    notifyListeners();
  }

  /// How trips start: by car, on foot, or whichever fits the connection.
  UsualWay get usualWay => UsualWay.parse(_prefs.getString(_kUsualWay));
  set usualWay(UsualWay value) {
    _prefs.setString(_kUsualWay, value.name);
    notifyListeners();
  }

  /// A drive is set up to the closest parking instead of to the place itself.
  bool get parkFirst => _prefs.getBool(_kParkFirst) ?? false;
  set parkFirst(bool value) {
    _prefs.setBool(_kParkFirst, value);
    notifyListeners();
  }

  /// The kinds of road directions go around where they can.
  Set<RoadKind> get keepOff {
    final names = _prefs.getStringList(_kKeepOff) ?? const [];
    return {
      for (final kind in RoadKind.values)
        if (names.contains(kind.name)) kind,
    };
  }

  void setKeepOff(RoadKind kind, bool value) {
    final kinds = {...keepOff}..remove(kind);
    _prefs.setStringList(_kKeepOff, [for (final k in kinds) k.name, if (value) kind.name]);
    notifyListeners();
  }

  /// Whether a search puts your own country or the closest places first.
  SearchOrder get searchOrder => SearchOrder.parse(_prefs.getString(_kSearchOrder));
  set searchOrder(SearchOrder value) {
    _prefs.setString(_kSearchOrder, value.name);
    notifyListeners();
  }

  /// Zoom buttons on the map. On by default, for gloves, trackpads and
  /// anyone who can't pinch; a phone user who doesn't need them can have the
  /// room back.
  bool get zoomButtons => _prefs.getBool(_kZoomButtons) ?? true;
  set zoomButtons(bool value) {
    _prefs.setBool(_kZoomButtons, value);
    notifyListeners();
  }

  /// The animated intro on start. On by default, until its "Don't show this
  /// again" box is ticked; the Settings switch turns it back on. When off,
  /// the system's static splash still covers loading.
  bool get showIntro => _prefs.getBool(_kShowIntro) ?? true;
  set showIntro(bool value) {
    _prefs.setBool(_kShowIntro, value);
    notifyListeners();
  }

  /// Which terms of use were agreed to on this device (0: none), and when. See
  /// `lib/legal/legal_text.dart`.
  int get termsAgreed => _prefs.getInt(_kTermsAgreed) ?? 0;
  DateTime? get termsAgreedAt => DateTime.tryParse(_prefs.getString(_kTermsAgreedAt) ?? '');
  void agreeToTerms(int version) {
    _prefs.setInt(_kTermsAgreed, version);
    _prefs.setString(_kTermsAgreedAt, DateTime.now().toUtc().toIso8601String());
    notifyListeners();
  }

  /// Does [then] now, or as soon as those terms are agreed to.
  void onceAgreed(int version, VoidCallback then) {
    if (termsAgreed >= version) return then();
    late final VoidCallback look;
    look = () {
      if (termsAgreed < version) return;
      removeListener(look);
      then();
    };
    addListener(look);
  }

  /// The tour has been seen, so nothing offers it any more. It stays in Settings.
  bool get onboardingDismissed => _prefs.getBool(_kOnboardingDismissed) ?? false;
  set onboardingDismissed(bool value) {
    _prefs.setBool(_kOnboardingDismissed, value);
    notifyListeners();
  }

  /// Other people's unconfirmed reports are hidden by default to limit panic
  /// and abuse; people who want the raw feed can opt in.
  bool get showUnverifiedHazards => _prefs.getBool(_kShowUnverified) ?? false;
  set showUnverifiedHazards(bool value) {
    _prefs.setBool(_kShowUnverified, value);
    notifyListeners();
  }

  /// Hazard categories shown on the map; empty means every category. A
  /// shortlist, so someone tracking floods isn't wading through every
  /// police report. Directions still avoid hazards that are filtered out.
  Set<HazardCategory> get hazardCategories => {
    for (final name in _prefs.getStringList(_kHazardCategories) ?? const <String>[])
      ?HazardCategory.values.asNameMap()[name],
  };
  set hazardCategories(Set<HazardCategory> value) {
    _prefs.setStringList(_kHazardCategories, [for (final c in value) c.name]);
    notifyListeners();
  }

  /// Offline mode: like airplane mode, for this app only. The app uses no
  /// network at all while it is on (see `NetworkGate`).
  bool get offlineMode => _prefs.getBool(_kOfflineMode) ?? false;
  set offlineMode(bool value) {
    _prefs.setBool(_kOfflineMode, value);
    notifyListeners();
  }

  /// Online, show the world beyond the downloaded maps by streaming it.
  /// Downloaded areas always come from the device either way.
  bool get streamWorld => _prefs.getBool(_kStreamWorld) ?? true;
  set streamWorld(bool value) {
    _prefs.setBool(_kStreamWorld, value);
    notifyListeners();
  }

  /// Whether newer maps come by themselves where that costs nothing: see
  /// `MapUpdater`.
  bool get updateMapsOnWifi => _prefs.getBool(_kUpdateMapsOnWifi) ?? true;
  set updateMapsOnWifi(bool value) {
    _prefs.setBool(_kUpdateMapsOnWifi, value);
    notifyListeners();
  }

  /// How often to be told about newer maps: see [UpdateNoticeFrequency].
  UpdateNoticeFrequency get updateNotices =>
      UpdateNoticeFrequency.values.asNameMap()[_prefs.getString(_kUpdateNotices)] ?? UpdateNoticeFrequency.everyUpdate;
  set updateNotices(UpdateNoticeFrequency value) {
    _prefs.setString(_kUpdateNotices, value.name);
    notifyListeners();
  }

  /// Map builds already announced, as `RegionStore.updateKey`s, so each
  /// is announced once.
  Set<String> get announcedUpdates => (_prefs.getStringList(_kAnnouncedUpdates) ?? const []).toSet();

  /// When the last map update notification went out.
  DateTime? get lastUpdateNotice => DateTime.tryParse(_prefs.getString(_kLastUpdateNotice) ?? '');

  /// Records an update notification for [keys] at [at]. [keep] is every
  /// build still waiting; announced builds no longer waiting (updated,
  /// deleted or superseded) are forgotten, so the list stays short.
  void recordUpdateNotice(Iterable<String> keys, DateTime at, {required Set<String> keep}) {
    final announced = {...announcedUpdates.where(keep.contains), ...keys};
    _prefs.setStringList(_kAnnouncedUpdates, announced.toList());
    _prefs.setString(_kLastUpdateNotice, at.toUtc().toIso8601String());
  }

  /// Whether the app has asked for notification permission yet. It asks
  /// once by itself (after the first map download); after that only when
  /// the user changes the notification setting.
  bool get notificationPermissionAsked => _prefs.getBool(_kNotificationPermissionAsked) ?? false;
  set notificationPermissionAsked(bool value) => _prefs.setBool(_kNotificationPermissionAsked, value);

  /// Whether "Use current wind" may ask Open-Meteo for the wind at a
  /// hazard. Only the hazard's coordinates are sent.
  bool get fetchWind => _prefs.getBool(_kFetchWind) ?? true;
  set fetchWind(bool value) {
    _prefs.setBool(_kFetchWind, value);
    notifyListeners();
  }

  /// Whether the panel shows the air quality, from Open-Meteo. The place
  /// asked about is rounded to about 11 kilometres first.
  bool get fetchAir => _prefs.getBool(_kFetchAir) ?? true;
  set fetchAir(bool value) {
    _prefs.setBool(_kFetchAir, value);
    notifyListeners();
  }

  /// Whether to ask the weather services about official alerts. The place
  /// asked about is rounded to about a kilometre first.
  bool get weatherAlerts => _prefs.getBool(_kWeatherAlerts) ?? true;
  set weatherAlerts(bool value) {
    _prefs.setBool(_kWeatherAlerts, value);
    notifyListeners();
  }

  /// Whether to ask about nuclear power stations in trouble. It goes with the
  /// same question to the same service as the weather, so until somebody
  /// chooses, it is on for whoever has that on, and nobody is asked about a
  /// place they had switched off.
  bool get nuclearAlerts => _prefs.getBool(_kNuclearAlerts) ?? weatherAlerts;
  set nuclearAlerts(bool value) {
    _prefs.setBool(_kNuclearAlerts, value);
    notifyListeners();
  }

  /// Whether to ask NOAA about storms from the sun. Nothing about where you
  /// are goes with it.
  bool get solarAlerts => _prefs.getBool(_kSolarAlerts) ?? true;
  set solarAlerts(bool value) {
    _prefs.setBool(_kSolarAlerts, value);
    notifyListeners();
  }

  /// Best stars (1-3) per training scenario finished, by scenario id.
  Map<String, int> get trainingStars {
    final raw = _prefs.getString(_kTrainingStars);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map).map((k, v) => MapEntry(k as String, (v as num).toInt()));
  }

  /// Records [stars] for a scenario, keeping the best result.
  void recordTraining(String scenarioId, int stars) {
    final all = trainingStars;
    if ((all[scenarioId] ?? 0) >= stars) return;
    all[scenarioId] = stars;
    _prefs.setString(_kTrainingStars, jsonEncode(all));
    notifyListeners();
  }

  /// Forgets the stars of one drill, so it can be earned again.
  void resetTraining(String scenarioId) {
    _prefs.setString(_kTrainingStars, jsonEncode(trainingStars..remove(scenarioId)));
    notifyListeners();
  }

  /// Every drill as if none had been played: no stars, and each demo offered
  /// first again.
  void resetAllTraining() {
    _prefs
      ..remove(_kTrainingStars)
      ..remove(_kTasksShown);
    notifyListeners();
  }

  /// The kinds of drill task whose demo has played to the end, by name.
  Set<String> get tasksShown => (_prefs.getStringList(_kTasksShown) ?? const []).toSet();
  void markTaskShown(String kind) {
    _prefs.setStringList(_kTasksShown, {...tasksShown, kind}.toList());
    notifyListeners();
  }

  /// Achievements whose unlock has already been celebrated, so the badge
  /// pop plays once.
  Set<String> get celebratedAchievements => (_prefs.getStringList(_kCelebrated) ?? const []).toSet();
  void markCelebrated(Iterable<String> ids) =>
      _prefs.setStringList(_kCelebrated, {...celebratedAchievements, ...ids}.toList());

  /// The warnings that filled the screen already, and how long to remember
  /// each (see lib/warning/).
  Map<String, DateTime> get warningsGiven {
    try {
      return {
        for (final MapEntry(:key, :value) in (jsonDecode(_prefs.getString(_kWarningsGiven) ?? '{}') as Map).entries)
          key as String: DateTime.fromMillisecondsSinceEpoch(value as int),
      };
    } catch (_) {
      return const {};
    }
  }

  set warningsGiven(Map<String, DateTime> value) => _prefs.setString(
    _kWarningsGiven,
    jsonEncode({for (final e in value.entries) e.key: e.value.millisecondsSinceEpoch}),
  );

  /// Which effect rings nuclear detonation reports draw on the map.
  NuclearView get nuclearView => NuclearView.values.asNameMap()[_prefs.getString(_kNuclearView)] ?? NuclearView.human;
  set nuclearView(NuclearView value) {
    _prefs.setString(_kNuclearView, value.name);
    notifyListeners();
  }
}

/// The two ways to read a nuclear detonation's rings, or none.
enum NuclearView {
  human('Human impact'),
  buildings('Building damage'),
  hidden('Hide rings');

  const NuclearView(this.label);
  final String label;
}

/// How often to be told that newer maps are ready.
enum UpdateNoticeFrequency {
  everyUpdate('Every update', 'As soon as a newer map is ready.', null),
  daily('Daily summary', 'At most once a day, covering everything new.', Duration(days: 1)),
  weekly('Weekly summary', 'At most once a week, covering everything new.', Duration(days: 7)),
  never('Never', 'Newer maps still show in Maps and My maps.', null);

  const UpdateNoticeFrequency(this.label, this.description, this.minGap);
  final String label;
  final String description;

  /// The least time between two notifications; null when unlimited.
  final Duration? minGap;
}
