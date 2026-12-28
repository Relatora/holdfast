/// The foot of somebody else's report: saying what is wrong with it, and not
/// seeing that person's reports any more.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard_repository.dart';
import '../platform/feel.dart';
import 'complaints.dart';

class ProblemButtons extends StatelessWidget {
  const ProblemButtons({super.key, required this.subject});

  final ComplaintSubject subject;

  Future<void> _complain(BuildContext context) async {
    Feel.tap();
    final messenger = ScaffoldMessenger.of(context);
    final sheet = Navigator.of(context);
    final complaints = context.read<Complaints>();
    final repo = context.read<HazardRepository>();
    final said = await showModalBottomSheet<_Said>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _ComplaintSheet(),
    );
    if (said == null) return;
    // The report's own page is behind it, and closes too: there is nothing
    // left to do there, and the message below it couldn't be read.
    sheet.pop();
    if (said.block) await repo.block(subject.person, about: subject.kind);
    // It is saved first, so there is no need to wait out a bad connection
    // before saying so.
    final state = await complaints
        .file(subject, said.reason, note: said.note)
        .timeout(const Duration(seconds: 1), onTimeout: () => ComplaintState.waiting);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '${switch (state) {
              ComplaintState.sent => 'Thank you, it was sent.',
              ComplaintState.waiting => 'Thank you. It goes out when the server can be reached.',
              ComplaintState.refused => 'The server couldn\'t take it. Please tell us on GitHub instead.',
            }} '
            '${said.block ? 'You won\'t see this person\'s reports.' : 'The report stays on the map: a complaint takes nothing off it by itself.'}',
          ),
        ),
      );
  }

  Future<void> _block(BuildContext context) async {
    Feel.tap();
    final messenger = ScaffoldMessenger.of(context);
    final sheet = Navigator.of(context);
    final repo = context.read<HazardRepository>();
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Block this person?'),
        content: const Text(
          'Their reports disappear from your map, and from your warnings and directions, also when one is true. '
          'What others report stays. They aren\'t told, and you can undo it in Settings.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Block')),
        ],
      ),
    );
    if (sure != true) return;
    sheet.pop();
    await repo.block(subject.person, about: subject.kind);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Blocked. You won\'t see this person\'s reports.'),
          persist: false,
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Undo', onPressed: () => repo.unblock(subject.person)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Wrap(
      spacing: 8,
      children: [
        if (context.read<Complaints?>() != null)
          TextButton.icon(
            onPressed: () => _complain(context),
            icon: const Icon(Icons.outlined_flag_rounded),
            label: const Text('Report a problem'),
          ),
        TextButton.icon(
          onPressed: () => _block(context),
          icon: const Icon(Icons.block_rounded),
          label: const Text('Block this person'),
        ),
      ],
    ),
  );
}

typedef _Said = ({ComplaintReason reason, String note, bool block});

class _ComplaintSheet extends StatefulWidget {
  const _ComplaintSheet();

  @override
  State<_ComplaintSheet> createState() => _ComplaintSheetState();
}

class _ComplaintSheetState extends State<_ComplaintSheet> {
  final _note = TextEditingController();
  ComplaintReason? _reason;
  bool _block = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// "Something else" says nothing without words.
  bool get _ready => _reason != null && (_reason != ComplaintReason.other || _note.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // Above the keyboard.
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What is wrong with it?', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  const Text(
                    'This goes to whoever runs Holdfast, and nobody else sees it. '
                    'If the hazard is simply over, "It\'s gone" on the report works at once.',
                  ),
                  const SizedBox(height: 8),
                  RadioGroup<ComplaintReason>(
                    groupValue: _reason,
                    onChanged: (reason) => setState(() => _reason = reason),
                    child: Column(
                      children: [
                        for (final reason in ComplaintReason.values)
                          RadioListTile(
                            contentPadding: EdgeInsets.zero,
                            value: reason,
                            title: Text(reason.label),
                            subtitle: Text(reason.about),
                          ),
                      ],
                    ),
                  ),
                  TextField(
                    controller: _note,
                    maxLength: Complaints.maxNote,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: _reason == ComplaintReason.other ? 'What is it?' : 'Anything to add? (optional)',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Block this person too'),
                    subtitle: const Text('You won\'t see any of their reports, also true ones.'),
                    value: _block,
                    onChanged: (value) => setState(() => _block = value),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Outside what scrolls, so that it is in sight on a small phone.
          FilledButton(
            onPressed: _ready ? () => Navigator.pop(context, (reason: _reason!, note: _note.text, block: _block)) : null,
            child: const Text('Send'),
          ),
        ],
      ),
    );
  }
}
