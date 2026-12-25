import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'saved_places.dart';

/// Gives the place at [at] a name to find it by. Returns it once saved, or
/// null when it was called off.
Future<SavedPlace?> showSavePlaceSheet(BuildContext context, LatLng at, {String name = '', String address = ''}) =>
    showModalBottomSheet<SavedPlace>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _SavePlaceSheet(at: at, name: name, address: address),
    );

class _SavePlaceSheet extends StatefulWidget {
  const _SavePlaceSheet({required this.at, required this.name, required this.address});
  final LatLng at;
  final String name, address;

  @override
  State<_SavePlaceSheet> createState() => _SavePlaceSheetState();
}

class _SavePlaceSheetState extends State<_SavePlaceSheet> {
  late final _name = TextEditingController(text: widget.name);
  late final SavedPlaces _places = context.read<SavedPlaces>();
  late PlaceKind _kind = _places.home == null
      ? PlaceKind.home
      : _places.work == null
      ? PlaceKind.work
      : PlaceKind.other;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _kind == PlaceKind.other ? _name.text.trim() : _kind.label;
    if (name.isEmpty) return;
    final place = SavedPlace(kind: _kind, name: name, at: widget.at, address: widget.address);
    _places.save(place);
    Navigator.pop(context, place);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final before = switch (_kind) {
      PlaceKind.home => _places.home,
      PlaceKind.work => _places.work,
      PlaceKind.other => null,
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Remember this place', style: theme.textTheme.titleLarge),
            if (widget.address.isNotEmpty) Text(widget.address, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final kind in PlaceKind.values)
                  ChoiceChip(
                    avatar: Icon(kind.icon, size: 18),
                    label: Text(kind == PlaceKind.other ? 'Another name' : kind.label),
                    selected: _kind == kind,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _kind = kind),
                  ),
              ],
            ),
            if (_kind == PlaceKind.other)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: TextField(
                  controller: _name,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Name', hintText: "Sam's house"),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _save(),
                ),
              )
            else if (before != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  'Replaces the ${_kind.label.toLowerCase()} you have now'
                  '${before.address.isEmpty ? '.' : ': ${before.address}.'}',
                ),
              ),
            const SizedBox(height: 14),
            Text('It stays on this device, and works with no connection.', style: theme.textTheme.bodySmall),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _kind == PlaceKind.other && _name.text.trim().isEmpty ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
