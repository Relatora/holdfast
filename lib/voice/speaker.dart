import 'package:flutter/services.dart';

import 'cues.dart';

/// Says things out loud, with the voice the device already has: Android's
/// text-to-speech and Windows' own. Neither needs a connection. Music goes
/// quieter meanwhile.
class Speaker {
  const Speaker();

  static const _channel = MethodChannel('holdfast/voice');

  /// Says [text], cutting off whatever was being said: directions are only
  /// worth hearing while they are true. With [after] it waits its turn
  /// instead. False when there is no voice here.
  Future<bool> say(String text, {bool after = false}) => _ask(after ? 'sayNext' : 'say', text);

  /// Plays a short sound in place of a sentence.
  Future<bool> play(Cue cue) => _ask('play', cueSound(cue));

  Future<void> stop() => _ask('stop');

  Future<bool> _ask(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<bool>(method, argument) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
