/// The people whose reports aren't shown here, and letting them back in.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard_repository.dart';
import '../platform/feel.dart';

class BlockedPeopleScreen extends StatelessWidget {
  const BlockedPeopleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<HazardRepository>();
    final people = repo.blockedPeople;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked people')),
      body: SafeArea(
        child: people.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'You haven\'t blocked anybody. To do it, open one of their reports.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'Their reports aren\'t on your map, nor in your warnings and directions. '
                      'People have no names here, so this is what you blocked each of them over.',
                    ),
                  ),
                  for (final person in people)
                    ListTile(
                      leading: const Icon(Icons.person_off_rounded),
                      title: Text(person.about),
                      subtitle: Text('Blocked on ${dates.formatMediumDate(person.since.toLocal())}'),
                      trailing: OutlinedButton(
                        onPressed: () {
                          Feel.tap();
                          repo.unblock(person.id);
                        },
                        child: const Text('Unblock'),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
