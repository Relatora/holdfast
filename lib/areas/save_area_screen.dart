import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show Distance, LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../deck/answer_deck.dart' show deckWideWidth, isWideLayout;
import '../home/spot_sheet.dart' show formatCoordinates;
import '../map/basemap_layer.dart';
import '../map/map_files.dart';
import '../map/open_maps.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../net/network_gate.dart';
import '../placement/address_search.dart';
import '../platform/feel.dart';
import '../regions/region.dart' show formatBytes;
import '../regions/region_store.dart';
import '../settings/app_settings.dart';
import '../theme/switch_theme.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'area_status.dart';
import 'place_name.dart';
import 'saved_area.dart';
import 'saved_areas.dart';

/// Opens [SaveAreaScreen]. Gives the area that is being saved, or null when
/// they thought better of it.
Future<SavedArea?> showSaveArea(BuildContext context, {LatLng? at, String? search}) =>
    Navigator.of(context).push<SavedArea>(
      MaterialPageRoute(builder: (_) => SaveAreaScreen(at: at, search: search)),
    );

/// What the server has said about the circle on screen.
sealed class _Answer {
  const _Answer();
}

class _Asking extends _Answer {
  const _Asking();
}

class _Known extends _Answer {
  const _Known(this.status);
  final AreaStatus status;
}

class _Not extends _Answer {
  const _Not(this.why, {this.again = false});
  final String why;

  /// Asking once more may help.
  final bool again;
}

/// Choosing a place to keep: the map moves under a circle that says what is
/// going to be saved, and its size in megabytes shows before anything
/// starts.
class SaveAreaScreen extends StatefulWidget {
  const SaveAreaScreen({super.key, this.at, this.search, this.client});

  /// Where to start; otherwise at the map in use.
  final LatLng? at;

  /// Looked up at once, for somebody who came from a search.
  final String? search;

  /// For tests. The app's own goes nowhere in offline mode.
  final http.Client? client;

  @override
  State<SaveAreaScreen> createState() => _SaveAreaScreenState();
}

class _SaveAreaScreenState extends State<SaveAreaScreen> with SingleTickerProviderStateMixin {
  final _map = MapController();
  final _name = TextEditingController();
  late final _search = TextEditingController(text: widget.search);
  late final _regions = context.read<RegionStore>();
  late final _gate = context.read<NetworkGate?>();
  late final http.Client _client =
      widget.client ?? (_gate == null ? http.Client() : GatedClient(_gate));
  late final _zooming = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  VoidCallback? _onZoom;

  MapFiles _files = MapFiles.none;
  int _km = 50;
  _Answer _answer = const _Asking();
  Timer? _settled;

  /// Counts the questions, so that a late answer about somewhere else is
  /// not taken for this one.
  int _question = 0;

  /// They typed a name themselves: leave it alone.
  bool _named = false;
  bool _saving = false;

  List<AddressResult> _found = const [];
  String? _searchSaid;
  bool _searching = false;

  /// The part of the screen the panel leaves for the map.
  EdgeInsets _room = EdgeInsets.zero;
  Size _roomIn = Size.zero;
  bool _ready = false;

  late final LatLng _start =
      widget.at ?? _regions.activeRegion?.center ?? const LatLng(45.42, -75.69);

  @override
  void initState() {
    super.initState();
    _regions.mapFiles().then((files) {
      if (mounted) setState(() => _files = files);
    });
    if (widget.search case final text? when text.trim().isNotEmpty) _look(text);
  }

  @override
  void dispose() {
    _settled?.cancel();
    _zooming.dispose();
    _name.dispose();
    _search.dispose();
    _map.dispose();
    if (widget.client == null) _client.close();
    super.dispose();
  }

  // ---- Where --------------------------------------------------------------------

  Offset _eyeIn(Size size) => Offset(
    (_room.left + size.width - _room.right) / 2,
    (_room.top + size.height - _room.bottom) / 2,
  );

  /// The middle of the circle.
  LatLng get _spot {
    if (!_ready) return _start;
    final camera = _map.camera;
    final at = camera.screenOffsetToLatLng(_eyeIn(camera.size));
    return LatLng(at.latitude.clamp(-85, 85), (at.longitude + 180) % 360 - 180);
  }

