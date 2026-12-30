import 'package:flutter/services.dart' as services;
import '../protocol/bvdkkh_remote_protocol.dart';

/// Maps Flutter keyboard events (LogicalKeyboardKey) to BvdkkhKeyEvent messages.
class KeyMapper {
  static final Map<services.LogicalKeyboardKey, BvdkkhControlKey>
      _keyToControlKey = {
    services.LogicalKeyboardKey.altLeft: BvdkkhControlKey.alt,
    services.LogicalKeyboardKey.altRight: BvdkkhControlKey.rAlt,
    services.LogicalKeyboardKey.backspace: BvdkkhControlKey.backspace,
    services.LogicalKeyboardKey.capsLock: BvdkkhControlKey.capsLock,
    services.LogicalKeyboardKey.controlLeft: BvdkkhControlKey.control,
    services.LogicalKeyboardKey.controlRight: BvdkkhControlKey.rControl,
    services.LogicalKeyboardKey.delete: BvdkkhControlKey.delete,
    services.LogicalKeyboardKey.arrowDown: BvdkkhControlKey.downArrow,
    services.LogicalKeyboardKey.end: BvdkkhControlKey.end,
    services.LogicalKeyboardKey.escape: BvdkkhControlKey.escape,
    services.LogicalKeyboardKey.f1: BvdkkhControlKey.f1,
    services.LogicalKeyboardKey.f2: BvdkkhControlKey.f2,
    services.LogicalKeyboardKey.f3: BvdkkhControlKey.f3,
    services.LogicalKeyboardKey.f4: BvdkkhControlKey.f4,
    services.LogicalKeyboardKey.f5: BvdkkhControlKey.f5,
    services.LogicalKeyboardKey.f6: BvdkkhControlKey.f6,
    services.LogicalKeyboardKey.f7: BvdkkhControlKey.f7,
    services.LogicalKeyboardKey.f8: BvdkkhControlKey.f8,
    services.LogicalKeyboardKey.f9: BvdkkhControlKey.f9,
    services.LogicalKeyboardKey.f10: BvdkkhControlKey.f10,
    services.LogicalKeyboardKey.f11: BvdkkhControlKey.f11,
    services.LogicalKeyboardKey.f12: BvdkkhControlKey.f12,
    services.LogicalKeyboardKey.home: BvdkkhControlKey.home,
    services.LogicalKeyboardKey.arrowLeft: BvdkkhControlKey.leftArrow,
    services.LogicalKeyboardKey.metaLeft: BvdkkhControlKey.meta,
    services.LogicalKeyboardKey.metaRight: BvdkkhControlKey.rMeta,
    services.LogicalKeyboardKey.pageDown: BvdkkhControlKey.pageDown,
    services.LogicalKeyboardKey.pageUp: BvdkkhControlKey.pageUp,
    services.LogicalKeyboardKey.enter: BvdkkhControlKey.enter,
    services.LogicalKeyboardKey.numpadEnter: BvdkkhControlKey.numpadEnter,
    services.LogicalKeyboardKey.arrowRight: BvdkkhControlKey.rightArrow,
    services.LogicalKeyboardKey.shiftLeft: BvdkkhControlKey.shift,
    services.LogicalKeyboardKey.shiftRight: BvdkkhControlKey.rShift,
    services.LogicalKeyboardKey.space: BvdkkhControlKey.space,
    services.LogicalKeyboardKey.tab: BvdkkhControlKey.tab,
    services.LogicalKeyboardKey.arrowUp: BvdkkhControlKey.upArrow,
    services.LogicalKeyboardKey.insert: BvdkkhControlKey.insert,
    services.LogicalKeyboardKey.numLock: BvdkkhControlKey.numLock,
    services.LogicalKeyboardKey.scrollLock: BvdkkhControlKey.scrollLock,
    services.LogicalKeyboardKey.pause: BvdkkhControlKey.pause,
    services.LogicalKeyboardKey.printScreen: BvdkkhControlKey.printScreen,
    services.LogicalKeyboardKey.contextMenu: BvdkkhControlKey.appsMenu,
    services.LogicalKeyboardKey.numpad0: BvdkkhControlKey.numpad0,
    services.LogicalKeyboardKey.numpad1: BvdkkhControlKey.numpad1,
    services.LogicalKeyboardKey.numpad2: BvdkkhControlKey.numpad2,
    services.LogicalKeyboardKey.numpad3: BvdkkhControlKey.numpad3,
    services.LogicalKeyboardKey.numpad4: BvdkkhControlKey.numpad4,
    services.LogicalKeyboardKey.numpad5: BvdkkhControlKey.numpad5,
    services.LogicalKeyboardKey.numpad6: BvdkkhControlKey.numpad6,
    services.LogicalKeyboardKey.numpad7: BvdkkhControlKey.numpad7,
    services.LogicalKeyboardKey.numpad8: BvdkkhControlKey.numpad8,
    services.LogicalKeyboardKey.numpad9: BvdkkhControlKey.numpad9,
    services.LogicalKeyboardKey.numpadAdd: BvdkkhControlKey.numpadAdd,
    services.LogicalKeyboardKey.numpadSubtract: BvdkkhControlKey.numpadSubtract,
    services.LogicalKeyboardKey.numpadMultiply: BvdkkhControlKey.numpadMultiply,
    services.LogicalKeyboardKey.numpadDivide: BvdkkhControlKey.numpadDivide,
    services.LogicalKeyboardKey.numpadDecimal: BvdkkhControlKey.numpadDecimal,
  };

