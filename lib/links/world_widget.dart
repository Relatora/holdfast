/// The widgets on Android's home screen: World watch
/// (android/.../world/WorldWatch.kt), and the buttons of Quick report and
/// Nearest help (android/.../home/Shortcuts.kt).
///
/// They work while the app isn't running, so the app leaves them what they
/// need: the settings that count for them, and every new picture of the
/// world. The other way round, a tap on something there opens it here.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../hazards/hazard.dart' show HazardType;
import '../placement/place_flow.dart' show reportKinds;
import '../pois/poi.dart' show PoiCategory;
import '../settings/app_settings.dart';

const _channel = MethodChannel('holdfast/world');

/// An event tapped on the home screen, and the picture it was in.
typedef TappedEvent = ({String id, String kind, String? picture});

/// The widgets there are, by the names Android knows them by.
enum HomeWidget { world, report, nearest }

/// A button pressed on the home screen: a kind of hazard to report, or of
/// place to find.
typedef PressedButton = ({HazardType? report, PoiCategory? nearest});

/// What Nearest help offers, the most urgent first. It says no distances: it
/// can't know where you are.
const helpKinds = [
  PoiCategory.medical,
  PoiCategory.water,
  PoiCategory.shelter,
  PoiCategory.grocery,
  PoiCategory.fuel,
  PoiCategory.hardware,
  PoiCategory.bigbox,
  PoiCategory.airport,
  PoiCategory.lodging,
];

class WorldWidget {
  WorldWidget(this.settings) {
    if (!supported) return;
    settings.addListener(_tell);
    _tell();
  }

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final AppSettings settings;
  String? _told;

  void _tell() {
    final now = <String, Object>{
      'online': !settings.offlineMode,
      'calm': settings.batterySaver,
      'look': settings.themeMode.name,
      'without': [...settings.watchHidden]..sort(),
      'order': settings.watchOrder,
      // As many as the largest widget has room for.
      'report': [
        for (final kind in reportKinds(driving: false, order: settings.reportOrder).take(16)) '${kind.type.name}=${kind.short}',
      ],
      'nearest': [for (final kind in helpKinds) '${kind.id}=${kind.shortLabel}'],
    };
    // Most settings have nothing to do with it.
    if ('$now' == _told) return;
    _told = '$now';
    unawaited(_ask<void>('settings', now));
  }

  /// The server's answer, as it came.
  static void picture(String body) {
    if (supported) unawaited(_ask<void>('picture', body));
  }

  /// Whether the phone's launcher takes a widget from an app.
  static Future<bool> canAdd() async => supported && (await _ask<bool>('canAdd') ?? false);

  /// Android asks the person first, and shows where it will be.
  static Future<bool> add([HomeWidget widget = HomeWidget.world]) async => await _ask<bool>('add', widget.name) ?? false;

  /// Asked for whenever the app comes up; null when no event was tapped.
  static Future<TappedEvent?> take() async {
    if (!supported) return null;
    return switch (await _ask<Map<Object?, Object?>>('take')) {
      {'id': final String id, 'kind': final String kind, 'picture': final String? picture} =>
        (id: id, kind: kind, picture: picture),
      _ => null,
    };
  }

  /// Like [take], for a button. Null when none was pressed.
  static Future<PressedButton?> pressed() async {
    if (!supported) return null;
    return switch (await _ask<Map<Object?, Object?>>('pressed')) {
      {'what': 'report', 'kind': final String kind} => (report: HazardType.values.asNameMap()[kind], nearest: null),
      {'what': 'nearest', 'kind': final String kind} => (report: null, nearest: PoiCategory.tryParse(kind)),
      _ => null,
    };
  }

  static Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null; // The car started the app, and there is no window.
    } on PlatformException catch (error) {
      debugPrint('Home screen: $error');
      return null;
    }
  }
}
