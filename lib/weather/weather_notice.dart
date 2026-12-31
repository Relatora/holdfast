import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard_details.dart' show sentenceCase;
import '../notify/notifications.dart';
import 'weather_alert.dart';
import 'weather_service.dart';

/// Tells about a dangerous warning that just came in for [me], once for each
/// alert. In front, the panel already says so; otherwise the system does.
///
/// Android puts an app nobody is looking at to sleep, so on a phone this is
/// for the one time Holdfast works on with the screen off: guidance.
///
/// [explain] is called in front, for a warning that leaves time for it: the
/// moment at which asking to send notifications makes sense.
void tellAboutWeather({
  required WeatherAlerts weather,
  required LatLng me,
  required Notifications notifications,
  required AppLifecycleState? state,
  required DateTime now,
  required String Function(DateTime) clock,
  required VoidCallback explain,
}) {
  final news = weather.takeNews(me);
  if (news == null) return;
  if (state == null || state == AppLifecycleState.resumed) {
    if (news.level != AlertLevel.act) explain();
    return;
  }
  final advice = firstSentences(news.advice.isNotEmpty ? news.advice : news.text);
  notifications.show(
    news.nuclear ? NoticeKind.nuclear : NoticeKind.weather,
    title: '${news.name} where you are',
    body: '${sentenceCase(alertHours(news, now, clock))}. $advice'.trim(),
  );
}
