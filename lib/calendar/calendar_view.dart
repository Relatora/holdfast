/// Appointments in the search, and the settings about them.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../notify/notifications.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../platform/feel.dart';
import '../routing/router.dart' show TravelMode;
import 'calendar_trips.dart';

/// "2:30 PM", or "Tomorrow, 9:00 AM".
String _when(BuildContext context, DateTime time) {
  final now = DateTime.now();
  final days = DateTime.utc(time.year, time.month, time.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  // A day and a half ahead can be the day after tomorrow.
  final day = switch (days) {
    0 => '',
    1 => 'Tomorrow, ',
    _ => '${const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][time.weekday - 1]}, ',
  };
  return '$day${formatClock(context, time)}';
}

/// "2:30 PM · 25 min by car, leave by 2:05 PM".
String _wayThere(BuildContext context, AppointmentTrip trip) {
  final when = _when(context, trip.appointment.begin);
  if (trip.to == null) return '$when · No map here is sure where “${trip.appointment.place}” is';
  if (trip.isThere) return '$when · Right by ${trip.from}';
  if (trip.from.isEmpty) return '$when · Set Home in the search to know when to leave';
  if (trip.leave == null) return '$when · No way there is known from ${trip.from}';
  final how = trip.by == TravelMode.walk ? 'on foot' : 'by car';
  return '$when · ${(trip.travel!.inSeconds / 60).ceil()} min $how, leave by ${formatClock(context, trip.leave!)}';
}

/// The next appointments that Holdfast knows the way to, above the search's
/// saved places. Nothing at all when there are none.
class NextAppointments extends StatelessWidget {
  const NextAppointments({super.key, required this.calendar, required this.onOpen});

  final CalendarTrips calendar;
  final ValueChanged<AppointmentTrip> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calendar,
    builder: (context, _) {
      final now = DateTime.now();
      final next = [
        for (final trip in calendar.trips)
          if (trip.to != null && trip.appointment.begin.isAfter(now)) trip,
      ].take(2);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final trip in next)
            ListTile(
              leading: const Icon(Icons.event_rounded),
              title: Text(trip.appointment.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_wayThere(context, trip)),
              onTap: () => onOpen(trip),
            ),
        ],
      );
    },
  );
}

/// The switch, and once it is on what it found.
class CalendarSettings extends StatelessWidget {
  const CalendarSettings({super.key, required this.calendar});

  final CalendarTrips calendar;

  Future<void> _switch(BuildContext context, bool on) async {
    final bar = ScaffoldMessenger.of(context)..clearSnackBars(); // It was about the last try.
    if (!on) return calendar.turnOff();
    final notices = context.read<Notifications>();
    void say(String text) => bar
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 10),
          content: Text(text),
          action: SnackBarAction(label: 'Open', onPressed: calendar.openSettings),
        ),
      );
    if (!await calendar.turnOn()) {
      return say('Holdfast may not read your calendar. Allow it in Android’s settings, under Permissions.');
    }
    if (!await notices.requestPermission()) {
      say('Notifications are off, so no reminder can show. Allow them in Android’s settings.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calendar,
    builder: (context, _) {
      final trips = calendar.trips;
      return Column(
        children: [
          FeltSwitchTile(
            secondary: const Icon(Icons.event_rounded),
            title: const Text('Tell me when to leave'),
            subtitle: const Text(
              'For appointments in your calendar that have an address: 15 minutes before it is time to go. '
              'Your calendar is only read on this phone.',
            ),
            value: calendar.on,
            onChanged: (on) => _switch(context, on),
          ),
          if (calendar.on) ...[
            if (!calendar.exact)
              ListTile(
                leading: const Icon(Icons.alarm_rounded),
                title: const Text('Allow exact reminders'),
                subtitle: const Text(
                  'Android may give them at another time than planned, and late while the phone lies still.',
                ),
                trailing: const Icon(Icons.open_in_new_rounded),
                onTap: calendar.allowExact,
              ),
            FeltSwitchTile(
              secondary: const Icon(Icons.travel_explore_rounded),
              title: const Text('Look up places online'),
              subtitle: const Text(
                'Only for those that none of your maps has. The address is sent to Photon, a free address search, '
                'with where you are to about a kilometre.',
              ),
              value: calendar.online,
              onChanged: calendar.setOnline,
            ),
            if (calendar.looking)
              const ListTile(leading: Icon(Icons.hourglass_empty_rounded), title: Text('Looking at your calendar…'))
            else if (trips.isEmpty)
              const ListTile(
                leading: Icon(Icons.event_available_rounded),
                title: Text('Nothing with an address in the next day and a half'),
              )
            else
              for (final trip in trips.take(6))
                ListTile(
                  leading: Icon(trip.to == null ? Icons.wrong_location_outlined : Icons.place_rounded),
                  title: Text(trip.appointment.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_wayThere(context, trip)),
                ),
            const ListTile(
              dense: true,
              subtitle: Text(
                'The way is counted from where you last opened Holdfast, or from Home if that was more than 12 hours '
                'ago. Traffic isn’t counted: no map on this phone knows it.',
              ),
            ),
          ],
        ],
      );
    },
  );
}
