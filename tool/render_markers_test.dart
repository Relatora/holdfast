/// Renders the hazard markers to an image, not confirmed, half way and
/// confirmed, in each look: a way to see a change to them without a device.
///
///     flutter test tool/render_markers_test.dart
///
/// Writes docs/screenshots/markers.png, which the README shows. Under tool/
/// so the normal test run skips it.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:material_ui/material_ui.dart';

import 'render_panels_test.dart' show loadFonts;

void main() {
  testWidgets('render the markers', (tester) async {
    await tester.runAsync(loadFonts);
    tester.view.physicalSize = const Size(1600, 1320);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    HazardVote vote(String device, [VoteKind kind = VoteKind.confirm]) =>
        HazardVote(deviceId: device, kind: kind, at: now, distanceMeters: 100);
    Hazard report(HazardType type, List<HazardVote> votes) => Hazard(
      id: type.name,
      type: type,
      severity: HazardSeverity.high,
      latitude: 0,
      longitude: 0,
      reportedBy: 'a',
      reportedAt: now,
      votes: votes,
    );
    final states = [
      ('Not confirmed yet', <HazardVote>[]),
      ('One of two', [vote('b')]),
      ('Confirmed', [vote('b'), vote('c')]),
      ('Someone says it is gone', [vote('b'), vote('c'), vote('d', VoteKind.clear)]),
    ];

    Widget row(ThemeData theme, HazardType type) => Theme(
      data: theme,
      child: Builder(
        builder: (context) => ColoredBox(
          color: HoldfastColors.of(context).map.land,
          child: SizedBox(
            height: 220,
            child: Row(
              children: [
                for (final (label, votes) in states)
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Transform.scale(
                          scale: 1.5,
                          child: HazardMarker(
                            hazard: report(type, votes),
                            assessment: assessHazard(report(type, votes), now),
                            animate: false,
                            nightVision: type == HazardType.flood,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(label, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurface)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final picture = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RepaintBoundary(
          key: picture,
          child: Column(
            children: [
              row(AppTheme.light(), HazardType.chemicalSpill),
              row(AppTheme.dark(), HazardType.fire),
              row(AppTheme.nightVision(), HazardType.flood),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      final image = await (picture.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('docs/screenshots/markers.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
