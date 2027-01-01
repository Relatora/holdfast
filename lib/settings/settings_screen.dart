import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../account/account_service.dart';
import '../account/delete_account_page.dart';
import '../arrange/arrange_screens.dart';
import '../hazards/hazard_repository.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../hazards/demo_hazards.dart';
import '../hazards/wind_service.dart';
import '../links/world_widget.dart';
import '../net/network_gate.dart';
import '../people/blocked_people_screen.dart';
import '../platform/feel.dart';
import '../platform/pointer.dart';
import '../calendar/calendar_trips.dart';
import '../calendar/calendar_view.dart';
import '../car/car_link.dart' show CarLink;
import '../car/car_theme.dart';
import '../navigation/sound_button.dart' show soundIcon;
import '../vehicle/vehicle_sheet.dart';
import '../voice/cues.dart' show DriveSound;
import '../borders/border_note.dart';
import '../placement/search_order.dart';
import '../routing/road_kinds.dart';
import '../routing/usual_way.dart';
import '../legal/legal_text.dart';
import '../legal/legal_view.dart';
import '../notify/notifications.dart';
import '../reputation/my_reporting_screen.dart';
import '../training/training_screen.dart';
import '../theme/app_theme.dart';
import '../theme/app_theme_mode.dart';
import '../theme/choice_row.dart';
import '../theme/switch_theme.dart';
import 'app_settings.dart';
import 'settings_search.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.mapCenter, required this.openMap, required this.onShowWelcome});

  /// Where demo hazards are placed, and the map that says where they can be.
  final LatLng Function() mapCenter;
  final Future<TileArchive?> Function() openMap;
  final VoidCallback onShowWelcome;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _search = TextEditingController();
  final _field = FocusNode(debugLabel: 'Search settings'),
      _page = FocusNode(debugLabel: 'Settings', skipTraversal: true);

  @override
  void dispose() {
    _search.dispose();
    _field.dispose();
    _page.dispose();
    super.dispose();
  }

  void _find() {
    _field.requestFocus();
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
  }

  void _showAll() {
    _search.clear();
    _page.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final sections = [
      SettingsSection('Appearance', [
        Setting(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final mode in AppThemeMode.values)
                  Expanded(
                    child: _ThemeSwatch(mode: mode, selected: settings.themeMode == mode),
                  ),
              ],
            ),
          ),
          also: 'dark light mode night vision red theme colours colors look',
        ),
      ]),
      if (WorldWidget.supported)
        SettingsSection('Home screen widgets', [
          Setting(
            _WidgetTile(
              HomeWidget.world,
              icon: Icons.public_rounded,
              title: 'World watch',
              about:
                  'A globe that turns to the biggest events in the world. It checks about every half hour, so it can\'t '
                  'replace a warning.',
            ),
            also: 'android home screen add world watch',
          ),
          Setting(
            _WidgetTile(
              HomeWidget.report,
              icon: Icons.add_alert_rounded,
              title: 'Quick report',
              about: 'What you report most, one tap away. It is sent when you press Report.',
            ),
            also: 'android home screen add quick report',
          ),
          Setting(
            _WidgetTile(
              HomeWidget.nearest,
              icon: Icons.radar_rounded,
              title: 'Nearest help',
              about: 'The nearest medical help, water, shelter and more on your maps, with no signal.',
            ),
            also: 'android home screen add nearest help',
          ),
        ]),
      // A browser gets every map from the server as it goes, so there is
      // nothing to offer offline.
      if (kIsWeb)
        SettingsSection('In a browser', [
          Setting(
            const ListTile(
              leading: Icon(Icons.public_rounded),
              title: Text('This needs the internet'),
              subtitle: Text(
                'Maps are not kept here, so nothing works without a connection. Nor does it warn you while it is '
                'closed. For that, and for Android Auto and widgets, install the app on your phone or PC.',
              ),
            ),
            also: 'offline web browser install app android auto widgets notifications',
          ),
        ])
      else
        SettingsSection('Connection', [
          Setting(
            FeltSwitchTile(
              secondary: Icon(settings.offlineMode ? Icons.airplanemode_active_rounded : Icons.wifi_rounded),
              title: const Text('Offline mode'),
              subtitle: Text(
                settings.offlineMode
                    ? 'Holdfast uses no network. Your maps work as usual; reports wait on this '
                          'device and send when you turn this off.'
                    : 'Keep Holdfast off the network entirely, to save battery or data. '
                          'Maps on this device keep working.',
              ),
              value: settings.offlineMode,
              onChanged: (value) => settings.offlineMode = value,
            ),
            also: 'airplane internet network data',
          ),
          Setting(
            FeltSwitchTile(
              secondary: const Icon(Icons.public_rounded),
              title: const Text('Show the world beyond your maps'),
              subtitle: const Text(
                'Online, the map streams from Protomaps (protomaps.com) wherever you have no downloaded map, '
                'with your saved areas outlined. Saved areas always come from this device.',
              ),
              value: settings.streamWorld,
              // Offline mode streams nothing, whatever this says.
              onChanged: settings.offlineMode ? null : (value) => settings.streamWorld = value,
            ),
            also: 'online streaming protomaps',
          ),
          Setting(
            FeltSwitchTile(
              secondary: const Icon(Icons.system_update_alt_rounded),
              title: const Text('Update maps on Wi-Fi'),
              subtitle: Text(
                isDesktop
                    ? 'By themselves while Holdfast is open, also by cable. Never on a metered connection.'
                    : 'By themselves while Holdfast is open. Never on mobile data or somebody’s hotspot, '
                          'and not during a trip.',
              ),
              value: settings.updateMapsOnWifi,
              onChanged: settings.offlineMode ? null : (value) => settings.updateMapsOnWifi = value,
            ),
            also: 'automatic download wifi',
          ),
          Setting(
            ListTile(
              leading: Icon(
                settings.updateNotices == UpdateNoticeFrequency.never
                    ? Icons.notifications_off_outlined
                    : Icons.notifications_active_outlined,
              ),
              title: const Text('Map update notifications'),
              subtitle: Text(
                '${settings.updateNotices.label}. Checked when Holdfast starts and every 6 hours while it runs, '
                'never in offline mode.',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _chooseUpdateNotices(context, settings),
            ),
            also: 'notices alerts',
          ),
        ]),
      if (context.read<CalendarTrips?>() case final calendar? when CalendarTrips.supported)
        SettingsSection('Calendar', [
          Setting(
            CalendarSettings(calendar: calendar),
            also: 'tell me when to leave appointments events reminders look up places online exact',
          ),
        ]),
      SettingsSection('How you travel', [
        Setting(
          RadioGroup<UsualWay>(
            groupValue: settings.usualWay,
            onChanged: (way) => settings.usualWay = way ?? UsualWay.automatic,
            child: Column(
              children: [
                for (final way in UsualWay.values)
                  RadioListTile(value: way, title: Text(way.label), subtitle: Text(way.description)),
              ],
            ),
          ),
          also: [
            for (final way in UsualWay.values) '${way.label} ${way.description}',
            'default mode car walk bike train transport',
          ].join(' '),
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.local_parking_rounded),
            title: const Text('Pick the closest parking first'),
            subtitle: const Text(
              'A drive is set up to the parking with the shortest walk. '
              'You can still pick the door or another one before you press Go.',
            ),
            value: settings.parkFirst,
            onChanged: (value) => settings.parkFirst = value,
          ),
          also: 'car park lot',
        ),
        for (final (kind, icon, about) in const [
          (RoadKind.toll, Icons.toll_rounded, 'Where the map knows that a road costs money.'),
          (RoadKind.highway, Icons.add_road_rounded, 'Motorways and freeways. It takes longer.'),
          (RoadKind.ferry, Icons.directions_boat_rounded, 'By car, by bike and on foot.'),
        ])
          Setting(
            FeltSwitchTile(
              secondary: Icon(icon),
              title: Text('Keep off ${kind.label.toLowerCase()}'),
              subtitle: Text('$about Where there is no other way it is still used, and the directions say so.'),
              value: settings.keepOff.contains(kind),
              onChanged: (value) => settings.setKeepOff(kind, value),
            ),
            also: 'avoid no tolls motorway freeway boat pay without',
          ),
      ]),
      SettingsSection('Search', [
        Setting(
          RadioGroup<SearchOrder>(
            groupValue: settings.searchOrder,
            onChanged: (order) => settings.searchOrder = order ?? SearchOrder.myCountry,
            child: Column(
              children: [
                for (final order in SearchOrder.values)
                  RadioListTile(value: order, title: Text(order.label), subtitle: Text(order.description)),
              ],
            ),
          ),
          also: [
            for (final order in SearchOrder.values) '${order.label} ${order.description}',
            'country closest first distance results',
          ].join(' '),
        ),
      ]),
      SettingsSection('Borders', [
        Setting(
          RadioGroup<BorderChoice>(
            groupValue: settings.borders,
            onChanged: (choice) => settings.borders = choice ?? BorderChoice.ask,
            child: Column(
              children: [
                for (final choice in BorderChoice.values)
                  RadioListTile(value: choice, title: Text(choice.label), subtitle: Text(choice.description)),
              ],
            ),
          ),
          also: [
            for (final choice in BorderChoice.values) '${choice.label} ${choice.description}',
            'cross border country hospital',
          ].join(' '),
        ),
      ]),
      SettingsSection('The world', [
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.waves_rounded),
            title: const Text('Ocean currents'),
            subtitle: const Text(
              'Moving lines on the globe show how the sea flows. '
              'The layers button there hides or shows them until you close Holdfast.',
            ),
            value: settings.oceanCurrents ?? true,
            onChanged: (value) => settings.oceanCurrents = value,
          ),
          also: 'sea sailing globe',
        ),
        if (isDesktop)
          Setting(
            FeltSwitchTile(
              secondary: const Icon(Icons.public_rounded),
              title: const Text('Start with the whole world'),
              subtitle: const Text('In a wide window, Holdfast opens on the globe. Off, it opens on your own map.'),
              value: settings.startWithWorld,
              onChanged: (value) => settings.startWithWorld = value,
            ),
            also: 'globe command centre startup',
          ),
      ]),
      SettingsSection('Power & motion', [
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.battery_saver_rounded),
            title: const Text('Battery saver'),
            subtitle: const Text('Turns off pulsing markers and other decorative animation.'),
            value: settings.batterySaver,
            onChanged: (value) => settings.batterySaver = value,
          ),
          also: 'animation motion power',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.wb_twilight_rounded),
            title: const Text('Show the intro on start'),
            subtitle: const Text(
              'What Holdfast is for, and the tour until you have taken it. It stays until you continue.',
            ),
            value: settings.showIntro,
            onChanged: (value) => settings.showIntro = value,
          ),
          also: 'welcome splash start tour',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.threed_rotation_rounded),
            title: const Text('Tilt the map while driving'),
            subtitle: const Text('Shows more of the road ahead. Battery saver keeps the map flat.'),
            value: settings.tiltedDriving && !settings.batterySaver,
            onChanged: settings.batterySaver ? null : (value) => settings.tiltedDriving = value,
          ),
          also: '3d perspective flat driving',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.directions_car_filled_rounded),
            title: const Text('Your vehicle'),
            subtitle: Text('${settings.vehicle.label}, ${settings.vehicleColor.label.toLowerCase()}'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showVehicleSheet(context),
          ),
          also: 'car truck van motorbike arrow colour color',
        ),
        if (CarLink.supported)
          Setting(
            ListTile(
              leading: const Icon(Icons.palette_rounded),
              title: const Text('Colours in the car'),
              subtitle: Text(switch (settings.carLight) {
                CarLight.car => '${settings.carTheme.label}, on Android Auto',
                CarLight.light => '${settings.carTheme.label}, always light, on Android Auto',
                CarLight.dark => '${settings.carTheme.label}, always dark, on Android Auto',
              }),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showCarThemeSheet(context),
            ),
            also: 'android auto theme colors sunny gold dark light night day mode',
          ),
        Setting(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: Icon(soundIcon(settings.driveSound)),
                title: const Text('Directions out loud'),
                subtitle: Text(switch (settings.driveSound) {
                  DriveSound.voice =>
                    'Turns, stop signs and hazards ahead, in the voice of this device. Works offline.',
                  DriveSound.tones =>
                    'A few notes instead of words: down for left, up for right, two knocks for a stop sign.',
                  DriveSound.off => 'Nothing is heard. The screen still shows it all.',
                }),
              ),
              Padding(
                // Under the words where there is room, and from the edge on a
                // phone, where three answers need all of its width.
                padding: EdgeInsets.fromLTRB(MediaQuery.sizeOf(context).width < 500 ? 16 : 56, 2, 16, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ChoiceRow(
                    options: {
                      for (final (sound, label) in const [
                        (DriveSound.voice, 'Voice'),
                        (DriveSound.tones, 'Sounds'),
                        (DriveSound.off, 'Silent'),
                      ])
                        sound: (label, soundIcon(sound)),
                    },
                    selected: settings.driveSound,
                    onSelected: (sound) => settings.driveSound = sound,
                  ),
                ),
              ),
            ],
          ),
          also: 'directions out loud voice sound sounds silent mute quiet volume speech spoken navigation',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.traffic_rounded),
            title: const Text('Nudge before traffic lights'),
            subtitle: const Text('On a trip by car: a small sign and one soft note, a few seconds ahead.'),
            value: settings.nudgeAtLights,
            onChanged: (value) => settings.nudgeAtLights = value,
          ),
          also: 'stop signs warning sound',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.speed_rounded),
            title: const Text('Share how fast the road is'),
            subtitle: const Text(
              'On a trip by car, so that others see where it is slow. Without your name or your trip.',
            ),
            value: settings.shareSpeed ?? false,
            onChanged: (value) => settings.shareSpeed = value,
          ),
          also: 'traffic speed privacy',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.zoom_in_rounded),
            title: const Text('Zoom buttons on the map'),
            subtitle: const Text('Handy with gloves. Without them, pinch or double-tap to zoom.'),
            value: settings.zoomButtons,
            onChanged: (value) => settings.zoomButtons = value,
          ),
          also: 'plus minus gloves',
        ),
        if (!isDesktop)
          Setting(
            FeltSwitchTile(
              secondary: const Icon(Icons.vibration_rounded),
              title: const Text('Touch feedback'),
              subtitle: const Text('Feel buttons, dials and warnings. Your phone\'s own setting comes first.'),
              value: settings.touchFeedback,
              onChanged: (value) => settings.touchFeedback = value,
            ),
            also: 'vibration vibrate haptic',
          ),
      ]),
      SettingsSection('Hazards', [
        Setting(
          ListTile(
            leading: const Icon(Icons.school_rounded),
            title: const Text('Training'),
            subtitle: const Text('Practise with pretend emergencies on your own map. Nothing is real or sent.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrainingScreen())),
          ),
          also: 'drill drills practice scenarios',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.military_tech_rounded),
            title: const Text('My reporting'),
            subtitle: const Text('Your rank, how much your reports count, and achievements.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyReportingScreen())),
          ),
          also: 'achievements rank points reputation',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.air_rounded),
            title: const Text('Fetch wind for hazards'),
            subtitle: const Text(
              'When online, Holdfast asks Open-Meteo for the wind where fires and leaks are, so their smoke has a '
              'cloud on the map, and for the bomb you play with in Training. A day of it is kept for when you are '
              'offline. Only the place, rounded to about 11 km, is sent.',
            ),
            value: settings.fetchWind,
            onChanged: (value) => settings.fetchWind = value,
          ),
          also: 'smoke weather',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.masks_rounded),
            title: const Text('Show air quality'),
            subtitle: const Text(
              'When online, asks Open-Meteo about the air where you are looking, rounded to about 11 km. '
              'The next day of it stays on this device.',
            ),
            value: settings.fetchAir,
            onChanged: (value) => settings.fetchAir = value,
          ),
          also: 'smoke pollution aqi weather',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.thunderstorm_rounded),
            title: const Text('Weather alerts'),
            subtitle: const Text(
              'Official alerts for Canada and the United States, checked every five minutes while Holdfast is open. '
              'Also emergencies that aren\'t the weather: a chemical cloud, or an order to get inside or get out. When '
              'online, asks Environment Canada or the US National Weather Service about where you are, or where you '
              'are looking, rounded to about 1 km. Canada\'s emergencies come from Alert Ready, which isn\'t told where '
              'you are.',
            ),
            value: settings.weatherAlerts,
            onChanged: (value) => settings.weatherAlerts = value,
          ),
          also: 'warnings storm tornado notifications emergency alert ready naad civil amber',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.flare_rounded),
            title: const Text('Solar storms'),
            subtitle: const Text(
              'Coronal mass ejections (CMEs) that can cut the power and throw GPS off, anywhere on Earth, with a '
              'three-day forecast. From NOAA, which isn\'t told where you are.',
            ),
            value: settings.solarAlerts,
            onChanged: (value) => settings.solarAlerts = value,
          ),
          also: 'cme geomagnetic space weather sun',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.factory_rounded),
            title: const Text('Nuclear power stations'),
            subtitle: const Text(
              'Official warnings about a plant in trouble, or radiation, for Canada and the United States. Asks the '
              'US National Weather Service in the same way as the weather alerts, and Canada\'s Alert Ready.',
            ),
            value: settings.nuclearAlerts,
            onChanged: (value) => settings.nuclearAlerts = value,
          ),
          also: 'radiation radioactive reactor plant meltdown fallout warnings notifications',
        ),
        Setting(
          FeltSwitchTile(
            secondary: const Icon(Icons.hourglass_top_rounded),
            title: const Text('Show unconfirmed reports'),
            subtitle: const Text('Other people\'s reports that nobody has confirmed yet. Your own always show.'),
            value: settings.showUnverifiedHazards,
            onChanged: (value) => settings.showUnverifiedHazards = value,
          ),
          also: 'unverified filter',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.dashboard_customize_rounded),
            title: const Text('Report buttons'),
            subtitle: const Text('Put what you report most on the first screen, usually and while driving.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openScreen(context, const ArrangeReportsScreen()),
          ),
          also: 'arrange order quick',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.swap_vert_rounded),
            title: const Text('Order of hazards'),
            subtitle: const Text('Which kinds come first in the Hazards list.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openScreen(context, const ArrangeHazardsScreen()),
          ),
          also: 'arrange sort list',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.person_off_rounded),
            title: const Text('Blocked people'),
            subtitle: Text(switch (context.watch<HazardRepository>().blockedPeople.length) {
              0 => 'Nobody. You can block somebody from one of their reports.',
              1 => 'You don\'t see the reports of 1 person.',
              final n => 'You don\'t see the reports of $n people.',
            }),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openScreen(context, const BlockedPeopleScreen()),
          ),
          also: 'block users unblock',
        ),
        Setting(
          DemoHazardTiles(mapCenter: widget.mapCenter, openMap: widget.openMap),
          also: 'add remove demo hazards pretend test example',
        ),
      ]),
      SettingsSection('Help', [
        Setting(
          ListTile(
            leading: const Icon(Icons.style_rounded),
            title: const Text('Take the tour'),
            onTap: () {
              Navigator.pop(context);
              widget.onShowWelcome();
            },
          ),
          also: 'welcome guide how to intro',
        ),
      ]),
      SettingsSection('About', [
        Setting(
          ListTile(
            leading: const Icon(Icons.handshake_rounded),
            title: const Text('Terms of use'),
            subtitle: switch (context.read<AppSettings>().termsAgreedAt) {
              final at? => Text('You agreed on ${MaterialLocalizations.of(context).formatMediumDate(at.toLocal())}.'),
              null => null,
            },
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openScreen(context, const LegalScreen(LegalDocument.terms)),
          ),
          also: 'legal agreement',
        ),
        Setting(
          ListTile(
            leading: const Icon(Icons.lock_rounded),
            title: const Text('Privacy'),
            subtitle: const Text('What stays on your device, and what is sent.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openScreen(context, const LegalScreen(LegalDocument.privacy)),
          ),
          also: 'data location legal',
        ),
        if (context.read<AccountService?>() case final service?)
          Setting(
            ListTile(
              leading: const Icon(Icons.person_remove_rounded),
              title: const Text('Delete your account'),
              subtitle: const Text('What is deleted, what stays, and how.'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openScreen(context, DeleteAccountPage(service: service)),
            ),
            also: 'remove sign in login',
          ),
      ]),
    ];

    final wide = MediaQuery.sizeOf(context).width >= 700;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _find,
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _search.text.isEmpty ? Navigator.maybePop(context) : _showAll(),
      },
      child: Focus(
        focusNode: _page,
        autofocus: true,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: 'Settings',
          child: Scaffold(
            appBar: AppBar(
              // The field is no heading; the page has its name from [Semantics].
              excludeHeaderSemantics: true,
              // Room for large letters.
              toolbarHeight: 40 + MediaQuery.textScalerOf(context).scale(24),
              titleSpacing: 0,
              title: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  children: [
                    if (wide) const Padding(padding: EdgeInsets.only(right: 24), child: Text('Settings')),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: SettingsSearchField(controller: _search, focus: _field),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            body: ValueListenableBuilder(
              valueListenable: _search,
              builder: (context, typed, _) {
                final found = SettingsFound.of(typed.text, sections);
                return ListView(
                  // From the top again for each search, and back where you were after it.
                  key: PageStorageKey(found == null ? 'all' : typed.text),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(bottom: 32),
                  children: found == null ? [..._parts(sections), const _About()] : _results(found, typed.text.trim()),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _parts(List<SettingsSection> sections) => [
    for (final section in sections) ...[_Header(section.title), for (final setting in section.settings) setting.child],
  ];

  List<Widget> _results(SettingsFound found, String typed) {
    final text = Theme.of(context).textTheme;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        // A screen reader says it as you type.
        child: Semantics(
          liveRegion: true,
          child: Text(switch (found.count) {
            0 => 'No setting has to do with “$typed”.',
            1 => '1 setting found',
            final n => '$n settings found',
          }, style: found.count == 0 ? text.titleMedium : text.bodyMedium),
        ),
      ),
      ..._parts(found.named),
      if (found.mentioned.isNotEmpty && found.named.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
          child: Text('These mention it too', style: text.titleMedium),
        ),
      ..._parts(found.mentioned),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: _showAll, child: const Text('Show all settings')),
        ),
      ),
    ];
  }
}

/// Whose it is, and what it is made of.
class _About extends StatelessWidget {
  const _About();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          'Holdfast is an emergency map. © 2026 Amr Abdallah, all rights reserved. Map data © OpenStreetMap '
          'contributors (ODbL). Basemaps by Protomaps. Hazard reports come from '
          'people like you and can be wrong: always follow local authorities.',
          style: theme.textTheme.bodySmall,
        ),
      ),
    );
  }
}

