/// Taking back a report of your own, wherever the button for it is.
library;

import 'package:material_ui/material_ui.dart';

import 'hazard.dart';
import 'hazard_repository.dart';

/// Takes [hazard] off everybody's map, with a few seconds to change your mind.
///
/// [messenger] is found before a page closes: Undo outlives it. [justNow] is
/// for a report made a moment ago, which goes alone.
void takeBackReport(
  ScaffoldMessengerState messenger,
  HazardRepository repo,
  Hazard hazard, {
  bool justNow = false,
}) {
  repo.takeBack(hazard.id, doubles: !justNow);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('${hazard.type.label} report taken back'),
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => repo.putBack(hazard.id)),
      ),
    );
}
