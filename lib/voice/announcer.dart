import '../navigation/drive_controller.dart';
import '../platform/feel.dart';
import '../navigation/route_track.dart';
import 'drive_voice.dart';
import 'speaker.dart';

/// Follows a trip and says the directions out loud, on the phone and in the
/// car alike: both are the same trip.
class Announcer {
  Announcer({required this.drive, required this.destination, required this.on, this.speaker = const Speaker()}) {
    drive.addListener(_follow);
  }

  final DriveController drive;
  final String Function() destination;

  /// Whether it may speak now.
  final bool Function() on;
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
    final words = _voice!.update(
      progress,
      pace: drive.pace,
      alert: drive.preview ? null : drive.alert,
      rerouteFailed: drive.rerouteFailed,
    );
    // Felt at each turn, muted or not.
    if (words != null && _voice!.atTurn && !drive.preview) Feel.firm();
    // It keeps up while muted, so that it doesn't start with old news.
    if (words != null && on()) speaker.say(words);
  }

  /// Muted halfway through a sentence.
  void hush() => speaker.stop();

  void dispose() {
    drive.removeListener(_follow);
    if (_track != null) speaker.stop();
  }
}
