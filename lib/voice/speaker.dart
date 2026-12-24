import 'package:flutter/services.dart';

/// Says things out loud, with the voice the device already has: Android's
/// text-to-speech and Windows' own. Neither needs a connection.
class Speaker {
  const Speaker();

  static const _channel = MethodChannel('holdfast/voice');

  /// Says [text], cutting off whatever was being said: directions are only
  /// worth hearing while they are true. Music goes quieter meanwhile. False
  /// when there is no voice here.
  Future<bool> say(String text) async {
    try {
      return await _channel.invokeMethod<bool>('say', text) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
