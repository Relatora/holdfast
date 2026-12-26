import 'package:material_ui/material_ui.dart';

/// Explains what sharing how fast the road is means, and asks. True and false
/// are answers; null is having looked away, and can be asked again.
Future<bool?> askToShareSpeed(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    icon: const Icon(Icons.speed_rounded),
    title: const Text('Warn others of slow roads?'),
    content: const Text(
      'On trips by car, your phone tells the map server how fast each stretch of road went. When at least two '
      'people were slow there, everybody sees it on their way.\n\n'
      'It sends no name and no trip, and nothing about the first and last 500\u00a0m or around your stops. The server '
      'uses your internet address only to count people, doesn\'t keep it, and forgets the speeds after 15 minutes.\n\n'
      'You see slow roads either way, and can change this in Settings.',
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No thanks')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Share')),
    ],
  ),
);