  /// Constructs a list of modifier ControlKeys from current keyboard state.
  static List<BvdkkhControlKey> getModifiers({
    bool alt = false,
    bool ctrl = false,
    bool shift = false,
    bool meta = false,
    BvdkkhControlKey? currentControlKey,
  }) {
    final list = <BvdkkhControlKey>[];
    // A modifier key must NEVER include itself in its own event's modifiers list;
    // otherwise BVĐKKH - Remote server treats it as a temporary modifier, enqueues it
    // in `to_release`, and immediately releases it at the end of legacy_keyboard_mode!
    if (alt &&
        currentControlKey != BvdkkhControlKey.alt &&
        currentControlKey != BvdkkhControlKey.rAlt) {
      list.add(BvdkkhControlKey.alt);
    }
    if (ctrl &&
        currentControlKey != BvdkkhControlKey.control &&
        currentControlKey != BvdkkhControlKey.rControl) {
      list.add(BvdkkhControlKey.control);
    }
    if (shift &&
        currentControlKey != BvdkkhControlKey.shift &&
        currentControlKey != BvdkkhControlKey.rShift) {
      list.add(BvdkkhControlKey.shift);
    }
    if (meta &&
        currentControlKey != BvdkkhControlKey.meta &&
        currentControlKey != BvdkkhControlKey.rMeta) {
      list.add(BvdkkhControlKey.meta);
    }
    return list;
  }

  /// Maps a Flutter KeyEvent to a BVĐKKH - Remote BvdkkhKeyEvent.
  static BvdkkhKeyEvent? mapFlutterKeyEvent(
    services.KeyEvent event, {
    bool alt = false,
    bool ctrl = false,
    bool shift = false,
    bool meta = false,
  }) {
    final isDown =
        event is services.KeyDownEvent || event is services.KeyRepeatEvent;
    final isPress = event is services.KeyRepeatEvent;
    final key = event.logicalKey;
    final currentControlKey = _keyToControlKey[key];

    final modifiers = getModifiers(
      alt: alt,
      ctrl: ctrl,
      shift: shift,
      meta: meta,
      currentControlKey: currentControlKey,
    );

    final proto = BvdkkhKeyEvent(
      down: isDown,
      press: isPress,
      modifiers: modifiers,
    );

    if (currentControlKey != null) {
      proto.controlKey = currentControlKey;
      return proto;
    }

    int? charCode;

    // 1. If Flutter provided a valid printable character
    if (event.character != null && event.character!.isNotEmpty) {
      final code = event.character!.codeUnitAt(0);
      if (code >= 32) {
        charCode = code;
      }
    }

    // 2. Fallback to keyId (ASCII range 32..126) when character is null (e.g. during Ctrl/Alt chords)
    if (charCode == null) {
      final keyId = key.keyId;
      if (keyId >= 32 && keyId <= 126) {
        charCode = keyId;
      } else if (key.keyLabel.length == 1) {
        charCode = key.keyLabel.codeUnitAt(0);
      } else if (key.keyLabel.startsWith('Key ') && key.keyLabel.length == 5) {
        // e.g. "Key A" -> 'a' (code 97)
        charCode = key.keyLabel.substring(4).toLowerCase().codeUnitAt(0);
      } else if (key.keyLabel.startsWith('Digit ') &&
          key.keyLabel.length == 7) {
        // e.g. "Digit 1" -> '1' (code 49)
        charCode = key.keyLabel.substring(6).codeUnitAt(0);
      } else if (key.keyLabel.startsWith('Numpad ') &&
          key.keyLabel.length == 8) {
        // e.g. "Numpad 1" -> '1'
        final char = key.keyLabel.substring(7);
        if (char.length == 1) {
          charCode = char.codeUnitAt(0);
        }
      }
    }

    if (charCode != null) {
      proto.chr = charCode;
      return proto;
    }

    return null;
  }

