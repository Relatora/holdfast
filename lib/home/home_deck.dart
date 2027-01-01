/// The panel while looking around: whether you are safe here and for how
/// long, and the nearest places you can get to first.
library;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../air/air_quality.dart';
import '../coach/coach_target.dart';
import '../air/air_view.dart';
import '../deck/answer_deck.dart';
import '../deck/outlook_dial.dart';
import '../deck/time_dial.dart';
import '../hazards/hazard.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../outlook/sun.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../routing/old_map.dart';
import '../weather/weather_alert.dart';
import '../warning/warning_view.dart';
import '../weather/weather_view.dart';
import 'map_tools.dart';

/// What the home panel shows.
enum HomeView { answer, nearest }

/// The answer for [place] at the dial's hour.
class HomeDeck extends StatelessWidget {
  const HomeDeck({
    super.key,
    required this.outlook,
    required this.place,
    required this.here,
    this.away = false,
    this.worldNear,
    required this.dial,
    required this.onDial,
    required this.hasMap,
    required this.hasPlaces,
    required this.onWayOut,
    required this.onNearest,
    required this.onReport,
    required this.onHazards,
    required this.onGetMap,
    this.reportHint,
    this.notes = const [],
    this.air,
    this.weather = const [],
    this.weatherAge,
    this.onWeather,
  });

  /// The air here for the next day, when it is known.
  final AirForecast? air;

  /// The official weather alerts here, gravest first, and how long ago they
  /// were checked when that is long. [onWeather] opens them.
  final List<WeatherAlert> weather;
  final Duration? weatherAge;
  final VoidCallback? onWeather;

  final Outlook outlook;
  final LatLng place;

  /// [place] is where you are, rather than the middle of the map.
  final bool here;

  /// The globe sent the map here, far from what the person's reports and
  /// warnings are about, and [worldNear] is going on close by.
  final bool away;
  final ({String title, double meters})? worldNear;

  final double dial;
  final ValueChanged<double> onDial;

  /// There is a map on screen at all, and one with places in it.
  final bool hasMap, hasPlaces;

  final VoidCallback onWayOut, onNearest, onReport, onHazards, onGetMap;
  final String? reportHint;

  /// Worth knowing before trusting the sentence: a filter that hides
  /// hazards, a report nobody has confirmed.
  final List<Widget> notes;

