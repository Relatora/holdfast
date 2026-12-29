import 'dart:async';

import 'package:flutter/services.dart';

/// What the device is connected to: whether there is internet, and whether what
/// is downloaded now costs nobody anything.
///
/// Android looks for Wi-Fi or a cable that isn't metered: a phone's hotspot
/// says that it is (net/Connection.kt). Windows goes by what the connection
/// costs (runner/connection.cpp). Elsewhere it isn't known, and unknown is no.
abstract final class Connection {
  static const _channel = MethodChannel('holdfast/connection');

  static Future<bool> isFree() async => await _ask('isFree') ?? false;

  /// Whether there is internet, over Wi-Fi, a cable or a phone network. Where
  /// that can't be told, there is: most devices have it most of the time.
  static Future<bool> hasInternet() async => await _ask('hasInternet') ?? true;

  static Future<bool?> _ask(String question) async {
    try {
      return await _channel.invokeMethod<bool>(question).timeout(const Duration(seconds: 1));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
