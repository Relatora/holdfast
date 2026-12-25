import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/holdfast_colors.dart';
import '../voice/cues.dart';

/// How each way of telling directions looks on a button.
IconData soundIcon(DriveSound sound) => switch (sound) {
  DriveSound.voice => Icons.volume_up_rounded,
  DriveSound.tones => Icons.music_note_rounded,
  DriveSound.off => Icons.volume_off_rounded,
};

/// Goes round the ways of telling directions: spoken, short sounds, none. It
/// says which one it is now for a moment, as a picture alone could be missed.
class SoundButton extends StatefulWidget {
  const SoundButton({super.key, required this.sound, required this.onChanged, this.wordsOnLeft = false});

  final DriveSound sound;
  final ValueChanged<DriveSound> onChanged;

  /// The button is at the right edge, with the map to the left of it.
  final bool wordsOnLeft;

  static const size = 56.0;

  @override
  State<SoundButton> createState() => _SoundButtonState();
}

class _SoundButtonState extends State<SoundButton> {
  Timer? _hide;

  void _press() {
    widget.onChanged(widget.sound.next);
    _hide?.cancel();
    setState(() => _hide = Timer(const Duration(milliseconds: 1800), () => setState(() => _hide = null)));
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context), sound = widget.sound;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        FloatingActionButton(
          heroTag: 'voice',
          elevation: 2,
          tooltip: '${sound.label}: tap for ${sound.next.label.toLowerCase()}',
          backgroundColor: colors.chrome,
          foregroundColor: colors.onChrome,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          onPressed: _press,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
            child: Icon(soundIcon(sound), key: ValueKey(sound)),
          ),
        ),
        Positioned(
          top: 8,
          bottom: 8,
          left: widget.wordsOnLeft ? null : SoundButton.size + 8,
          right: widget.wordsOnLeft ? SoundButton.size + 8 : null,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _hide == null ? 0 : 1,
              duration: const Duration(milliseconds: 160),
              child: Material(
                color: colors.chrome,
                elevation: 2,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      sound.label,
                      maxLines: 1,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: colors.onChrome),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