  @override
  Widget build(BuildContext context) {
    DeckButton report({bool icon = true}) => DeckButton(
      label: 'Report',
      coach: 'report',
      icon: icon ? Icons.add_alert_rounded : null,
      tooltip: reportHint ?? 'Report a hazard',
      onPressed: onReport,
    );
    if (!hasMap) {
      return AnswerDeck(
        state: OutlookState.clear,
        children: [
          const DeckSentence(
            'No map on this device yet',
            detail: 'Download a city, a country, or any place on Earth. It keeps working when the network doesn\'t.',
          ),
          DeckActions([
            DeckButton(label: 'Choose a map', icon: Icons.download_rounded, main: true, onPressed: onGetMap),
            report(),
          ]),
        ],
      );
    }

    final at = outlook.now.add(dialTime(dial));
    String clock(DateTime t) => formatClock(context, t);
    var (:reported, :lead, :says) = homeStatement(outlook, at, here: here, clock: clock, air: air, weather: weather);
    final beside = away && !here && says.state == OutlookState.clear;
    if (beside) {
      // No reports from the other side of the world don't make it safe there.
      says = switch (worldNear) {
        final near? => Statement(near.title, '${formatDistance(near.meters)} from this spot.', says.state),
        null => Statement('No reports around this spot', 'That doesn’t mean it is safe here.', says.state),
      };
    }
    final inHeadline = alertLeads(lead, reported, at);
    // Clear of hazards, but not of the air or the weather: there is nowhere
    // to run to.
    final badSky = says.state != OutlookState.clear && outlook.stateAt(at) == OutlookState.clear;
    // Nor from an earthquake or a pulse: it is over, and what follows is
    // everywhere.
    final onlyShaken =
        outlook.first == null &&
        outlook.uncertain == null &&
        (outlook.quake(at) != null || outlook.pulse(at) != null);
    var detail = says.detail;
    if (says.state == OutlookState.clear && !beside && !isDark(place, at)) {
      // How much daylight is left is half of any plan without power.
      final sunset = nextSunset(place, outlook.now);
      if (sunset != null) {
        detail += keepsOtherHours(place, outlook.now)
            ? ' It gets dark in ${formatAhead(sunset.difference(outlook.now))}.'
            : ' It gets dark at ${formatClock(context, sunset)}.';
      }
    }
    final wayOut = says.state != OutlookState.clear && !badSky && !onlyShaken && hasPlaces;
    // Three words fit in a row on a phone; three words and three icons don't.
    final nearest = hasPlaces
        ? DeckButton(
            label: 'Nearest',
            coach: 'nearest',
            icon: wayOut ? null : Icons.radar_rounded,
            onPressed: onNearest,
          )
        : DeckButton(label: 'Get a map', icon: Icons.download_rounded, onPressed: onGetMap);
    // The warning on the screen, if there is one, points at the line that is
    // about the same thing.
    final warning = WarningScope.maybeOf(context)?.warning;
    final alertWarned = warning?.alert;
    final headlineWarned = warning != null && (alertWarned == null || (inHeadline && lead?.key == alertWarned.key));
    return AnswerDeck(
      state: beside && worldNear != null ? OutlookState.soon : says.state,
      asks: warning?.key,
      dial: (field) => OutlookDial(
        outlook: outlook,
        place: place,
        value: dial,
        onChanged: onDial,
        field: field,
        segments: outlook.stateAt(outlook.now) == OutlookState.clear && (air != null || weather.isNotEmpty)
            ? skyRim(air, outlook.now, alerts: weather)
            : null,
      ),
      children: [
        DeckSentence(
          says.headline,
          detail: detail,
          onTap: inHeadline ? onWeather : onHazards,
          tapHint: inHeadline ? 'Shows the alert' : 'Shows the reports behind this',
          coach: inHeadline ? 'alert' : null,
          warned: headlineWarned,
        ),
        if (weather.isNotEmpty)
          WeatherNotes(
            alerts: weather,
            leading: inHeadline ? lead : null,
            warned: headlineWarned ? null : alertWarned,
            now: outlook.now,
            age: weatherAge,
            onOpen: onWeather ?? () {},
          ),
        if (air case final air?) AirNote(forecast: air, at: at),
        ...notes,
        DeckActions([
          if (wayOut)
            DeckButton(
              label: 'Way out',
              coach: 'wayout',
              icon: Icons.directions_run_rounded,
              main: true,
              onPressed: onWayOut,
            ),
          nearest,
          report(icon: !wayOut),
        ]),
      ],
    );
  }
}

/// The nearest place of each kind that you can get to before a hazard does,
/// with the filters for what to look for and what the map shows.
class NearestDeck extends StatelessWidget {
  const NearestDeck({
    super.key,
    required this.outlook,
    required this.place,
    required this.hits,
    required this.hazards,
    required this.dial,
    required this.onDial,
    required this.selected,
    required this.onToggle,
    required this.onOpen,
    required this.onBack,
    this.covered = true,
    this.looking = false,
    this.onGetMap,
    this.border,
    this.isAcross,
    this.short = false,
    this.oldMap,
    this.onUpdateMap,
  });

  /// Set when hotels are asked for on a map from before it had any.
  final OldMap? oldMap;
  final VoidCallback? onUpdateMap;

  /// Leaves room for what else is on the panel.
  final bool short;

  /// About the places across a border, when there are any.
  final Widget? border;
  final bool Function(Poi)? isAcross;

  /// Some map here has places in it. Without one, [hits] is empty and
  /// [onGetMap] is the way on, unless they are on their way ([looking]).
  final bool covered, looking;
  final VoidCallback? onGetMap;

  final Outlook outlook;
  final LatLng place;
  final List<PoiHit> hits;
  final List<Hazard> hazards;
  final double dial;
  final ValueChanged<double> onDial;

