/// Times on a report, in the device's own zone.
library;

/// "Wed 09:00" within the coming week, "Wed 3 Dec 09:00" otherwise; local time.
String formatPlanned(DateTime at) {
  final local = at.toLocal();
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final soon = local.difference(DateTime.now()).abs() < const Duration(days: 6);
  final day = days[local.weekday - 1];
  return soon ? '$day ${formatClock(local)}' : '$day ${local.day} ${months[local.month - 1]} ${formatClock(local)}';
}

/// "10:05 to 13:40", with the days when they differ: "Mon 22:10 to Wed 13:40".
String formatSpan(DateTime from, DateTime to) {
  final a = from.toLocal(), b = to.toLocal();
  final sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
  return sameDay ? '${formatClock(a)} to ${formatClock(b)}' : '${formatPlanned(a)} to ${formatPlanned(b)}';
}

/// "09:00", local time.
String formatClock(DateTime at) {
  final local = at.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
