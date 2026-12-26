/// World watch, the widget on Android's home screen
/// (android/.../world/WorldWatch.kt).
///
/// It works while the app isn't running, so the app leaves it what it needs:
/// the settings that count for it, and every new picture of the world. The
/// other way round, a tap on an event there opens it here.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';

const _channel = MethodChannel('holdfast/world');

/// An event tapped on the home screen, and the picture it was in.
typedef TappedEvent = ({String id, String kind, String? picture});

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
  static Future<bool> add() async => await _ask<bool>('add') ?? false;

  /// Asked for whenever the app comes up; null when no event was tapped.
  static Future<TappedEvent?> take() async {
    if (!supported) return null;
    return switch (await _ask<Map<Object?, Object?>>('take')) {
      {'id': final String id, 'kind': final String kind, 'picture': final String? picture} =>
        (id: id, kind: kind, picture: picture),
      _ => null,
    };
  }

  static Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null; // The car started the app, and there is no window.
    } on PlatformException catch (error) {
      debugPrint('World watch: $error');
      return null;
    }
  }
}