  /// Generates a list of BvdkkhKeyEvents for a predefined shortcut action.
  static List<BvdkkhKeyEvent> createShortcutEvents(String shortcutKey) {
    final events = <BvdkkhKeyEvent>[];

    switch (shortcutKey.toLowerCase()) {
      case 'ctrl_shift_esc':
        // Task Manager
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.control));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.shift,
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.escape,
            modifiers: [BvdkkhControlKey.control, BvdkkhControlKey.shift]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.escape,
            modifiers: [BvdkkhControlKey.control, BvdkkhControlKey.shift]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.shift,
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.control));
        break;

      case 'win_shift_s':
        // Windows Snipping Tool / Screen Capture (Win + Shift + S)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.shift,
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 's'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta, BvdkkhControlKey.shift]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 's'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta, BvdkkhControlKey.shift]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.shift,
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_i':
        // Windows Settings (Win + I)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'i'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'i'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_x':
        // Windows Quick Link / Power Menu (Win + X)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'x'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'x'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_v':
        // Windows Clipboard History (Win + V)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'v'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'v'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_tab':
        // Windows Task View (Win + Tab)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.tab,
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.tab,
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_l':
      case 'lock_screen':
        // Lock Screen (Win + L)
        events
            .add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.lockScreen));
        events.add(
            BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.lockScreen));
        break;

      case 'win_e':
        // File Explorer (Win + E)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'e'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'e'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_r':
        // Run Dialog (Win + R)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'r'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'r'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win_d':
        // Show Desktop (Win + D)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'd'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'd'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;

      case 'win':
      case 'ctrl_esc':
        // Start Menu / Super key
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        break;


      case 'alt_tab':
        // Switch window
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.alt));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.tab,
            modifiers: [BvdkkhControlKey.alt]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.tab,
            modifiers: [BvdkkhControlKey.alt]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.alt));
        break;

      case 'alt_f4':
        // Close window
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.alt));
        events.add(BvdkkhKeyEvent(
            down: true,
            controlKey: BvdkkhControlKey.f4,
            modifiers: [BvdkkhControlKey.alt]));
        events.add(BvdkkhKeyEvent(
            down: false,
            controlKey: BvdkkhControlKey.f4,
            modifiers: [BvdkkhControlKey.alt]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.alt));
        break;

      case 'ctrl_c':
        // Copy
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.control));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'c'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'c'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.control));
        break;

      case 'ctrl_v':
        // Paste
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.control));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'v'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'v'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.control));
        break;

      case 'ctrl_a':
        // Select All
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.control));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'a'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'a'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.control]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.control));
        break;

      case 'f5':
        // Refresh
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.f5));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.f5));
        break;

      case 'shutdown':
      case 'win_x_u_u':
        // Windows Quick Shutdown sequence (Win+X, then U, then U)
        events.add(BvdkkhKeyEvent(down: true, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(
            down: true,
            chr: 'x'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(
            down: false,
            chr: 'x'.codeUnitAt(0),
            modifiers: [BvdkkhControlKey.meta]));
        events.add(BvdkkhKeyEvent(down: false, controlKey: BvdkkhControlKey.meta));
        events.add(BvdkkhKeyEvent(down: true, chr: 'u'.codeUnitAt(0)));
        events.add(BvdkkhKeyEvent(down: false, chr: 'u'.codeUnitAt(0)));
        events.add(BvdkkhKeyEvent(down: true, chr: 'u'.codeUnitAt(0)));
        events.add(BvdkkhKeyEvent(down: false, chr: 'u'.codeUnitAt(0)));
        break;
    }

    return events;
  }
}
