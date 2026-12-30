/// The panels beside the globe.
library;

import 'dart:async';

import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../credits/ripe_credit.dart';
import '../arrange/arrange.dart';
import '../hazards/hazard_repository.dart';
import '../hazards/hazard_sheets.dart';
import '../outlook/outlook.dart';
import '../pois/poi.dart' show formatDistance;
import '../settings/app_settings.dart';
import '../theme/app_theme.dart' show AppTheme;
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'centre_look.dart';
import 'globe/globe_look.dart';
import 'globe/globe_view.dart';
import 'home_link.dart';
import 'world_event.dart';
import 'world_feed.dart';
import 'world_layer.dart';
import 'world_model.dart';

/// What to say of [event], or of there being none. [isBlank] is for when
/// nobody is looking: green would say that all is well.
({String title, String detail, OutlookState state, bool isBlank}) worldStatement(
  WorldModel model,
  WorldEvent? event, {
  bool pocket = false,
}) {
  final area = pocket ? 'your map' : 'My area';
  final (title, detail) = event != null
      ? (event.title, '${_sentence(event.detail)} ${event.when(model.time)}.')
      : model.feed.picture == null
      ? (
          model.feed.failed || !model.feed.gate.online ? 'No picture of the world yet' : 'Reading the world',
          !model.feed.gate.online
              ? 'Holdfast is in offline mode. Your own maps and warnings still work, in $area.'
              : model.feed.failed
              ? 'The map server didn’t answer. Holdfast keeps trying. ${pocket ? 'Your map' : area} works without it.'
              : 'One moment.',
        )
      : model.watchesNone
      ? (
          'Nothing watched',
          'You have switched everything off. '
              '${pocket ? 'Tap a kind above to see it.' : 'Choose what to see under What you watch.'}',
        )
      : ('All quiet', 'Nothing you watch is going on right now.');
  return (
    title: title,
    detail: detail,
    state: event == null
        ? OutlookState.clear
        : event.isUrgent(model.time)
        ? OutlookState.now
        : OutlookState.soon,
    isBlank: event == null && model.feed.picture != null && model.watchesNone,
  );
}

/// How the sea flows where somebody asked, in place of an event.
class SeaPanel extends StatelessWidget {
  const SeaPanel({super.key, required this.says, required this.onClose});
  final ({String title, String detail}) says;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return Container(
      width: double.infinity,
      color: look.raise,
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Icon(Icons.waves_rounded, size: 26, color: GlobeLook.of(context).current),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(says.title, style: condensed(28, look.ink)),
                ),
              ),
              IconButton(
                tooltip: 'Close (Esc)',
                onPressed: onClose,
                icon: Icon(Icons.close_rounded, color: look.ink),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(says.detail, style: TextStyle(fontSize: 15, height: 1.4, color: look.ink)),
        ],
      ),
    );
  }
}

/// Asked the first time the currents are on the globe.
const currentsQuestion = (
  title: 'Keep ocean currents?',
  detail:
      'The moving lines show how the sea flows. The layers button hides or shows them for now, Settings for good.',
  yes: 'Keep them',
  no: 'Turn them off',
);

/// Buttons that turn up by themselves, where others may have been: they come
/// in a moment later, so that a tap on its way to one of those answers
/// nothing.
class AfterAMoment extends StatefulWidget {
  const AfterAMoment({super.key, required this.child});
  final Widget child;

  static const wait = Duration(milliseconds: 900);

  @override
  State<AfterAMoment> createState() => _AfterAMomentState();
}

class _AfterAMomentState extends State<AfterAMoment> {
  bool _here = false;
  late final Timer _wait = Timer(AfterAMoment.wait, () => setState(() => _here = true));

  @override
  void initState() {
    super.initState();
    _wait;
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !_here,
    child: AnimatedOpacity(
      opacity: _here ? 1 : 0,
      duration: Motion.enabled(context) ? const Duration(milliseconds: 250) : Duration.zero,
      child: widget.child,
    ),
  );
}

