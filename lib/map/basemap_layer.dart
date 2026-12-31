import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';

import '../theme/app_theme_mode.dart';
import 'basemap_style.dart';
import 'drawn_tiles.dart';
import 'map_files.dart';
import 'map_names_layer.dart';
import 'map_palette.dart';
import 'open_maps.dart';
import 'resilient_tile_provider.dart';

/// Lets go of a tile's picture as soon as the tile layer does.
///
/// A drawn tile is a picture of 1 MB in graphics memory. Flutter keeps the
/// last 100 MB of pictures after they leave the screen, to show them again
/// without loading. The vector tile package gives every tile a new identity,
/// even one seen a second ago, so none of them is ever found again: they
/// only fill memory, and Android closes big apps in the background first.
/// The tile layer still holds the tiles around the screen, so moving back a
/// little is as quick as before. The app shows no other pictures this way.
void freeTilesOffTheMap() => PaintingBinding.instance.imageCache.maximumSizeBytes = 0;

/// The vector basemap, styled to match the app theme: every downloaded map
/// ([local], the one on screen first) and, online, the streamed planet build
/// ([remote]) for everywhere they don't cover. See [LayeredTileArchive].
///
/// Opening an archive reads its header and directory, so it's done once per
/// set of sources and cached; switching themes only swaps the style. Reads go
/// through [ResilientTileProvider], which recovers if an archive's cache is
/// poisoned by a failed read.
class BasemapLayer extends StatefulWidget {
  const BasemapLayer({
    super.key,
    required this.local,
    this.remote,
    this.revision,
    required this.mode,
    @visibleForTesting this.open = openMaps,
  });

  /// How often a map with tiles missing for lack of a connection tries for
  /// them again.
  static const askAgainEvery = Duration(seconds: 30);

  /// The closest the map can zoom. Shared with `MapOptions.maxZoom` so the
  /// basemap is drawn at every zoom the camera can reach (see [build]).
  static const maxMapZoom = 19.0;

  final MapFiles local;

  /// The streamed planet build, or null offline.
  final String? remote;

  /// Changes when a file in [local] has been replaced by a newer build.
  /// The open archives have the old files' directories cached, so the layer
  /// opens them afresh.
  final String? revision;

  /// Already resolved (never [AppThemeMode.system]).
  final AppThemeMode mode;

  final Future<TileArchive> Function(MapFiles files, {String? remote}) open;

  @override
  State<BasemapLayer> createState() => _BasemapLayerState();
}

class _BasemapLayerState extends State<BasemapLayer> {
  late Future<ResilientTileProvider> _provider = _open();
  DrawnTiles? _drawn;

  /// How many times tiles that had failed could be had again.
  int _recoveries = 0;
  Timer? _askAgain;

  Future<ResilientTileProvider> _open() async {
    final local = widget.local, remote = widget.remote, open = widget.open;
    final provider = await ResilientTileProvider.open(() => open(local, remote: remote));
    _kickUntilFirstRequest(provider);
    return provider;
  }

  @override
  void initState() {
    super.initState();
    _askAgain = Timer.periodic(BasemapLayer.askAgainEvery, (_) => _recover());
  }

  @override
  void dispose() {
    _askAgain?.cancel();
    _drawn?.clear();
    super.dispose();
  }

  /// The layer never asks twice for a tile that is in view, so one that
  /// failed when the connection dropped would stay out until it is moved
  /// away and back. When the map can be read again, the layer starts over;
  /// what it has drawn comes from its store.
  Future<void> _recover() async {
    final asked = _provider;
    final provider = await asked;
    if (!provider.owesTiles || !await provider.recovered()) return;
    if (!mounted || asked != _provider) return;
    setState(() => _recoveries++);
    _kickUntilFirstRequest(provider, since: provider.requestCount);
  }

