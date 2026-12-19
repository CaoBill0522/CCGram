import 'package:flutter/material.dart';

/// The app's icon and name, drawn right where the camera cutout is: the Dynamic
/// Island or the notch covers it on the phone, and a screenshot, which has no
/// cutout, shows it. Phones without a cutout, and landscape, get nothing.
class CutoutMark extends StatelessWidget {
  const CutoutMark({super.key});

  /// What the mark needs: narrower than the smallest Dynamic Island.
  static const _width = 76.0;
  static const _height = 16.0;

  /// Where the middle of the cutout is, from the top, or null when there is none.
  static double? cutoutCentre(MediaQueryData media) {
    final top = media.padding.top;
    if (media.orientation != Orientation.portrait || media.size.shortestSide > 500) return null;
    // The Dynamic Island sits under the top of a status bar 59 to 62 tall.
    if (top >= 54) return top - 29.5;
    // The notch: from the very top, about 30 tall.
    if (top >= 40) return 15.5;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final centre = cutoutCentre(MediaQuery.of(context));
    if (centre == null) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.9);
    return Positioned(
      top: centre - _height / 2,
      left: 0,
      right: 0,
      height: _height,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Center(
            child: SizedBox(
              width: _width,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3.5),
                    child: Image.asset('assets/brand/icons/default.png', width: 14, height: 14, filterQuality: FilterQuality.medium),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'CCGram',
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 11.5, height: 1, fontWeight: FontWeight.w700, letterSpacing: 0.1, color: color, decoration: TextDecoration.none),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
