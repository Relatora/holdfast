/// Checks the Windows voice inside the real app binary. Run on a Windows PC:
///
///     flutter test integration_test/windows_voice_test.dart -d windows
///
/// It stops the voice again at once, so there is next to nothing to hear.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/voice/speaker.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows says the directions', (tester) async {
    if (defaultTargetPlatform != TargetPlatform.windows) return;
    const speaker = Speaker();
    // False when the channel is missing or the PC has no voice.
    expect(await speaker.say('In 300 metres, turn left.'), isTrue);
    await speaker.stop();
  });
}