  static double _metersPerPixel(double latitude, double zoom) =>
      156543.034 * math.cos(latitude.clamp(-85, 85) * math.pi / 180) / math.pow(2, zoom);

  /// The zoom at which the circle fills the room there is.
  double _zoomFor(double latitude, Size size) {
    final room = math.min(size.width - _room.horizontal, size.height - _room.vertical) / 2 - 18;
    return (math.log(_metersPerPixel(latitude, 0) * math.max(40, room) / (_km * 1000)) / math.ln2).clamp(3, 14);
  }

  /// Puts [at] in the middle of the circle, and all of the circle on
  /// screen. [ask]: this is another area than before.
  void _frame(LatLng at, {bool glide = true, bool ask = true}) {
    if (!_ready) return;
    final camera = _map.camera, size = camera.size;
    final shift = size.center(Offset.zero) - _eyeIn(size);
    LatLng middle(double zoom) => camera.unprojectAtZoom(camera.projectAtZoom(at, zoom) + shift, zoom);
    final to = _zoomFor(at.latitude, size), from = camera.zoom;
    if (_onZoom case final old?) _zooming.removeListener(old);
    if (glide && Motion.enabledNow(context) && const Distance()(at, _spot) < 1000) {
      void step() {
        final zoom = from + (to - from) * Curves.easeOutCubic.transform(_zooming.value);
        _map.move(middle(zoom), zoom);
      }

      _onZoom = step;
      _zooming
        ..addListener(step)
        ..forward(from: 0);
    } else {
      _onZoom = null;
      _map.move(middle(to), to);
    }
    if (ask) _settle();
  }

  void _pickSize(int km) {
    Feel.tick();
    final at = _spot;
    setState(() => _km = km);
    _frame(at);
  }

  /// The map moved: ask about where it comes to rest.
  void _settle() {
    _settled?.cancel();
    _question++;
    if (_answer is! _Asking) setState(() => _answer = const _Asking());
    _settled = Timer(const Duration(milliseconds: 500), _ask);
  }

  Future<void> _ask() async {
    final question = ++_question, at = _spot, km = _km;
    unawaited(_suggestName(question, at));
    if (_gate?.online == false) {
      return setState(() => _answer = const _Not('Offline mode is on. Turn it off in Settings to save a place.'));
    }
    setState(() => _answer = const _Asking());
    _Answer answer;
    try {
      answer = _Known(await askAboutArea(_client, at, km));
    } on AreaRefused catch (no) {
      answer = _Not('${no.reason}.');
    } on Object {
      answer = const _Not("Can't reach the map server.", again: true);
    }
    if (mounted && question == _question) setState(() => _answer = answer);
  }

  String? get _planet {
    final online = _gate?.online ?? true;
    return online && context.read<AppSettings>().streamWorld ? _regions.streamUrl : null;
  }

  (MapFiles, String?)? _readOf;
  Future<TileArchive>? _read;

  /// The map to read names from, opened once and not again for every move.
  Future<TileArchive>? _mapToRead() {
    final key = (_files, _planet);
    if (_files.isEmpty && key.$2 == null) return null;
    if (key != _readOf || _read == null) {
      _readOf = key;
      final opening = _read = openMaps(_files, remote: key.$2);
      // One that didn't open is tried again next time.
      opening.then((_) {}, onError: (_) => identical(_read, opening) ? _read = null : null);
    }
    return _read;
  }

  Future<void> _suggestName(int question, LatLng at) async {
    if (_named) return;
    String? name;
    try {
      if (_mapToRead() case final map?) name = await placeNameAt(await map, at);
    } on Object {
      name = null; // no map of there: its coordinates do
    }
    if (mounted && !_named && question == _question) _name.text = name ?? formatCoordinates(at);
  }

