import 'package:flutter/services.dart';

/// Whether what is downloaded now costs nobody anything.
///
/// Android looks for Wi-Fi or a cable that isn't metered: a phone's hotspot
/// says that it is (net/Connection.kt). Windows goes by what the connection
/// costs (runner/connection.cpp). Elsewhere it isn't known, and unknown is no.
abstract final class Connection {
  static const _channel = MethodChannel('holdfast/connection');

  static Future<bool> isFree() async {
    try {
      return await _channel.invokeMethod<bool>('isFree') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
