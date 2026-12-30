import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/key_mapper.dart';

void main() {
  test('KeyMapper does NOT include modifier in its own event modifiers list', () {
    // 1. When pressing ControlLeft, modifiers must NOT contain Control!
    final ctrlDown = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.controlLeft,
      physicalKey: PhysicalKeyboardKey.controlLeft,
      timeStamp: Duration.zero,
    );
    final pbCtrl = KeyMapper.mapFlutterKeyEvent(ctrlDown, ctrl: true);
    expect(pbCtrl, isNotNull);
    expect(pbCtrl!.down, isTrue);
    expect(pbCtrl.controlKey, equals(BvdkkhControlKey.control));
    // Crucial: modifiers must NOT contain ControlKey.Control when sending Control itself!
    // Otherwise BVĐKKH - Remote server puts it into to_release and immediately releases it!
    expect(pbCtrl.modifiers.contains(BvdkkhControlKey.control), isFalse);

    // 2. When pressing KeyC while Ctrl is held, modifiers MUST contain Control!
    final cDown = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.keyC,
      physicalKey: PhysicalKeyboardKey.keyC,
      timeStamp: Duration.zero,
    );
    final pbC = KeyMapper.mapFlutterKeyEvent(cDown, ctrl: true);
    expect(pbC, isNotNull);
    expect(pbC!.down, isTrue);
    expect(pbC.chr, equals('c'.codeUnitAt(0)));
    expect(pbC.modifiers.contains(BvdkkhControlKey.control), isTrue);

    // 3. When pressing AltLeft, modifiers must NOT contain Alt!
    final altDown = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.altLeft,
      physicalKey: PhysicalKeyboardKey.altLeft,
      timeStamp: Duration.zero,
    );
    final pbAlt = KeyMapper.mapFlutterKeyEvent(altDown, alt: true);
    expect(pbAlt, isNotNull);
    expect(pbAlt!.down, isTrue);
    expect(pbAlt.controlKey, equals(BvdkkhControlKey.alt));
    expect(pbAlt.modifiers.contains(BvdkkhControlKey.alt), isFalse);

    // 4. When pressing ShiftLeft, modifiers must NOT contain Shift!
    final shiftDown = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.shiftLeft,
      physicalKey: PhysicalKeyboardKey.shiftLeft,
      timeStamp: Duration.zero,
    );
    final pbShift = KeyMapper.mapFlutterKeyEvent(shiftDown, shift: true);
    expect(pbShift, isNotNull);
    expect(pbShift!.down, isTrue);
    expect(pbShift.controlKey, equals(BvdkkhControlKey.shift));
    expect(pbShift.modifiers.contains(BvdkkhControlKey.shift), isFalse);

    // 5. When pressing MetaLeft, modifiers must NOT contain Meta!
    final metaDown = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.metaLeft,
      physicalKey: PhysicalKeyboardKey.metaLeft,
      timeStamp: Duration.zero,
    );
    final pbMeta = KeyMapper.mapFlutterKeyEvent(metaDown, meta: true);
    expect(pbMeta, isNotNull);
    expect(pbMeta!.down, isTrue);
    expect(pbMeta.controlKey, equals(BvdkkhControlKey.meta));
    expect(pbMeta.modifiers.contains(BvdkkhControlKey.meta), isFalse);
  });
}
