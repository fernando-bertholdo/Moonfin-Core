import 'package:flutter/foundation.dart';

/// Fork (Mac consumption): whether Home's slow decorative motion is on hold.
///
/// The hero's auto advance and its filling dot, the scenes that featured and
/// spotlight cards cycle through and their slow zoom all keep the app drawing
/// frames. On a desktop that is wasted work while the window is behind other
/// windows, so Home holds them while its window doesn't have focus and lets
/// them carry on where they stopped when it gets focus back. Nothing else
/// (playback, navigation, loading) looks at this.
class AmbientMotion {
  AmbientMotion._();

  /// True while the motion should hold still.
  static final ValueNotifier<bool> held = ValueNotifier<bool>(false);
}
