import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard_repository.dart';
import 'drill_weather.dart';
import '../weather/weather_service.dart';
import '../home/home_screen.dart';
import 'drill_look.dart';
import 'training_controller.dart';

/// Below the status bar, clear of the tape: where the bar of a drill goes.
const drillBarTop = 10.0;

/// The real map screen, fed by a drill's sandbox and pushed down below the
/// drill's bar.
///
/// It gets its own Navigator *under* the sandbox provider: bottom sheets
/// (report, details, hazards list) open on the nearest Navigator and inherit
/// from its context, so with the app's root Navigator they would read the
/// real repository, and practice reports would land on the real map.
class DrillMap extends StatelessWidget {
  const DrillMap({
    super.key,
    required this.controller,
    required this.navigator,
    required this.center,
    required this.closestZoom,
    this.observers = const [],
    this.onFocusMode,
  });

  final TrainingController controller;
  final GlobalKey<NavigatorState> navigator;
  final LatLng center;

  /// The map's usual opening zoom; a scenario may start further out.
  final double closestZoom;
  final List<NavigatorObserver> observers;
  final ValueChanged<bool>? onFocusMode;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(top: media.padding.top + drillBarTop + DrillBar.height)),
      child: ChangeNotifierProvider<HazardRepository>.value(
        value: controller.sandbox,
        child: ChangeNotifierProvider<WeatherAlerts>(
          create: (context) => DrillWeather(controller.alerts, settings: context.read(), gate: context.read()),
          child: Navigator(
            key: navigator,
            observers: observers,
            onGenerateRoute: (_) => MaterialPageRoute(
              builder: (_) => HomeScreen(
                training: true,
                openingAt: center,
                openingZoom: controller.scenario.openingZoom(
                  latitude: center.latitude,
                  halfScreen: media.size.shortestSide / 2,
                  closest: closestZoom,
                ),
                onFocusMode: onFocusMode,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