  final Set<PoiCategory> selected;
  final ValueChanged<PoiCategory> onToggle;
  final ValueChanged<Poi> onOpen;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final reachable = reachableFirst(hits, hazards, now: outlook.now);
    final lost = hits.length - reachable.length;
    return AnswerDeck(
      state: outlook.stateAt(outlook.now.add(dialTime(dial))),
      dial: (field) => OutlookDial(outlook: outlook, place: place, value: dial, onChanged: onDial, field: field),
      children: [
        if (!covered)
          DeckSentence(
            looking ? 'Looking for places here…' : 'No places saved for this area',
            detail: looking
                ? null
                : 'Your maps are of somewhere else. Download the one for this area to see its shops, water and '
                      'shelters.',
            small: true,
          )
        else ...[
          DeckSentence(lost > 0 ? 'Nearest you can reach first' : 'Nearest to here', small: true),
          const SizedBox(height: 6),
          SizedBox(
            height: 62,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                // As on the pills over the map: what people run out of first.
                for (final category in const [...PlaceFilters.order, PoiCategory.parking])
                  DeckChoice(
                    icon: category.icon,
                    label: category.shortLabel,
                    selected: selected.contains(category),
                    onTap: () => onToggle(category),
                  ),
              ],
            ),
          ),
          ?border,
          if (oldMap?.says() case final says?)
            OldMapNote(
              says,
              icon: PoiCategory.lodging.icon,
              onUpdate: oldMap!.newer == NewerMap.waiting ? onUpdateMap : null,
            ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * (short ? 0.18 : 0.27)),
            // Ten rows at the most, so all of them are built: a drill can then
            // scroll to one that is out of sight.
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (:hit, :arrives) in reachable)
                    CoachTarget.named(
                      ['near', 'near.${hit.poi.category.name}'],
                      child: DeckRow(
                        icon: hit.poi.icon,
                        title: hit.poi.title,
                        subtitle:
                            '${hit.poi.english == null ? '' : '${hit.poi.english}, '}'
                            '${hit.poi.shortKind}, ${formatDistance(hit.meters)} '
                            '${compassTo(place, LatLng(hit.poi.latitude, hit.poi.longitude))}'
                            '${isAcross?.call(hit.poi) ?? false ? ', across the border' : ''}'
                            '${hazards.isEmpty
                                ? ''
                                : arrives == null
                                ? ', stays clear'
                                : ', clear until'}',
                        figure: hazards.isEmpty
                            ? null
                            : arrives == null
                            ? 'Clear'
                            : formatClock(context, arrives),
                        onTap: () => onOpen(hit.poi),
                      ),
                    ),
                  // "None" would be wrong of a map that doesn't know.
                  if (reachable.isEmpty && (hits.isNotEmpty || oldMap == null || selected.length > 1))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        hits.isEmpty
                            ? 'No places of this kind on your maps near here.'
                            : 'The nearest ones are in the danger area. Go indoors where you are, or take the way out.',
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        DeckActions([
          if (!covered && !looking)
            DeckButton(label: 'Get a map', icon: Icons.download_rounded, main: true, onPressed: onGetMap),
          DeckButton(label: 'Back', coach: 'back', icon: Icons.arrow_back_rounded, onPressed: onBack),
        ]),
      ],
    );
  }
}

/// Those of [hits] you could reach before a hazard does, with when one
/// arrives. Going by a car in town, with some minutes to get out the door:
/// enough to leave out what is plainly too late, not to time a trip by.
List<({PoiHit hit, DateTime? arrives})> reachableFirst(
  Iterable<PoiHit> hits,
  Iterable<Hazard> hazards, {
  required DateTime now,
}) {
  const metersPerMinute = 300, headStart = 8;
  final dangers = hazards.firm.toList();
  final result = <({PoiHit hit, DateTime? arrives})>[];
  for (final hit in hits) {
    final at = LatLng(hit.poi.latitude, hit.poi.longitude);
    DateTime? first;
    for (final hazard in dangers) {
      final arrives = arrivalAt(hazard, at);
      if (arrives != null && (first == null || arrives.isBefore(first))) first = arrives;
    }
    if (first != null && first.isAfter(now.add(outlookHorizon))) first = null;
    final ready = now.add(Duration(minutes: headStart + hit.meters ~/ metersPerMinute));
    if (first == null || first.isAfter(ready)) result.add((hit: hit, arrives: first));
  }
  return result;
}

