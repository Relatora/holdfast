import '../navigation/closing.dart';
import '../navigation/detour.dart';
import '../navigation/drive_controller.dart';
import '../platform/feel.dart';
import '../navigation/route_track.dart';
import 'cues.dart';
import 'drive_voice.dart';
import 'speaker.dart';

/// Follows a trip and says the directions out loud, on the phone and in the
/// car alike: both are the same trip.
class Announcer {
  Announcer({required this.drive, required this.destination, required this.sound, this.speaker = const Speaker()}) {
    drive.addListener(_follow);
  }

  final DriveController drive;
  final String Function() destination;

  /// Whether it speaks now, or how else it tells you.
  final DriveSound Function() sound;
  final Speaker speaker;

  DriveVoice? _voice;
  RouteTrack? _track;

  void _follow() {
    final track = drive.track, progress = drive.progress;
    if (track == null) {
      if (_track != null) speaker.stop();
      _track = null;
      _voice = null;
      return;
    }
    if (_voice == null) {
      _voice = DriveVoice(track, destination: destination());
    } else if (!identical(track, _track)) {
      _voice!.replan(track);
    }
    _track = track;
    if (progress == null) return;
    final told = _voice!.update(
      progress,
      pace: drive.pace,
      alert: drive.preview ? null : drive.alert,
      sign: drive.signAhead,
      rerouteFailed: drive.rerouteFailed,
    );
    // It keeps up while muted, so that it doesn't start with old news.
    if (told == null) return;
    // Felt at each turn, muted or not.
    if (told.atTurn && !drive.preview) Feel.firm();
    _tell(told);
  }

  /// A way round something is offered.
  void offer(Detour detour) {
    final told = _voice?.offer(detour.hazard, detour.aheadMeters, detour.cost);
    if (told == null) return;
    Feel.warn();
    _tell(told);
  }

  /// Where the trip goes will be closed.
  void closed(ClosedPlace closed, String Function(DateTime) clock) {
    Feel.warn();
    _tell(Told('${closed.title}. ${closed.detail(now: DateTime.now(), clock: clock)}', Cue.hazard));
  }

  void _tell(Told told) {
    final Told(:words, :cue) = told;
    switch (sound()) {
      case DriveSound.voice when words != null:
        speaker.say(words, after: told.after);
      case DriveSound.voice || DriveSound.tones:
        if (cue != null) speaker.play(cue);
      case DriveSound.off:
    }
  }

  /// The way of telling has just been chosen: here is what it sounds like.
  void sample() {
    switch (sound()) {
      case DriveSound.voice:
        speaker.say('Spoken directions.');
      case DriveSound.tones:
        speaker
          ..stop()
          ..play(Cue.route);
      case DriveSound.off:
        speaker.stop();
    }
  }

  void dispose() {
    drive.removeListener(_follow);
    if (_track != null) speaker.stop();
  }
}