/// Puts the demo hazards on the map, and takes them off again.
class DemoHazardTiles extends StatefulWidget {
  const DemoHazardTiles({super.key, required this.mapCenter, required this.openMap});

  final LatLng Function() mapCenter;
  final Future<TileArchive?> Function() openMap;

  @override
  State<DemoHazardTiles> createState() => _DemoHazardTilesState();
}

class _DemoHazardTilesState extends State<DemoHazardTiles> {
  bool _placing = false;

  Future<void> _add() async {
    final repo = context.read<HazardRepository>();
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final center = widget.mapCenter();
    final gate = context.read<NetworkGate?>();
    final wantsWind = context.read<AppSettings>().fetchWind && (gate?.online ?? true);
    setState(() => _placing = true);
    var placed = const <(DemoHazard, LatLng)>[];
    try {
      final map = await widget.openMap().timeout(_patience);
      if (map != null) placed = await placeDemoHazards(map, center).timeout(_patience);
    } catch (_) {
      // The streamed map couldn't be read: the same as none.
    }
    // The real wind where they stand, so the demo smoke goes the way today's
    // does. Offline, or when it doesn't come, the repository makes one up.
    final wind = placed.isEmpty || !wantsWind
        ? null
        : await windFor(gate, center, null).timeout(const Duration(seconds: 5), onTimeout: () => null);
    if (placed.isNotEmpty) await repo.addDemoHazards(placed, wind: wind);
    if (!mounted) return;
    setState(() => _placing = false);
    if (placed.isNotEmpty) Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 8),
        content: Text(
          placed.isEmpty
              ? 'There are no roads on the map here to put them on. Move the map over a town and try again.'
              : '${placed.length} demo hazard${placed.length == 1 ? '' : 's'} on the map. They aren\'t real.',
        ),
        action: placed.isEmpty ? null : SnackBarAction(label: 'Remove', onPressed: repo.removeDemoHazards),
      ),
    );
  }

  /// A slow connection gets this long to send the few tiles it takes.
  static const _patience = Duration(seconds: 15);

  @override
  Widget build(BuildContext context) {
    final there = context.watch<HazardRepository>().demoHazards.length;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.science_outlined),
          title: Text(there == 0 ? 'Add demo hazards' : 'Place the demo hazards again'),
          subtitle: const Text(
            'A few pretend hazards on roads around the middle of the map, to see how they look. '
            'They stay on this device.',
          ),
          trailing: _placing ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator()) : null,
          enabled: !_placing,
          onTap: _add,
        ),
        if (there > 0)
          ListTile(
            leading: const Icon(Icons.layers_clear_rounded),
            title: const Text('Remove demo hazards'),
            subtitle: Text(there == 1 ? '1 is on your map' : '$there are on your map'),
            enabled: !_placing,
            onTap: context.read<HazardRepository>().removeDemoHazards,
          ),
      ],
    );
  }
}

