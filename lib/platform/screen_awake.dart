import 'package:flutter/services.dart';

/// Keeps the display on while turn-by-turn guidance runs, as a phone in a
/// car mount should. Android sets the window's keep-screen-on flag
/// (MainActivity.kt); Windows asks the system to keep the display awake
/// (flutter_window.cpp). Elsewhere it quietly does nothing.
abstract final class ScreenAwake {
  static const _channel = MethodChannel('holdfast/screen');

  static Future<void> keepOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepOn', on);
    } on MissingPluginException {
      // No native side on this platform (web, tests).
    } on PlatformException {
      // Not worth interrupting guidance over.
    }
  }
}
