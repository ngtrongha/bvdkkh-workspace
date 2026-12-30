import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// Maps a local pointer coordinate inside a `BoxFit.contain` viewport to remote
/// desktop pixel coordinates `[0, frameWidth - 1] x [0, frameHeight - 1]`.
/// Returns `null` when the pointer lies outside the fitted video rectangle.
(int x, int y)? mapContainOffsetToRemote({
  required Offset localPosition,
  required Size viewportSize,
  required int frameWidth,
  required int frameHeight,
}) {
  if (viewportSize.width <= 0 ||
      viewportSize.height <= 0 ||
      frameWidth <= 0 ||
      frameHeight <= 0) {
    return null;
  }
  final scaleX = viewportSize.width / frameWidth;
  final scaleY = viewportSize.height / frameHeight;
  final scale = scaleX < scaleY ? scaleX : scaleY;
  final renderedW = frameWidth * scale;
  final renderedH = frameHeight * scale;
  final offsetX = (viewportSize.width - renderedW) / 2.0;
  final offsetY = (viewportSize.height - renderedH) / 2.0;
  final rx = (localPosition.dx - offsetX) / scale;
  final ry = (localPosition.dy - offsetY) / scale;
  if (rx < 0 || ry < 0 || rx >= frameWidth || ry >= frameHeight) {
    return null;
  }
  return (
    rx.floor().clamp(0, frameWidth - 1),
    ry.floor().clamp(0, frameHeight - 1),
  );
}

/// Maps a Flutter [LogicalKeyboardKey] to the snake_case wire name expected by
/// `workspace_proto::RemoteControlKey`.
String? logicalKeyToControlKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.controlLeft) return 'l_control';
  if (key == LogicalKeyboardKey.controlRight) return 'r_control';
  if (key == LogicalKeyboardKey.shiftLeft) return 'l_shift';
  if (key == LogicalKeyboardKey.shiftRight) return 'r_shift';
  if (key == LogicalKeyboardKey.altLeft) return 'l_alt';
  if (key == LogicalKeyboardKey.altRight) return 'r_alt';
  if (key == LogicalKeyboardKey.metaLeft) return 'l_meta';
  if (key == LogicalKeyboardKey.metaRight) return 'r_meta';
  if (key == LogicalKeyboardKey.control) return 'control';
  if (key == LogicalKeyboardKey.shift) return 'shift';
  if (key == LogicalKeyboardKey.alt) return 'alt';
  if (key == LogicalKeyboardKey.meta) return 'meta';
  if (key == LogicalKeyboardKey.backspace) return 'backspace';
  if (key == LogicalKeyboardKey.capsLock) return 'caps_lock';
  if (key == LogicalKeyboardKey.delete) return 'delete';
  if (key == LogicalKeyboardKey.arrowDown) return 'down_arrow';
  if (key == LogicalKeyboardKey.arrowUp) return 'up_arrow';
  if (key == LogicalKeyboardKey.arrowLeft) return 'left_arrow';
  if (key == LogicalKeyboardKey.arrowRight) return 'right_arrow';
  if (key == LogicalKeyboardKey.end) return 'end';
  if (key == LogicalKeyboardKey.home) return 'home';
  if (key == LogicalKeyboardKey.escape) return 'escape';
  if (key == LogicalKeyboardKey.enter) return 'return';
  if (key == LogicalKeyboardKey.tab) return 'tab';
  if (key == LogicalKeyboardKey.space) return 'space';
  if (key == LogicalKeyboardKey.pageDown) return 'page_down';
  if (key == LogicalKeyboardKey.pageUp) return 'page_up';
  if (key == LogicalKeyboardKey.insert) return 'insert';
  if (key == LogicalKeyboardKey.pause) return 'pause';
  if (key == LogicalKeyboardKey.printScreen) return 'print_screen';
  if (key == LogicalKeyboardKey.numLock) return 'num_lock';
  if (key == LogicalKeyboardKey.scrollLock) return 'scroll_lock';
  if (key == LogicalKeyboardKey.f1) return 'f1';
  if (key == LogicalKeyboardKey.f2) return 'f2';
  if (key == LogicalKeyboardKey.f3) return 'f3';
  if (key == LogicalKeyboardKey.f4) return 'f4';
  if (key == LogicalKeyboardKey.f5) return 'f5';
  if (key == LogicalKeyboardKey.f6) return 'f6';
  if (key == LogicalKeyboardKey.f7) return 'f7';
  if (key == LogicalKeyboardKey.f8) return 'f8';
  if (key == LogicalKeyboardKey.f9) return 'f9';
  if (key == LogicalKeyboardKey.f10) return 'f10';
  if (key == LogicalKeyboardKey.f11) return 'f11';
  if (key == LogicalKeyboardKey.f12) return 'f12';
  if (key == LogicalKeyboardKey.numpad0) return 'numpad0';
  if (key == LogicalKeyboardKey.numpad1) return 'numpad1';
  if (key == LogicalKeyboardKey.numpad2) return 'numpad2';
  if (key == LogicalKeyboardKey.numpad3) return 'numpad3';
  if (key == LogicalKeyboardKey.numpad4) return 'numpad4';
  if (key == LogicalKeyboardKey.numpad5) return 'numpad5';
  if (key == LogicalKeyboardKey.numpad6) return 'numpad6';
  if (key == LogicalKeyboardKey.numpad7) return 'numpad7';
  if (key == LogicalKeyboardKey.numpad8) return 'numpad8';
  if (key == LogicalKeyboardKey.numpad9) return 'numpad9';
  if (key == LogicalKeyboardKey.numpadEnter) return 'numpad_enter';
  if (key == LogicalKeyboardKey.numpadAdd) return 'numpad_add';
  if (key == LogicalKeyboardKey.numpadSubtract) return 'numpad_subtract';
  if (key == LogicalKeyboardKey.numpadMultiply) return 'numpad_multiply';
  if (key == LogicalKeyboardKey.numpadDivide) return 'numpad_divide';
  if (key == LogicalKeyboardKey.numpadDecimal) return 'numpad_decimal';
  return null;
}

