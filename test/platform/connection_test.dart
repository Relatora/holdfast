import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/platform/connection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('holdfast/connection');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('the device says whether it has internet, and whether that is free', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'hasInternet');
    expect((await Connection.hasInternet(), await Connection.isFree()), (true, false));
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    expect(await Connection.hasInternet(), isFalse);
  });

  test('where nobody can say, there is internet, and it isn\'t free', () async {
    expect((await Connection.hasInternet(), await Connection.isFree()), (true, false));
    messenger.setMockMethodCallHandler(channel, (call) => throw PlatformException(code: 'no'));
    expect((await Connection.hasInternet(), await Connection.isFree()), (true, false));
  });
}