  /// Full addresses anywhere, through Photon.
  Future<void> _look(String text) async {
    if (text.trim().length < 2) return setState(() => _found = const []);
    if (_gate?.online == false) return setState(() => _searchSaid = 'Offline mode is on, so there is no search.');
    setState(() {
      _searching = true;
      _searchSaid = null;
    });
    var found = const <AddressResult>[];
    var failed = false;
    try {
      found = await PhotonClient(client: _client).search(text, near: _spot);
    } on Object {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _found = found;
      _searchSaid = failed
          ? 'The search didn’t answer. Try again, or move the map instead.'
          : found.isEmpty
          ? 'Nothing found. Move the map instead.'
          : null;
    });
  }

  void _go(AddressResult to) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _found = const [];
      _search.text = to.title;
    });
    _name.text = to.title;
    _named = true;
    _frame(to.point, glide: false);
  }

  // ---- Saving -------------------------------------------------------------------

  SavedAreas get _areas => _regions.areas;

  Future<void> _save() async {
    if (_answer case _Known(:final status) when !_saving) {
      setState(() => _saving = true);
      Feel.done();
      final at = _spot, name = _name.text.trim();
      final area = await _areas.save(
        at,
        _km,
        name.isEmpty ? formatCoordinates(at) : name,
        shownBytes: status.ready ? _areas.bytesToGet(status) : null,
      );
      if (mounted) Navigator.of(context).pop(area);
    }
  }

  // ---- Build --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context), safe = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(child: _mapView(context)),
          Positioned(
            top: safe.top + 10,
            left: 12,
            right: wide ? null : 12,
            width: wide ? deckWideWidth : null,
            child: _SearchField(
              controller: _search,
              busy: _searching,
              said: _searchSaid,
              found: _found,
              onSearch: _look,
              onPick: _go,
            ),
          ),
          Positioned(
            left: 12,
            right: wide ? null : 12,
            width: wide ? deckWideWidth : null,
            bottom: math.max(safe.bottom, keyboard) + 12,
            child: _Measured(
              onSize: (size) {
                // The keyboard lifts the panel for a moment. The circle
                // stays where it is.
                if (keyboard > 0) return;
                final screen = MediaQuery.sizeOf(context);
                var room = wide
                    ? EdgeInsets.fromLTRB(deckWideWidth + 24, safe.top + 12, 12, 12)
                    : EdgeInsets.fromLTRB(0, safe.top + 76, 0, size.height + safe.bottom + 16);
                // An answer of more lines makes the panel taller. It keeps
                // that room, or the map would jump with every answer.
                if (screen == _roomIn) room = room.copyWith(bottom: math.max(room.bottom, _room.bottom));
                if (room == _room) return;
                final at = _spot;
                setState(() {
                  _room = room;
                  _roomIn = screen;
                });
                // The same area as before: there is nothing new to ask.
                _frame(at, glide: false, ask: false);
              },
              child: _panel(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapView(BuildContext context) {
    final settings = context.watch<AppSettings>();
    context.watch<RegionStore>();
    final colors = HoldfastColors.of(context), scheme = Theme.of(context).colorScheme;
    final mode = resolveThemeMode(settings.themeMode, MediaQuery.platformBrightnessOf(context));
    final planet = _planet;
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _start,
        initialZoom: 7,
        onMapReady: () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _ready = true);
          _frame(_start, glide: false);
        }),
        minZoom: 2,
        maxZoom: 14,
        backgroundColor: colors.map.land,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onPositionChanged: (_, byHand) {
          if (!byHand) return;
          _zooming.stop();
          _settle();
        },
      ),
      children: [
        if (!_files.isEmpty || planet != null) BasemapLayer(local: _files, remote: planet, mode: mode),
        Builder(
          builder: (context) {
            final camera = MapCamera.of(context);
            return IgnorePointer(
              child: CustomPaint(
                size: Size.infinite,
                painter: _CirclePainter(
                  at: _eyeIn(camera.size),
                  radius: _km * 1000 / _metersPerPixel(_ready ? _spot.latitude : _start.latitude, camera.zoom),
                  line: scheme.primary,
                  shade: colors.map.land.withValues(alpha: 0.62),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final answer = _answer;
    // With little room the map comes first.
    final tight = MediaQuery.sizeOf(context).height / MediaQuery.textScalerOf(context).scale(1) < 640;
    return Material(
      elevation: 6,
      color: scheme.surface,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Save this area', style: theme.textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(
              tight
                  ? 'Map, places and directions, offline.'
                  : 'Its map, places and directions, to use with no connection.',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              onChanged: (text) => _named = text.trim().isNotEmpty,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.words,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Name', counterText: '', isDense: true),
            ),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              segments: [for (final km in SavedArea.sizes) ButtonSegment(value: km, label: Text('$km km'))],
              selected: {_km},
              showSelectedIcon: false,
              onSelectionChanged: (s) => _pickSize(s.first),
            ),
            const SizedBox(height: 12),
            // Room for three lines whatever it says, so that the panel, and
            // the circle above it, stay put while the map is moved.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Semantics(liveRegion: true, child: _size(context, answer)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: answer is _Known && !_saving ? _save : null,
                    icon: const Icon(Icons.download_for_offline_rounded),
                    label: Text(answer is _Known && !answer.status.ready ? 'Prepare and save' : 'Save'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _size(BuildContext context, _Answer answer) {
    final theme = Theme.of(context), quiet = theme.colorScheme.onSurfaceVariant;
    final (title, more) = switch (answer) {
      _Asking() => ('Checking the size…', null),
      _Not(:final why) => (why, null),
      _Known(:final status) when status.ready => switch (_areas.bytesToGet(status)) {
        0 => ('Nothing to download', 'Areas you saved before already cover it.'),
        final bytes => (
          '${formatBytes(bytes)} to download',
          _areas.hasOverview ? null : 'Includes ${formatBytes(status.worldBytes)} for the whole world from afar, this first time only.',
        ),
      },
      _Known(:final status) => (
        'The server has to prepare it first',
        'That takes from a few minutes to half an hour, and goes on by itself. '
            'If it turns out over ${formatBytes(SavedAreas.quietBytes)}, you are asked before it downloads.'
            '${status.readySquares > 0 ? ' ${status.readySquares} of ${status.squares.length} parts are ready.' : ''}',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
            if (answer is _Not && answer.again) TextButton(onPressed: _ask, child: const Text('Try again')),
          ],
        ),
        if (more != null) Text(more, style: theme.textTheme.bodySmall?.copyWith(color: quiet)),
      ],
    );
  }
}

/// Everything outside the circle steps back, and the circle is what stays.
class _CirclePainter extends CustomPainter {
  const _CirclePainter({required this.at, required this.radius, required this.line, required this.shade});

  final Offset at;
  final double radius;
  final Color line, shade;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(center: at, radius: radius);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(circle),
        Paint()..color = shade,
      )
      ..drawOval(
        circle,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = line,
      )
      ..drawCircle(at, 4, Paint()..color = line);
  }

  @override
  bool shouldRepaint(_CirclePainter old) =>
      old.at != at || old.radius != radius || old.line != line || old.shade != shade;
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.busy,
    required this.said,
    required this.found,
    required this.onSearch,
    required this.onPick,
  });

  final TextEditingController controller;
  final bool busy;
  final String? said;
  final List<AddressResult> found;
  final ValueChanged<String> onSearch;
  final ValueChanged<AddressResult> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context), ink = colors.onChrome;
    final quiet = ink.withValues(alpha: 0.78);
    return Material(
      elevation: 4,
      color: colors.chrome,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.arrow_back_rounded, color: ink),
              ),
              Expanded(
                child: TextField(
                  controller: controller,
                  onSubmitted: onSearch,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: ink, fontSize: 17),
                  cursorColor: ink,
                  decoration: InputDecoration(
                    hintText: 'Find a town or city, anywhere',
                    hintStyle: TextStyle(color: quiet, fontSize: 17),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
              busy
                  ? Padding(
                      padding: const EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: ink),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Search',
                      onPressed: () => onSearch(controller.text),
                      icon: Icon(Icons.search_rounded, color: ink),
                    ),
            ],
          ),
          if (said case final text?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(text, style: TextStyle(color: ink)),
            ),
          if (found.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final place in found)
                    ListTile(
                      leading: Icon(Icons.place_rounded, color: ink),
                      title: Text(place.title, style: TextStyle(color: ink)),
                      subtitle: place.subtitle.isEmpty ? null : Text(place.subtitle, style: TextStyle(color: quiet)),
                      onTap: () => onPick(place),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Tells how large its child came out, after each layout that changed it.
class _Measured extends StatefulWidget {
  const _Measured({required this.onSize, required this.child});

  final ValueChanged<Size> onSize;
  final Widget child;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSize(context.size ?? Size.zero);
    });
    return widget.child;
  }
}
