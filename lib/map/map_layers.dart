import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/feel.dart';
import '../settings/app_settings.dart';

/// What can be left off the map, to see what is under it. The hazards
/// themselves can't: a map that hides a fire is a trap.
enum MapLayer {
  places('Places', 'Shops, water, medical help and the rest', Icons.place_rounded),
  parking(
    'All parking',
    'Every parking lot, once you are close. Those near where you go show by themselves',
    Icons.local_parking_rounded,
    atFirst: false,
  ),
  reach('How far hazards reach', 'Clouds, rings and waves, with the times they arrive', Icons.blur_on_rounded),
  alertAreas('Official alert areas', 'Outlines of where an alert is in force', Icons.thunderstorm_rounded),
  readings('Readings', 'Soil and radiation measurements people took', Icons.science_rounded),
  savedAreas('Edges of your maps', 'Where the maps on this device end', Icons.crop_free_rounded),
  terrain(
    'Hills and height lines',
    'Shaded slopes, and lines with their metres above the sea',
    Icons.terrain_rounded,
    atFirst: false,
  );

  const MapLayer(this.label, this.description, this.icon, {this.atFirst = true});
  final String label, description;
  final IconData icon;

  /// Whether it shows until you say otherwise. Hills don't: in a city they
  /// are one more thing to look past.
  final bool atFirst;
}

/// Where the layers sheet leads.
enum LayersChoice { myMaps, getMaps }

/// The sheet behind the Layers button: what the map shows, and which maps
/// it is drawn from. The switches work at once, on the map behind.
Future<LayersChoice?> showLayersSheet(BuildContext context, {required String mapStatus}) =>
    showModalBottomSheet<LayersChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.black26,
      builder: (context) => _LayersSheet(mapStatus: mapStatus),
    );

class _LayersSheet extends StatelessWidget {
  const _LayersSheet({required this.mapStatus});
  final String mapStatus;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Text('On the map', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final layer in MapLayer.values)
              FeltSwitchTile(
                secondary: Icon(layer.icon),
                title: Text(layer.label),
                subtitle: Text(layer.description),
                value: settings.showsLayer(layer),
                onChanged: (on) => settings.showLayer(layer, on),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.map_rounded),
              title: const Text('My maps'),
              subtitle: Text(mapStatus),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(context, LayersChoice.myMaps),
            ),
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Get and update maps'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(context, LayersChoice.getMaps),
            ),
          ],
        ),
      ),
    );
  }
}
