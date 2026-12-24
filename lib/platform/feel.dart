/// What the app feels like under your thumb.
///
/// One vocabulary for the whole app, so that the same thing always feels
/// the same: a tick for a choice, a tap for a button, a firm press for
/// something started, a confirmation for something done, and a jolt for a
/// warning. The device's own touch feedback setting still has the last word,
/// and a computer feels nothing.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract final class Feel {
  /// Switched off in Settings.
  static bool on = true;

  /// How strong the last one was, and when: a button that also does
  /// something would otherwise buzz twice at once.
  static int _strength = 0;
  static final _since = Stopwatch()..start();

  /// Chosen, or passed a mark on a dial.
  static void tick() => _give(1, HapticFeedback.selectionClick);

  /// A button went down.
  static void tap() => _give(2, HapticFeedback.lightImpact);

  /// Something began: a trip, a search, a menu under your finger.
  static void firm() => _give(3, HapticFeedback.heavyImpact);

  /// It is done: sent, saved, arrived.
  static void done() => _give(4, HapticFeedback.successNotification);

  /// Look now: the big warning, or off the route.
  static void warn() => _give(5, () async {
    await HapticFeedback.errorNotification();
    await Future<void>.delayed(const Duration(milliseconds: 220));
    // The longest there is, and there on phones too old for the one above.
    await HapticFeedback.vibrate();
  });

  static void _give(int strength, Future<void> Function() feedback) {
    if (!on) return;
    if (_since.elapsedMilliseconds < 70 && strength <= _strength) return;
    _strength = strength;
    _since.reset();
    unawaited(feedback());
  }
}

/// Gives every button, tile and chip its tap, by way of the ripple they all
/// share. It comes with the finger's lift, once it is sure to be a tap and
/// not the start of a scroll.
class FeltSplash extends InteractiveInkFeatureFactory {
  const FeltSplash({required this.sparkle});

  /// Android's sparkle, or the plain ripple of everything else.
  final bool sparkle;

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) {
    if (sparkle) {
      return _FeltSparkle(
        controller: controller,
        referenceBox: referenceBox,
        position: position,
        color: color,
        textDirection: textDirection,
        containedInkWell: containedInkWell,
        rectCallback: rectCallback,
        borderRadius: borderRadius,
        customBorder: customBorder,
        radius: radius,
        onRemoved: onRemoved,
      );
    }
    return _FeltRipple(
      controller: controller,
      referenceBox: referenceBox,
      position: position,
      color: color,
      textDirection: textDirection,
      containedInkWell: containedInkWell,
      rectCallback: rectCallback,
      borderRadius: borderRadius,
      customBorder: customBorder,
      radius: radius,
      onRemoved: onRemoved,
    );
  }
}

class _FeltSparkle extends InkSparkle {
  _FeltSparkle({
    required super.controller,
    required super.referenceBox,
    required super.position,
    required super.color,
    required super.textDirection,
    super.containedInkWell,
    super.rectCallback,
    super.borderRadius,
    super.customBorder,
    super.radius,
    super.onRemoved,
  });

  @override
  void confirm() {
    Feel.tap();
    super.confirm();
  }
}

class _FeltRipple extends InkRipple {
  _FeltRipple({
    required super.controller,
    required super.referenceBox,
    required super.position,
    required super.color,
    required super.textDirection,
    super.containedInkWell,
    super.rectCallback,
    super.borderRadius,
    super.customBorder,
    super.radius,
    super.onRemoved,
  });

  @override
  void confirm() {
    Feel.tap();
    super.confirm();
  }
}

/// A switch you can feel, wherever on its row you tap or drag it.
class FeltSwitchTile extends SwitchListTile {
  FeltSwitchTile({
    super.key,
    required super.value,
    required ValueChanged<bool>? onChanged,
    super.secondary,
    super.title,
    super.subtitle,
    super.contentPadding,
    super.dense,
  }) : super(
         onChanged: onChanged == null
             ? null
             : (on) {
                 Feel.tick();
                 onChanged(on);
               },
       );
}
