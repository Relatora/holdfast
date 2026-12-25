import 'package:flutter/services.dart';

import 'geo_link.dart';

/// The place another app opened Holdfast with (MainActivity.kt keeps it).
/// Asked for whenever the app comes up; null when it came up by itself, and
/// on systems without such links.
Future<GeoLink?> takeGeoLink([MethodChannel channel = const MethodChannel('holdfast/links')]) async {
  try {
    final link = await channel.invokeMethod<String>('take');
    return link == null ? null : GeoLink.parse(link);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
