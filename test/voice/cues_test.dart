import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/voice/cues.dart';

void main() {
  test('every cue is a short sound of its own', () {
    final seen = <String>{};
    for (final cue in Cue.values) {
      final file = cueSound(cue), data = ByteData.sublistView(file);
      expect(String.fromCharCodes(file.take(4)), 'RIFF');
      expect(data.getUint32(40, Endian.little), file.length - 44);
      expect((file.length - 44) / 2 / cueRate, inInclusiveRange(0.2, 1.0), reason: '$cue');
      final samples = [for (var i = 44; i < file.length; i += 2) data.getInt16(i, Endian.little).abs()];
      // Loud enough to hear, never cut off, and no click at either end.
      expect(samples.reduce((a, b) => a > b ? a : b), inInclusiveRange(20000, 25000), reason: '$cue');
      expect([samples.first, samples.last], everyElement(lessThan(400)), reason: '$cue');
      expect(seen.add(file.join()), isTrue, reason: '$cue sounds like another');
    }
  });

  test('the button goes from voice to sounds to silence, and round again', () {
    expect(DriveSound.voice.next, DriveSound.tones);
    expect(DriveSound.tones.next, DriveSound.off);
    expect(DriveSound.off.next, DriveSound.voice);
  });
}