/// Lets the user pick how often to hear about newer maps. Picking anything
/// but Never asks for notification permission where the system needs it.
Future<void> _chooseUpdateNotices(BuildContext context, AppSettings settings) async {
  final chosen = await showModalBottomSheet<UpdateNoticeFrequency>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Text('Tell me about newer maps', style: Theme.of(context).textTheme.titleLarge),
          ),
          for (final option in UpdateNoticeFrequency.values)
            ListTile(
              leading: Icon(
                option == settings.updateNotices ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: option == settings.updateNotices ? Theme.of(context).colorScheme.primary : null,
              ),
              title: Text(option.label),
              subtitle: Text(option.description),
              onTap: () => Navigator.pop(context, option),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (chosen == null) return;
  settings.updateNotices = chosen;
  if (chosen != UpdateNoticeFrequency.never && context.mounted) {
    settings.notificationPermissionAsked = true;
    await context.read<Notifications?>()?.requestPermission();
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

/// A miniature preview of a palette; tapping it switches with the reveal.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.mode, required this.selected});

  final AppThemeMode mode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final brightness = MediaQuery.platformBrightnessOf(context);
    final preview = switch (resolveThemeMode(mode, brightness)) {
      AppThemeMode.dark => AppTheme.dark(),
      AppThemeMode.nightVision => AppTheme.nightVision(),
      _ => AppTheme.light(),
    }.colorScheme;
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          final box = context.findRenderObject()! as RenderBox;
          switchTheme(context, mode, box.localToGlobal(box.size.center(Offset.zero)));
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2.5 : 1),
          ),
          child: Column(
            children: [
              Container(
                height: 54,
                decoration: BoxDecoration(color: preview.surface, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircleAvatar(radius: 9, backgroundColor: preview.primary),
                    const SizedBox(width: 6),
                    CircleAvatar(radius: 6, backgroundColor: preview.secondary),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(mode.label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// Puts a widget on the phone's home screen, or says how to.
class _WidgetTile extends StatelessWidget {
  const _WidgetTile(this.widget, {required this.icon, required this.title, required this.about});

  final HomeWidget widget;
  final IconData icon;
  final String title, about;

  Future<void> _add(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await WorldWidget.canAdd() && await WorldWidget.add(widget)) return; // Android asks where from here.
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          persist: false,
          duration: Duration(seconds: 10),
          content: Text('Touch and hold an empty spot on your home screen, choose Widgets, and look for Holdfast.'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(about),
    trailing: const Icon(Icons.add_rounded),
    onTap: () => _add(context),
  );
}