/// The dial's rim where only the air or the weather is the matter: amber
/// through air that harms everybody and through a dangerous warning, red
/// through hazardous air and the hours to be in shelter.
List<DialSegment> skyRim(AirForecast? air, DateTime now, {List<WeatherAlert> alerts = const []}) {
  const pieces = 48;
  final segments = <DialSegment>[];
  for (var i = 0; i < pieces; i++) {
    final at = now.add(dialTime((i + 0.5) / pieces));
    final ofAir = switch (air?.at(at)?.level) {
      AirLevel.hazardous => DialTone.now,
      final level? when level.harmsEveryone => DialTone.soon,
      _ => DialTone.clear,
    };
    // Only while it lasts: the hours before are the time to get ready in.
    final ofWeather = switch (alerts.where((a) => a.level.turnsPanel && a.activeAt(at))) {
      final now when now.any((a) => a.level == AlertLevel.act) => DialTone.now,
      final now when now.isNotEmpty => DialTone.soon,
      _ => DialTone.clear,
    };
    final tone = ofAir.index > ofWeather.index ? ofAir : ofWeather;
    final to = (i + 1) / pieces;
    if (segments.isNotEmpty && segments.last.tone == tone) {
      segments.last = DialSegment(segments.last.from, to, tone);
    } else {
      segments.add(DialSegment(segments.isEmpty ? 0 : segments.last.to, to, tone));
    }
  }
  return segments;
}

/// How far outside every cloud a place to go has to be. The clouds are
/// estimates: just past the edge of one is no place to send anybody.
const _clearanceMeters = 500.0;

/// The closest place to be safe in that no hazard on the map comes near: a
/// shelter or a clinic, or failing those a shop. Null when nowhere is clear.
/// [where] leaves places out, such as those across a border.
Poi? wayOutFrom(
  LatLng place,
  Iterable<Poi> pois,
  Iterable<Hazard> hazards, {
  required DateTime now,
  bool Function(Poi)? where,
}) {
  final horizon = now.add(outlookHorizon), dangers = hazards.firm.toList();
  for (final kinds in const [
    {PoiCategory.shelter, PoiCategory.medical},
    {PoiCategory.grocery, PoiCategory.bigbox, PoiCategory.hardware},
  ]) {
    final near = [
      for (final poi in pois)
        if (kinds.contains(poi.category) && !poi.forAnimals)
          (poi: poi, meters: distanceMeters(place.latitude, place.longitude, poi.latitude, poi.longitude)),
    ]..sort((a, b) => a.meters.compareTo(b.meters));
    for (final (:poi, meters: _) in near) {
      if (!(where?.call(poi) ?? true)) continue;
      final at = LatLng(poi.latitude, poi.longitude);
      final around = [
        at,
        for (final bearing in const [0.0, 60.0, 120.0, 180.0, 240.0, 300.0])
          const Distance().offset(at, _clearanceMeters, bearing),
      ];
      final reached = dangers.any((h) => around.any((p) => !(arrivalAt(h, p)?.isAfter(horizon) ?? true)));
      if (!reached) return poi;
    }
  }
  return null;
}

/// "NE", the direction from [from] to [to].
String compassTo(LatLng from, LatLng to) {
  const points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return points[((const Distance().bearing(from, to) + 360 + 22.5) ~/ 45) % 8];
}

/// What to say about a place at [at], from everything that is known about
/// it: the hazards, the air and the official alerts.
({Statement reported, WeatherAlert? lead, Statement says}) homeStatement(
  Outlook outlook,
  DateTime at, {
  required bool here,
  required String Function(DateTime) clock,
  AirForecast? air,
  List<WeatherAlert> weather = const [],
}) {
  final reported = withAir(describe(outlook, at, here: here, clock: clock), air?.at(at), here: here);
  final lead = leadingAlert(weather, at);
  return (
    reported: reported,
    lead: lead,
    says: withWeather(reported, lead, at, now: outlook.now, here: here, clock: clock),
  );
}