List<String> currentRemoteModifiers() {
  final pressed = HardwareKeyboard.instance.logicalKeysPressed;
  final mods = <String>[];
  if (pressed.contains(LogicalKeyboardKey.controlLeft) ||
      pressed.contains(LogicalKeyboardKey.controlRight) ||
      pressed.contains(LogicalKeyboardKey.control)) {
    mods.add('control');
  }
  if (pressed.contains(LogicalKeyboardKey.shiftLeft) ||
      pressed.contains(LogicalKeyboardKey.shiftRight) ||
      pressed.contains(LogicalKeyboardKey.shift)) {
    mods.add('shift');
  }
  if (pressed.contains(LogicalKeyboardKey.altLeft) ||
      pressed.contains(LogicalKeyboardKey.altRight) ||
      pressed.contains(LogicalKeyboardKey.alt)) {
    mods.add('alt');
  }
  if (pressed.contains(LogicalKeyboardKey.metaLeft) ||
      pressed.contains(LogicalKeyboardKey.metaRight) ||
      pressed.contains(LogicalKeyboardKey.meta)) {
    mods.add('meta');
  }
  return mods;
}

int flutterMouseButtonToWire(int buttonBit) {
  if (buttonBit == kPrimaryMouseButton) return 1;
  if (buttonBit == kSecondaryMouseButton) return 2;
  if (buttonBit == kMiddleMouseButton) return 4;
  if (buttonBit == kBackMouseButton) return 8;
  if (buttonBit == kForwardMouseButton) return 16;
  return 0;
}

String encodeMouseInputJson({
  required int mask,
  required int x,
  required int y,
  List<String> modifiers = const [],
}) => jsonEncode({
  'kind': 'mouse',
  'mask': mask,
  'x': x,
  'y': y,
  'modifiers': modifiers,
});

/// Encodes a Flutter [KeyEvent] to the exact `workspace_proto::InputMsg::Key` JSON shape.
String? encodeKeyInputJson(KeyEvent event) {
  if (event is! KeyDownEvent &&
      event is! KeyRepeatEvent &&
      event is! KeyUpEvent) {
    return null;
  }
  final isDown = event is KeyDownEvent || event is KeyRepeatEvent;
  final controlKey = logicalKeyToControlKey(event.logicalKey);

  if (controlKey != null) {
    return jsonEncode({
      'kind': 'key',
      'down': isDown,
      'press': false,
      'control_key': controlKey,
      'chr': null,
      'unicode': null,
      'modifiers': const <String>[],
    });
  }

  final pressed = HardwareKeyboard.instance.logicalKeysPressed;
  final hasShortcutModifier =
      pressed.contains(LogicalKeyboardKey.controlLeft) ||
      pressed.contains(LogicalKeyboardKey.controlRight) ||
      pressed.contains(LogicalKeyboardKey.control) ||
      pressed.contains(LogicalKeyboardKey.altLeft) ||
      pressed.contains(LogicalKeyboardKey.altRight) ||
      pressed.contains(LogicalKeyboardKey.alt) ||
      pressed.contains(LogicalKeyboardKey.metaLeft) ||
      pressed.contains(LogicalKeyboardKey.metaRight) ||
      pressed.contains(LogicalKeyboardKey.meta);

  final keyId = event.logicalKey.keyId;
  if (hasShortcutModifier && keyId >= 0x20 && keyId <= 0x7e) {
    final label = String.fromCharCode(keyId);
    return jsonEncode({
      'kind': 'key',
      'down': isDown,
      'press': false,
      'control_key': null,
      'chr': keyId,
      'unicode': label,
      'modifiers': const <String>[],
    });
  }

  final ch = event.character;
  if (ch != null && ch.isNotEmpty) {
    final code = ch.runes.first;
    if (code >= 0x20 && code != 0x7f) {
      return jsonEncode({
        'kind': 'key',
        'down': isDown,
        'press': false,
        'control_key': null,
        'chr': code,
        'unicode': ch,
        'modifiers': const <String>[],
      });
    }
  }
  if (keyId >= 0x20 && keyId <= 0x7e) {
    final label = String.fromCharCode(keyId);
    return jsonEncode({
      'kind': 'key',
      'down': isDown,
      'press': false,
      'control_key': null,
      'chr': keyId,
      'unicode': label,
      'modifiers': const <String>[],
    });
  }
  return null;
}
