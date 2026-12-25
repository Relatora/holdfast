/// Short sounds in place of sentences, for a quieter drive.
///
/// Worked out here rather than recorded: they are a few notes each, and this
/// way they sound the same on every device and take no space. Which one it is
/// can be told by its shape alone. Left goes down and right goes up, a stop
/// sign knocks twice, a railway crossing rings like its bell.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// What a sound stands for.
enum Cue {
  /// The next turn is coming up, or is here.
  left,
  right,
  straight,
  back,
  stopSign,
  railway,
  light,
  hazard,

  /// Off the route, and back on one.
  lost,
  route,

  /// At a stop on the way, or the end.
  arrived,
}

/// How directions are given out loud.
enum DriveSound {
  voice('Spoken directions'),
  tones('Short sounds'),
  off('No sound');

  const DriveSound(this.label);
  final String label;

  /// The one a press of the button goes to.
  DriveSound get next => values[(index + 1) % values.length];
}

/// A note: how high (hertz), when it starts and how long it rings (seconds).
typedef _Note = (double, double, double);

const _d5 = 587.33, _g5 = 783.99, _a5 = 880.0, _b5 = 987.77, _d6 = 1174.66;

List<_Note> _notesOf(Cue cue) => switch (cue) {
  Cue.left => const [(_b5, 0, 0.16), (_d5, 0.13, 0.32)],
  Cue.right => const [(_d5, 0, 0.16), (_b5, 0.13, 0.32)],
  Cue.straight => const [(_g5, 0, 0.32)],
  Cue.back => const [(_b5, 0, 0.14), (_d5, 0.12, 0.14), (_b5, 0.24, 0.3)],
  Cue.stopSign => const [(_d5 / 2, 0, 0.14), (_d5 / 2, 0.18, 0.26)],
  Cue.railway => const [(_a5, 0, 0.18), (_g5, 0.16, 0.18), (_a5, 0.32, 0.18), (_g5, 0.48, 0.30)],
  Cue.light => const [(_a5, 0, 0.08), (_d6, 0.07, 0.3)],
  Cue.hazard => const [(_d6, 0, 0.09), (_d6, 0.12, 0.09), (_d6, 0.24, 0.22)],
  Cue.lost => const [(_g5, 0, 0.2), (_d5, 0.16, 0.2), (_d5 / 2, 0.32, 0.4)],
  Cue.route => const [(_d5, 0, 0.18), (_g5, 0.14, 0.32)],
  Cue.arrived => const [(_d5, 0, 0.2), (_g5, 0.14, 0.2), (_b5, 0.28, 0.2), (_d6, 0.42, 0.5)],
};

const cueRate = 22050;

final _made = <Cue, Uint8List>{};

/// [cue] as a WAV file: 16 bits, one channel, less than a second.
Uint8List cueSound(Cue cue) => _made[cue] ??= _wav(_notesOf(cue));

Uint8List _wav(List<_Note> notes) {
  final seconds = notes.map((n) => n.$2 + n.$3).reduce(math.max);
  final sound = Float64List((seconds * cueRate).ceil());
  for (final (pitch, at, length) in notes) {
    final first = (at * cueRate).round(), count = (length * cueRate).round();
    for (var i = 0; i < count && first + i < sound.length; i++) {
      final t = i / cueRate;
      // Struck, not blown: in at once, though not so fast that it clicks, and
      // fading out until nothing is left at the end.
      final swell = math.min(1.0, t / 0.006), fade = math.exp(-4 * t / length) * (1 - i / count);
      final turn = 2 * math.pi * pitch * t;
      sound[first + i] += (math.sin(turn) + 0.3 * math.sin(2 * turn) + 0.1 * math.sin(3 * turn)) * swell * fade;
    }
  }
  final loudest = sound.fold(0.0, (most, s) => math.max(most, s.abs()));
  final file = ByteData(44 + sound.length * 2);
  void text(int at, String four) {
    for (var i = 0; i < 4; i++) {
      file.setUint8(at + i, four.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  file.setUint32(4, 36 + sound.length * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  file
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // Plain samples.
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, cueRate, Endian.little)
    ..setUint32(28, cueRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  file.setUint32(40, sound.length * 2, Endian.little);
  for (final (i, s) in sound.indexed) {
    file.setInt16(44 + i * 2, (s / loudest * 0.7 * 32767).round(), Endian.little);
  }
  return file.buffer.asUint8List();
}