  /// Works around a start-up race in the tile layer.
  ///
  /// The vector tile layer's own initial load never reaches the provider;
  /// only camera events after the layer has subscribed to them do. When
  /// nothing moves the camera after that moment (a cold start with the
  /// region already chosen), the map stays blank until someone pans. One
  /// nudge right after the layer appears usually works, but it can land
  /// before the layer subscribes. So: pan one pixel and back every 300 ms
  /// until the provider has received its first tile request, for up to 30
  /// seconds (a debug build cold-starting on an emulator was still not
  /// subscribed after the 6 s this used to allow). Each nudge is invisible,
  /// and the loop stops as soon as tiles flow.
  void _kickUntilFirstRequest(ResilientTileProvider provider, {int attempt = 0, int since = 0}) {
    Future<void>.delayed(Duration(milliseconds: attempt == 0 ? 0 : 300), () {
      if (!mounted || provider.requestCount > since || attempt >= 100) return;
      final controller = MapController.maybeOf(context);
      if (controller != null) {
        // The controller's camera, not the one from the last build: a map
        // that was moved since then would jump back to where it was.
        final camera = controller.camera, center = camera.center;
        final shifted = camera.unprojectAtZoom(camera.projectAtZoom(center) + const Offset(1, 0));
        controller.move(shifted, camera.zoom);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final now = controller.camera;
          // Moved in the meantime, that is where it is wanted.
          if (now.center == shifted && now.zoom == camera.zoom) controller.move(center, camera.zoom);
        });
      }
      _kickUntilFirstRequest(provider, attempt: attempt + 1, since: since);
    });
  }

  @override
  void didUpdateWidget(BasemapLayer old) {
    super.didUpdateWidget(old);
    if (old.local != widget.local || old.remote != widget.remote || old.revision != widget.revision) {
      _provider = _open();
    }
  }

  /// The provider [_drawn] holds the tiles of.
  ResilientTileProvider? _drawnBy;

  DrawnTiles _drawnFrom(ResilientTileProvider provider) {
    if (!identical(provider, _drawnBy) || _drawn == null) {
      _drawn?.clear();
      _drawn = DrawnTiles();
      _drawnBy = provider;
    }
    return _drawn!;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ResilientTileProvider>(
      future: _provider,
      builder: (context, snapshot) {
        final provider = snapshot.data;
        if (provider == null) return const SizedBox.shrink();
        final ground = VectorTileLayer(
          // The layer keeps its tile providers and rendered tiles for its
          // whole life, so a new provider *or* a new style needs a new key;
          // otherwise old-coloured tiles linger after a theme switch.
          //
          // Keyed by the provider object, not the source path: while a new
          // source opens, FutureBuilder keeps handing back the *previous*
          // provider. A key built from the new path wrapped the old
          // region's provider, and when the new one arrived the key didn't
          // change, so the layer never let go of it: switching maps left
          // the basemap blank (#47).
          key: ValueKey((provider, _recoveries, widget.mode)),
          theme: basemapStyleFor(widget.mode),
          tileProviders: TileProviders({'protomaps': provider}),
          // The layer renders in raster mode (the package default), where
          // this is the highest zoom the layer is *displayed* at, not the
          // archive's top zoom. Passing the archive's 14 made the basemap
          // vanish past street level (#45). Past z14 the package over-zooms:
          // raster tiles are still drawn from the z14 vectors, so streets
          // stay sharp all the way in.
          maximumZoom: BasemapLayer.maxMapZoom,
          // This doesn't turn the store on disk off: a layer empties it once,
          // three seconds in, and uses what it finds there until then. Its
          // own folder per provider is what keeps other maps' tiles out.
          fileCacheTtl: Duration.zero,
          cacheFolder: _drawnFrom(provider).folder,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            ground,
            MapNamesLayer(
              key: ValueKey((provider, _recoveries)),
              provider: provider,
              palette: MapPalette.of(widget.mode),
            ),
          ],
        );
      },
    );
  }
}
