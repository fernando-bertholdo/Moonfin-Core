import '../../preference/user_preferences.dart';
import '../../util/platform_detection.dart';

/// Fork (Home F): the most titles the hero shows. It draws one dot per title,
/// and more than six stops reading as a short reel.
const fHeroMaxSlides = 6;

/// Fork (Home F): whether the F hero draws the media bar. It does on desktop
/// with peek cards on, in place of the Moonfin slideshow and of the banner.
bool homeFHeroTakesOver(UserPreferences prefs) {
  if (PlatformDetection.useMobileUi) return false;
  if (!prefs.get(UserPreferences.homePeekCards)) return false;
  final mode = UserPreferences.normalizeMediaBarMode(
    prefs.get(UserPreferences.mediaBarMode),
  );
  return mode == UserPreferences.mediaBarModeMoonfin ||
      mode == UserPreferences.mediaBarModeBanner;
}