/// [currentsQuestion], over the globe of the command centre.
class CurrentsCard extends StatelessWidget {
  const CurrentsCard({super.key, required this.onAnswer});
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Material(
        color: look.slab,
        elevation: 3,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.waves_rounded, size: 30, color: GlobeLook.of(context).current),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(liveRegion: true, child: Text(currentsQuestion.title, style: condensed(26, look.ink))),
                    const SizedBox(height: 6),
                    Text(currentsQuestion.detail, style: TextStyle(fontSize: 15, height: 1.4, color: look.ink)),
                    const SizedBox(height: 12),
                    AfterAMoment(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          CentreButton(label: currentsQuestion.yes, main: true, onPressed: () => onAnswer(true)),
                          CentreButton(label: currentsQuestion.no, onPressed: () => onAnswer(false)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The one event to look at, on a field in the colour of how serious it is.
class LeadPanel extends StatelessWidget {
  const LeadPanel({super.key, required this.event, required this.onGo, required this.onNext});

  /// Null when nothing is going on, or nothing is known yet.
  final WorldEvent? event;
  final VoidCallback onGo, onNext;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), colors = HoldfastColors.of(context);
    final event = this.event;
    final says = worldStatement(model, event), state = says.state, title = says.title, detail = says.detail;
    final look = CentreLook.of(context);
    final field = says.isBlank ? look.raise : colors.field(state), ink = says.isBlank ? look.ink : colors.onField;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      color: field,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: _Swap(
              id: '$title$detail',
              child: Column(
                key: ValueKey('$title$detail'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: condensed(38, ink, height: 1)),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    // The buttons stay where they are from one to the next.
                    constraints: const BoxConstraints(minHeight: 66),
                    child: Text(detail, style: TextStyle(fontSize: 16, height: 1.35, color: ink)),
                  ),
                ],
              ),
            ),
          ),
          if (event != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CentreButton(label: 'Take me there', onPressed: onGo, fill: ink, ink: colors.onAction(state)),
                CentreButton(label: 'Next', onPressed: onNext, fill: ink.withValues(alpha: 0.14), ink: ink),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _sentence(String words) => words.endsWith('.') ? words : '$words.';

/// Changes its child for the next with a small rise, or at once.
class _Swap extends StatelessWidget {
  const _Swap({required this.id, required this.child});
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => !Motion.enabled(context)
      ? child
      : child
            .animate(key: ValueKey(id))
            .fadeIn(duration: 260.ms)
            .slideY(begin: 0.12, duration: 420.ms, curve: Curves.easeOutCubic);
}

/// The kinds of events, how many there are of each, and which you watch.
class WatchPanel extends StatelessWidget {
  const WatchPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context), globe = GlobeLook.of(context);
    final kinds = model.kinds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Text('What you watch', style: condensed(22, look.ink)),
        ),
        Padding(
          // The letters of the buttons line up with the title over them.
          padding: const EdgeInsets.fromLTRB(10, 0, 20, 2),
          child: Row(
            children: [
              _EveryKind(on: true, changes: !model.watchesAll),
              _EveryKind(on: false, changes: !model.watchesNone),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Drag to arrange',
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 14, color: look.soft),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ArrangedList(
            count: kinds.length,
            onMove: model.moveKind,
            lifted: look.raise,
            builder: (context, i) {
              final kind = kinds[i], on = model.watches(kind), n = model.count(kind);
              return Material(
                key: ValueKey(kind),
                color: Colors.transparent,
                child: Row(
                  children: [
                    Grip(
                      what: kind.plural,
                      index: i,
                      count: kinds.length,
                      onMove: model.moveKind,
                      color: look.soft,
                      focusColor: look.attention,
                    ),
                    Expanded(
                      child: Semantics(
                        container: true,
                        toggled: on,
                        label: '${kind.plural}, $n',
                        onTap: () => model.watch(kind, !on),
                        excludeSemantics: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => model.watch(kind, !on),
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: on ? 1 : 0.45,
                            child: SizedBox(
                              height: 44,
                              child: Row(
                                children: [
                                  const SizedBox(width: 6),
                                  Icon(kind.icon, size: 22, color: globe.colorOf(kind)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      kind.plural,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: look.ink),
                                    ),
                                  ),
                                  Text(withCommas(n), style: condensed(22, look.ink)),
                                  const SizedBox(width: 12),
                                  Icon(
                                    on ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                    size: 20,
                                    color: look.soft,
                                  ),
                                  const SizedBox(width: 10),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Switches every kind [on] or off at once. It is faint when that [changes]
/// nothing.
class _EveryKind extends StatelessWidget {
  const _EveryKind({required this.on, required this.changes});
  final bool on, changes;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return TextButton(
      onPressed: changes ? () => context.read<WorldModel>().watchEvery(on) : null,
      style: TextButton.styleFrom(
        foregroundColor: look.ink,
        disabledForegroundColor: look.soft.withValues(alpha: 0.55),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(fontFamily: AppTheme.bodyFamily, fontSize: 15, fontWeight: FontWeight.w600),
      ),
      child: Text(on ? 'All' : 'None', semanticsLabel: on ? 'Watch all' : 'Watch none'),
    );
  }
}

/// All there is to know about the chosen event.
class DetailPanel extends StatelessWidget {
  const DetailPanel({super.key, required this.event, required this.onClose, required this.onMap});

  final WorldEvent event;
  final VoidCallback onClose;

  /// Shows the place on the map.
  final VoidCallback onMap;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context), globe = GlobeLook.of(context);
    final kind = event.kind, words = TextStyle(fontSize: 15, height: 1.4, color: look.ink);
    final hazard = event.hazard;
    return _Swap(
      id: event.id,
      child: Container(
        width: double.infinity,
        color: look.raise,
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Icon(kind.icon, size: 26, color: globe.colorOf(kind)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(event.title, style: condensed(28, look.ink)),
                  ),
                ),
                IconButton(
                  tooltip: 'Close (Esc)',
                  onPressed: onClose,
                  icon: Icon(Icons.close_rounded, color: look.ink),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(_sentence(event.detail), style: words),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  event.official
                      ? Icons.account_balance_rounded
                      : event.confirmed
                      ? Icons.verified_rounded
                      : Icons.help_outline_rounded,
                  size: 18,
                  color: event.confirmed ? look.ink : look.attention,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    event.official
                        ? 'Source: ${event.source}'
                        : event.confirmed
                        ? 'Confirmed by people nearby'
                        : 'Not confirmed yet',
                    style: words.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(event.when(model.time), style: words.copyWith(color: look.soft)),
            const SizedBox(height: 10),
            Text(kind.advice, style: words),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (event.isPlace)
                  CentreButton(label: 'Open on the map', icon: Icons.map_rounded, main: true, onPressed: onMap),
                if (hazard != null)
                  CentreButton(
                    label: 'Full report',
                    fill: look.slab,
                    onPressed: () => showHazardDetailsSheet(context, hazard.id),
                  )
                else if (event.url case final url?)
                  CentreButton(
                    label: 'Read more',
                    icon: Icons.open_in_new_rounded,
                    fill: look.slab,
                    tooltip: url.host,
                    onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication).ignore(),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The panels that can be arranged.
enum CentrePanel {
  feed('Happening now'),
  near('Near you'),
  sources('Where this comes from');

  const CentrePanel(this.title);
  final String title;
}

class ArrangedPanels extends StatelessWidget {
  const ArrangedPanels({super.key, required this.link, required this.onChoose, required this.onAct});

  final HomeLink link;
  final ValueChanged<WorldEvent> onChoose;
  final ValueChanged<HomeAction> onAct;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>(), look = CentreLook.of(context);
    final live = context.select<WorldModel, bool>((m) => m.isLive);
    final panels = arranged(CentrePanel.values, settings.panelOrder);
    void move(int from, int to) => settings.panelOrder = moved(panels, from, to);

    return ArrangedList(
      count: panels.length,
      onMove: move,
      lifted: look.raise,
      builder: (context, i) {
        final panel = panels[i];
        return Material(
          key: ValueKey(panel),
          color: look.slab,
          child: Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: look.line))),
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 20, 2),
                  child: Row(
                    children: [
                      Grip(
                        what: panel.title,
                        index: i,
                        count: panels.length,
                        onMove: move,
                        color: look.soft,
                        focusColor: look.attention,
                      ),
                      Expanded(
                        child: Text(
                          panel == CentrePanel.feed && !live ? 'Happening then' : panel.title,
                          style: condensed(22, look.ink),
                        ),
                      ),
                    ],
                  ),
                ),
                switch (panel) {
                  CentrePanel.feed => FeedPanel(onChoose: onChoose),
                  CentrePanel.near => NearPanel(link: link, onChoose: onChoose, onAct: onAct),
                  CentrePanel.sources => const SourcesPanel(),
                },
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One line about an event.
class _EventLine extends StatelessWidget {
  const _EventLine({required this.event, required this.under, required this.onTap, this.chosen = false});
  final WorldEvent event;
  final String under;
  final VoidCallback onTap;
  final bool chosen;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return Material(
      color: chosen ? look.raise : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 7, 20, 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(event.kind.icon, size: 20, color: GlobeLook.of(context).colorOf(event.kind)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event.title,
                      style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w600, color: look.ink),
                    ),
                    Text(
                      under,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, height: 1.3, color: look.soft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything going on, kind by kind in the person's order.
class FeedPanel extends StatefulWidget {
  const FeedPanel({super.key, required this.onChoose});
  final ValueChanged<WorldEvent> onChoose;

  @override
  State<FeedPanel> createState() => _FeedPanelState();
}

class _FeedPanelState extends State<FeedPanel> {
  final _open = <WorldKind>{};

  /// How many of a kind show before it is opened, and after: what doesn't
  /// fit a few screens is what the globe is for.
  static const _few = 2, _many = 40;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context);
    final chosen = model.chosen?.id;
    final byKind = <WorldKind, List<WorldEvent>>{};
    for (final event in model.events) {
      (byKind[event.kind] ??= []).add(event);
    }
    if (byKind.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
        child: Text(
          model.feed.picture == null
              ? 'Nothing has come in yet.'
              : model.watchesNone
              ? 'You have switched everything off.'
              : 'Nothing that you watch.',
          style: TextStyle(fontSize: 15, color: look.soft),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final kind in model.kinds)
          if (byKind[kind] case final events?) ...[
            for (final event in events.take(_open.contains(kind) ? _many : _few))
              _EventLine(
                event: event,
                under: '${event.detail}. ${event.when(model.time)}',
                chosen: event.id == chosen,
                onTap: () => widget.onChoose(event),
              ),
            if (events.length > _few)
              Padding(
                padding: const EdgeInsets.only(left: 44),
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: look.ink),
                  onPressed: () => setState(() => _open.contains(kind) ? _open.remove(kind) : _open.add(kind)),
                  child: Text(
                    'Show ${_open.contains(kind) ? 'fewer' : 'more'} ${kind.plural.toLowerCase()}',
                  ),
                ),
              ),
          ],
      ],
    );
  }
}

/// What the map says about where you are, and the events closest to it.
class NearPanel extends StatelessWidget {
  const NearPanel({super.key, required this.link, required this.onChoose, required this.onAct});
  final HomeLink link;
  final ValueChanged<WorldEvent> onChoose;
  final ValueChanged<HomeAction> onAct;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context);
    return ValueListenableBuilder(
      valueListenable: link.near,
      builder: (context, near, _) {
        final words = TextStyle(fontSize: 15, height: 1.35, color: look.ink);
        if (near == null) return const SizedBox(height: 8);
        double away(WorldEvent e) => degreesBetween(near.at.longitude, near.at.latitude, e.lon, e.lat) * 111195;
        final around = model.events.toList()..sort((a, b) => away(a).compareTo(away(b)));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!near.here) ...[
                    Text(
                      'Holdfast doesn’t know where you are. This is about the middle of your map.',
                      style: words.copyWith(color: look.soft),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (near.hasMap) ...[
                    Text(near.says.headline, style: condensed(24, look.ink)),
                    const SizedBox(height: 4),
                    Text(near.says.detail, style: words),
                  ] else
                    Text('Get a map of your area, and this says what reaches you.', style: words),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (near.hasMap)
                        CentreButton(label: 'Hazards around you', onPressed: () => onAct(HomeAction.hazards))
                      else
                        CentreButton(label: 'Choose a map', main: true, onPressed: () => onAct(HomeAction.maps)),
                      if (!near.here)
                        CentreButton(
                          label: 'Find me',
                          icon: Icons.my_location_rounded,
                          onPressed: () => onAct(HomeAction.myPlace),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            for (final event in around.take(3))
              _EventLine(event: event, under: '${formatDistance(away(event))} away', onTap: () => onChoose(event)),
          ],
        );
      },
    );
  }
}

/// Who says so, and when they last did.
class SourcesPanel extends StatelessWidget {
  const SourcesPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context);
    final sync = context.select<HazardRepository, SyncStatus>((r) => r.syncStatus);
    final picture = model.feed.picture, now = model.now;
    Widget line(String name, String gives, String when, {required bool good}) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              good ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              size: 18,
              color: good ? look.ink : look.attention,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: look.ink)),
                Text(gives, style: TextStyle(fontSize: 14, color: look.soft)),
                Text(when, style: TextStyle(fontSize: 14, color: good ? look.soft : look.attention)),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // An old picture is still worth something, as long as it says so.
        if (model.oldness case final old?)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
            child: Text(
              'No connection to the map server. This is the world as it was ${old.toLowerCase()}.',
              style: TextStyle(fontSize: 15, height: 1.35, color: look.attention),
            ),
          ),
        for (final source in picture?.sources ?? const <WorldSource>[])
          line(
            source.name,
            source.kinds.map((k) => k.plural).join(', '),
            source.ok == null ? 'No answer yet' : 'Checked ${ago(now.difference(source.ok!)).toLowerCase()}',
            good: !source.isLate(now),
          ),
        for (final layer in picture?.layers ?? const <WorldLayer>[])
          if (switch (layer.id) {
            WorldLayer.seaIce => 'Sea ice',
            WorldLayer.seaCurrents => 'Ocean currents',
            _ => null,
          } case final what?)
            line(layer.source, what, 'As it was on ${dayAndMonth(layer.day)}', good: !layer.isLate(now)),
        line(
          'People, and the fire agencies of Canada and the US',
          'Reports and wildfires',
          switch (sync) {
            SyncStatus.offline => 'Can’t reach the map server',
            _ => 'Shared between everyone’s Holdfast',
          },
          good: sync != SyncStatus.offline,
        ),
        if (picture?.sources.any((s) => s.kinds.contains(WorldKind.outage)) ?? false)
          const Padding(padding: EdgeInsets.fromLTRB(20, 8, 20, 4), child: RipeCredit()),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(
            'Outlines © OpenStreetMap contributors and Natural Earth. Ocean currents: data courtesy of NOAA; '
            'Sentinel data courtesy of Copernicus Program; generated using AVISO+ products.',
            style: TextStyle(fontSize: 13, color: look.soft),
          ),
        ),
      ],
    );
  }
}
