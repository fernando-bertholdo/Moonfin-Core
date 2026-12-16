import 'package:flutter/services.dart';

import 'dpad_keys.dart';

/// Runs [action] now, or once a Back key held right now comes back up.
///
/// Android follows Back's key up with a system back, so a screen that closes
/// itself on the key down has to stay until the key comes up, or that back
/// lands on the page below and closes it as well. The key up is marked handled
/// so it can't raise another back, and the returned callback drops a wait that
/// hasn't finished.
///
/// [wait] false runs [action] now even with a Back key down. Desktops send no
/// system back after the key up, and macOS drops the Escape key up when that
/// Escape takes the window out of fullscreen, so the keyboard keeps reporting
/// Escape as held and a wait there would never end.
VoidCallback runAfterBackKeyUp(VoidCallback action, {bool wait = true}) {
  if (!wait ||
      !HardwareKeyboard.instance.logicalKeysPressed.any((k) => k.isBackKey)) {
    action();
    return () {};
  }
  bool onKey(KeyEvent event) {
    if (event is! KeyUpEvent || !event.logicalKey.isBackKey) return false;
    HardwareKeyboard.instance.removeHandler(onKey);
    action();
    return true;
  }

  HardwareKeyboard.instance.addHandler(onKey);
  return () => HardwareKeyboard.instance.removeHandler(onKey);
}
