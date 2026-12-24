import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/training/blast_lab.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own letters: the test font's are far wider.
Future<void> _loadBarlow() async {
  final loader = FontLoader('Barlow');
  for (final f in Directory('assets/fonts').listSync(recursive: true).whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (name.startsWith('Barlow-') && name.endsWith('.ttf')) {
      loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
    }
  }
  await loader.load();
}

void main() {
  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(400, 860),
    double text = 1,
    NuclearDetails? bomb,
  }) async {
    SharedPreferences.setMockInitialValues({'batterySaver': true});
    final settings = await AppSettings.load();
    final regions = RegionStore(client: MockClient((_) async => http.Response('', 503)));
    addTearDown(regions.dispose);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: BlastLab(blast: const LatLng(43, -82), bomb: bomb),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a bigger bomb, or standing closer, changes the odds', (tester) async {
    await show(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('You are'), findsOneWidget);
    // Both pins are on the map from the start, clear of the bar on top of it.
    await tester.pump();
    final bar = tester.getRect(find.text('Tap the map to move'));
    final map = tester.getRect(find.byType(FlutterMap));
    for (final icon in [Icons.brightness_7_rounded, Icons.person_rounded]) {
      final at = tester.getCenter(find.byIcon(icon));
      expect(map.contains(at), isTrue, reason: '$icon at $at');
      expect(at.dy, greaterThan(bar.bottom));
    }
    expect(find.text('Outside'), findsOneWidget);
    expect(find.text('In a house'), findsOneWidget);
    expect(find.text('Under 1 in 100 live'), findsNothing);

    // Every kind is there to pick.
    for (final p in NuclearPreset.values) {
      expect(find.textContaining(p.label), findsOneWidget, reason: p.name);
    }
    final tsar = find.textContaining(NuclearPreset.tsar.label);
    await tester.ensureVisible(tsar);
    await tester.pump();
    await tester.tap(tsar);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('The bomb: 50 Mt of TNT'), findsOneWidget);
    expect(find.text('Under 1 in 100 live'), findsNWidgets(3));
  });

  testWidgets('it fits a small phone in large text, and a wide window', (tester) async {
    await tester.runAsync(_loadBarlow);
    await show(tester, size: const Size(340, 600), text: 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await show(tester, size: const Size(1300, 800));
    expect(tester.takeException(), isNull);
  });
}
