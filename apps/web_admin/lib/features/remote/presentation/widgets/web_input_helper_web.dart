import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

StreamSubscription? preventContextMenu() {
  return web.EventStreamProviders.contextMenuEvent
      .forTarget(web.document)
      .listen((event) {
    event.preventDefault();
  });
}

class _CaptureWheelSubscription implements StreamSubscription<void> {
  final JSFunction listener;
  bool _isCanceled = false;

  _CaptureWheelSubscription(this.listener);

  @override
  Future<void> cancel() async {
    if (!_isCanceled) {
      _isCanceled = true;
      try {
        final options = web.AddEventListenerOptions(passive: false);
        web.window.removeEventListener('wheel', listener, options);
      } catch (_) {}
    }
  }

  @override
  bool get isPaused => false;
  @override
  void onData(void Function(void data)? handleData) {}
  @override
  void onDone(void Function()? handleDone) {}
  @override
  void onError(Function? handleError) {}
  @override
  void pause([Future<void>? resumeSignal]) {}
  @override
  void resume() {}
  @override
  Future<E> asFuture<E>([E? futureValue]) => Completer<E>().future;
}

/// Prevents native browser page zoom when holding Ctrl / Cmd while scrolling mouse wheel.
StreamSubscription? preventBrowserZoom() {
  try {
    final listener = ((web.WheelEvent event) {
      if (event.ctrlKey || event.metaKey) {
        event.preventDefault();
      }
    }).toJS;
    final options = web.AddEventListenerOptions(passive: false);
    web.window.addEventListener('wheel', listener, options);
    return _CaptureWheelSubscription(listener);
  } catch (_) {
    return null;
  }
}

/// Custom subscription to manage capture-phase DOM event listeners for both keydown and keyup.
class _CaptureKeyEventsSubscription implements StreamSubscription<void> {
  final JSFunction keyDownListener;
  final JSFunction keyUpListener;
  bool _isCanceled = false;

  _CaptureKeyEventsSubscription(this.keyDownListener, this.keyUpListener);

  @override
  Future<void> cancel() async {
    if (!_isCanceled) {
      _isCanceled = true;
      try {
        web.window.removeEventListener('keydown', keyDownListener, true.toJS);
        web.window.removeEventListener('keyup', keyUpListener, true.toJS);
      } catch (_) {}
    }
  }

  @override
  bool get isPaused => false;
  @override
  void onData(void Function(void data)? handleData) {}
  @override
  void onDone(void Function()? handleDone) {}
  @override
  void onError(Function? handleError) {}
  @override
  void pause([Future<void>? resumeSignal]) {}
  @override
  void resume() {}
  @override
  Future<E> asFuture<E>([E? futureValue]) => Completer<E>().future;
}

/// Comprehensive keyboard lock and browser shortcut interceptor.
/// Listens in the CAPTURE phase so browser hotkeys (Ctrl+T, Ctrl+W, Ctrl+N, Ctrl+H, etc.)
/// are intercepted and prevented BEFORE the browser processes them.
StreamSubscription? preventBrowserShortcuts(
  bool Function() isFocused, {
  void Function(String shortcut)? onSpecialShortcut,
}) {
  final keyDownListener = ((web.KeyboardEvent event) {
    if (!isFocused()) return;

    final isCtrl = event.ctrlKey;
    final isMeta = event.metaKey;
    final isShift = event.shiftKey;
    final isAlt = event.altKey;
    final key = event.key.toLowerCase();
    final code = event.code;

    // 1. Windows / Meta key (MetaLeft, MetaRight)
    // Prevent browser default but let it propagate to Flutter so native key chords work
    if (code == 'MetaLeft' ||
        code == 'MetaRight' ||
        key == 'meta' ||
        key == 'os') {
      event.preventDefault();
      return;
    }

    // 2. Ctrl + Escape -> Send Start Menu (Win key) on remote host
    if (isCtrl && (key == 'escape' || code == 'Escape')) {
      event.preventDefault();
      event.stopImmediatePropagation();
      onSpecialShortcut?.call('win');
      return;
    }

    // 3. Ctrl + Shift + Esc -> Task Manager
    if (isCtrl && isShift && (key == 'escape' || code == 'Escape')) {
      event.preventDefault();
      event.stopImmediatePropagation();
      onSpecialShortcut?.call('ctrl_shift_esc');
      return;
    }

    // 4. Win + Shift + S or Ctrl + Shift + S -> Snipping Tool / Screen capture
    if ((isMeta || isCtrl) && isShift && key == 's') {
      event.preventDefault();
      event.stopImmediatePropagation();
      onSpecialShortcut?.call('win_shift_s');
      return;
    }

    // 5. Alt + Tab -> Window Switch
    if (isAlt && (key == 'tab' || code == 'Tab')) {
      event.preventDefault();
      event.stopImmediatePropagation();
      onSpecialShortcut?.call('alt_tab');
      return;
    }

    // 6. Intercept ALL Ctrl / Cmd / Meta shortcut chords to prevent local browser features
    // (e.g. Ctrl+T, Ctrl+W, Ctrl+N, Ctrl+H, Ctrl+J, Ctrl+K, Ctrl+L, Ctrl+P, Ctrl+S, Ctrl+O, Win+..., etc.)
    // Calling preventDefault() suppresses native browser hotkeys while letting Flutter receive the key event.
    if (isCtrl || isMeta) {
      event.preventDefault();
      return;
    }

    // 8. Intercept Alt chords and plain Alt key (prevents browser menu bar stealing focus)
    if (isAlt || key == 'alt' || code == 'AltLeft' || code == 'AltRight') {
      event.preventDefault();
      if (key == 'f4') {
        event.stopImmediatePropagation();
        onSpecialShortcut?.call('alt_f4');
      }
      return;
    }

    // 9. Intercept Function keys (F1 - F12) so they pass to remote host instead of browser
    if (code.startsWith('F') && int.tryParse(code.substring(1)) != null) {
      event.preventDefault();
      return;
    }
    if (key.startsWith('f') && int.tryParse(key.substring(1)) != null) {
      event.preventDefault();
      return;
    }

    // 10. Intercept Tab key (prevents browser from navigating focus out of canvas)
    if (key == 'tab' || code == 'Tab') {
      event.preventDefault();
      return;
    }

    // 11. Intercept ContextMenu key
    if (key == 'contextmenu' || code == 'ContextMenu') {
      event.preventDefault();
      return;
    }
  }).toJS;

  final keyUpListener = ((web.KeyboardEvent event) {
    if (!isFocused()) return;

    final isCtrl = event.ctrlKey;
    final isMeta = event.metaKey;
    final isAlt = event.altKey;
    final key = event.key.toLowerCase();
    final code = event.code;

    // Prevent browser menu bar activation on Alt key release and other modifier releases
    if (isAlt ||
        key == 'alt' ||
        code == 'AltLeft' ||
        code == 'AltRight' ||
        isCtrl ||
        isMeta ||
        key == 'tab' ||
        code == 'Tab' ||
        (code.startsWith('F') && int.tryParse(code.substring(1)) != null)) {
      event.preventDefault();
    }
  }).toJS;

  try {
    web.window.addEventListener('keydown', keyDownListener, true.toJS);
    web.window.addEventListener('keyup', keyUpListener, true.toJS);
    return _CaptureKeyEventsSubscription(keyDownListener, keyUpListener);
  } catch (_) {
    return web.EventStreamProviders.keyDownEvent
        .forTarget(web.window)
        .listen((event) {
      if (isFocused()) {
        event.preventDefault();
      }
    });
  }
}


extension NavigatorKeyboardExtension on web.Navigator {
  external JSObject? get keyboard;
}

extension KeyboardLockExtension on JSObject {
  external JSPromise lock([JSArray<JSString>? keyCodes]);
  external void unlock();
}

/// Requests keyboard lock for full shortcut capture (including Meta/Win keys) in supported browsers.
Future<bool> requestKeyboardLock() async {
  try {
    final keyboard = web.window.navigator.keyboard;
    if (keyboard != null) {
      final keys = <JSString>[
        'MetaLeft'.toJS,
        'MetaRight'.toJS,
        'ShiftLeft'.toJS,
        'ShiftRight'.toJS,
        'ControlLeft'.toJS,
        'ControlRight'.toJS,
        'AltLeft'.toJS,
        'AltRight'.toJS,
        'KeyA'.toJS,
        'KeyB'.toJS,
        'KeyC'.toJS,
        'KeyD'.toJS,
        'KeyE'.toJS,
        'KeyF'.toJS,
        'KeyG'.toJS,
        'KeyH'.toJS,
        'KeyI'.toJS,
        'KeyJ'.toJS,
        'KeyK'.toJS,
        'KeyL'.toJS,
        'KeyM'.toJS,
        'KeyN'.toJS,
        'KeyO'.toJS,
        'KeyP'.toJS,
        'KeyQ'.toJS,
        'KeyR'.toJS,
        'KeyS'.toJS,
        'KeyT'.toJS,
        'KeyU'.toJS,
        'KeyV'.toJS,
        'KeyW'.toJS,
        'KeyX'.toJS,
        'KeyY'.toJS,
        'KeyZ'.toJS,
        'Digit0'.toJS,
        'Digit1'.toJS,
        'Digit2'.toJS,
        'Digit3'.toJS,
        'Digit4'.toJS,
        'Digit5'.toJS,
        'Digit6'.toJS,
        'Digit7'.toJS,
        'Digit8'.toJS,
        'Digit9'.toJS,
        'Tab'.toJS,
        'Escape'.toJS,
        'Backspace'.toJS,
        'Enter'.toJS,
        'Space'.toJS,
        'ContextMenu'.toJS,
        'F1'.toJS,
        'F2'.toJS,
        'F3'.toJS,
        'F4'.toJS,
        'F5'.toJS,
        'F6'.toJS,
        'F7'.toJS,
        'F8'.toJS,
        'F9'.toJS,
        'F10'.toJS,
        'F11'.toJS,
        'F12'.toJS,
      ].toJS;
      await keyboard.lock(keys).toDart;
      return true;
    }
  } catch (_) {
    try {
      final keyboard = web.window.navigator.keyboard;
      if (keyboard != null) {
        await keyboard.lock().toDart;
        return true;
      }
    } catch (_) {}
  }
  return false;
}

/// Releases the keyboard lock.
void releaseKeyboardLock() {
  try {
    web.window.navigator.keyboard?.unlock();
  } catch (_) {}
}

/// Requests clipboard read permission from browser.
Future<bool> requestClipboardPermission() async {
  try {
    final text = await web.window.navigator.clipboard.readText().toDart;
    return text.toDart.isNotEmpty || true;
  } catch (_) {
    return false;
  }
}

/// Reads text from browser clipboard.
Future<String?> readWebClipboardText() async {
  try {
    final jsStr = await web.window.navigator.clipboard.readText().toDart;
    return jsStr.toDart;
  } catch (_) {
    return null;
  }
}

/// Writes text to browser clipboard.
Future<bool> writeWebClipboardText(String text) async {
  try {
    await web.window.navigator.clipboard.writeText(text).toDart;
    return true;
  } catch (_) {
    return false;
  }
}

/// Listens for web paste event on the window.
StreamSubscription? listenPasteEvent(
    void Function(String text) onPaste, bool Function() isFocused) {
  return web.EventStreamProviders.pasteEvent
      .forTarget(web.window)
      .listen((event) {
    if (isFocused()) {
      final clipboardData = event.clipboardData;
      if (clipboardData != null) {
        final text = clipboardData.getData('text');
        if (text.isNotEmpty) {
          onPaste(text);
        }
      }
    }
  });
}

/// Listens for drag and drop file events on the window.
List<StreamSubscription> listenDragAndDrop({
  required void Function(String filename, Uint8List bytes) onFileDropped,
  required void Function(bool isDragging) onDragStateChanged,
}) {
  final subs = <StreamSubscription>[];

  subs.add(web.EventStreamProviders.dragOverEvent
      .forTarget(web.document)
      .listen((event) {
    event.preventDefault();
    final dragEvent = event as web.DragEvent;
    dragEvent.dataTransfer?.dropEffect = 'copy';
    onDragStateChanged(true);
  }));

  subs.add(web.EventStreamProviders.dragEnterEvent
      .forTarget(web.document)
      .listen((event) {
    event.preventDefault();
    onDragStateChanged(true);
  }));

  subs.add(web.EventStreamProviders.dragLeaveEvent
      .forTarget(web.document)
      .listen((event) {
    event.preventDefault();
    onDragStateChanged(false);
  }));

  subs.add(web.EventStreamProviders.dropEvent
      .forTarget(web.document)
      .listen((event) async {
    event.preventDefault();
    onDragStateChanged(false);

    final dragEvent = event as web.DragEvent;
    final files = dragEvent.dataTransfer?.files;
    if (files == null || files.length == 0) return;

    for (var i = 0; i < files.length; i++) {
      final file = files.item(i);
      if (file == null) continue;

      final name = file.name;
      final buffer = await file.arrayBuffer().toDart;
      final bytes = buffer.toDart.asUint8List();
      onFileDropped(name, bytes);
    }
  }));

  return subs;
}

/// Toggles HTML5 browser fullscreen mode for web and manages keyboard lock.
Future<bool> toggleBrowserFullscreen([bool? goFullscreen]) async {
  try {
    final doc = web.document;
    final isFullscreen = doc.fullscreenElement != null;
    final target = goFullscreen ?? !isFullscreen;
    if (target && !isFullscreen) {
      await doc.documentElement?.requestFullscreen().toDart;
      await requestKeyboardLock();
      return true;
    } else if (!target && isFullscreen) {
      await doc.exitFullscreen().toDart;
      releaseKeyboardLock();
      return false;
    }
    return isFullscreen;
  } catch (_) {
    return isBrowserFullscreen();
  }
}

/// Checks if browser is currently in HTML5 fullscreen mode.
bool isBrowserFullscreen() {
  try {
    return web.document.fullscreenElement != null;
  } catch (_) {
    return false;
  }
}

/// Listens for browser fullscreen change events (e.g. Esc key pressed).
StreamSubscription? listenFullscreenChange(void Function(bool isFullscreen) onChange) {
  try {
    return web.EventStreamProviders.fullscreenChangeEvent
        .forTarget(web.document)
        .listen((_) {
      final isFull = isBrowserFullscreen();
      if (isFull) {
        requestKeyboardLock();
      } else {
        releaseKeyboardLock();
      }
      onChange(isFull);
    });
  } catch (_) {
    return null;
  }
}

/// Listens for window focus, blur, and document visibility changes to automatically lock/unlock keys.
StreamSubscription? listenWindowFocusChange(void Function(bool hasFocus) onChange) {
  try {
    final subs = <StreamSubscription>[];

    subs.add(web.EventStreamProviders.focusEvent
        .forTarget(web.window)
        .listen((_) => onChange(true)));

    subs.add(web.EventStreamProviders.blurEvent
        .forTarget(web.window)
        .listen((_) => onChange(false)));

    final JSFunction visListener = ((web.Event _) {
      final isVisible = !web.document.hidden;
      onChange(isVisible);
    }).toJS;
    web.document.addEventListener('visibilitychange', visListener);
    subs.add(_CaptureDocEventSubscription('visibilitychange', visListener));

    return _CombinedStreamSubscription(subs);
  } catch (_) {
    return null;
  }
}

class _CaptureDocEventSubscription implements StreamSubscription<void> {
  final String eventType;
  final JSFunction listener;
  bool _isCanceled = false;

  _CaptureDocEventSubscription(this.eventType, this.listener);

  @override
  Future<void> cancel() async {
    if (!_isCanceled) {
      _isCanceled = true;
      try {
        web.document.removeEventListener(eventType, listener);
      } catch (_) {}
    }
  }

  @override
  bool get isPaused => false;
  @override
  void onData(void Function(void data)? handleData) {}
  @override
  void onDone(void Function()? handleDone) {}
  @override
  void onError(Function? handleError) {}
  @override
  void pause([Future<void>? resumeSignal]) {}
  @override
  void resume() {}
  @override
  Future<E> asFuture<E>([E? futureValue]) => Completer<E>().future;
}


class _CombinedStreamSubscription implements StreamSubscription<void> {
  final List<StreamSubscription> subscriptions;
  bool _isCanceled = false;

  _CombinedStreamSubscription(this.subscriptions);

  @override
  Future<void> cancel() async {
    if (!_isCanceled) {
      _isCanceled = true;
      for (final sub in subscriptions) {
        sub.cancel();
      }
    }
  }

  @override
  bool get isPaused => false;
  @override
  void onData(void Function(void data)? handleData) {}
  @override
  void onDone(void Function()? handleDone) {}
  @override
  void onError(Function? handleError) {}
  @override
  void pause([Future<void>? resumeSignal]) {}
  @override
  void resume() {}
  @override
  Future<E> asFuture<E>([E? futureValue]) => Completer<E>().future;
}

void closeBrowserTab() {
  releaseKeyboardLock();
  // Browsers can refuse this for tabs opened manually; the session is already closed.
  web.window.close();
}

/// Opens a standalone popup window for remote desktop (Picture-in-Picture / Standalone OS Window)
void openStandaloneWindow(String url,
    {String name = 'remote_window', int width = 1280, int height = 720}) {
  try {
    web.window.open(
      url,
      name,
      'width=$width,height=$height,menubar=no,toolbar=no,location=no,status=no,resizable=yes',
    );
  } catch (_) {}
}

/// Disables mobile browser gesture defaults (pull-to-refresh, rubber-banding, double-tap zoom).
void applyMobileTouchOptimizations() {
  try {
    const styleId = 'BVĐKKH - Remote-mobile-touch-style';
    if (web.document.getElementById(styleId) == null) {
      final style = web.document.createElement('style') as web.HTMLStyleElement;
      style.id = styleId;
      style.textContent = '''
        html, body {
          overscroll-behavior: none !important;
          -webkit-user-select: none !important;
          user-select: none !important;
          -webkit-touch-callout: none !important;
        }
        flt-glass-pane {
          touch-action: none !important;
          overscroll-behavior: none !important;
        }
      ''';
      web.document.head?.appendChild(style);
    }
  } catch (_) {}
}

/// Listens for document visibility change events (e.g. switching browser tabs or returning from background).
StreamSubscription? listenTabVisibilityChange(void Function() onVisible) {
  try {
    final JSFunction visListener = ((web.Event _) {
      if (!web.document.hidden) {
        onVisible();
      }
    }).toJS;
    web.document.addEventListener('visibilitychange', visListener);
    return _CaptureDocEventSubscription('visibilitychange', visListener);
  } catch (_) {
    return null;
  }
}

/// Triggers the native HTML file picker to upload files from mobile or web storage.
Future<void> pickAndUploadFiles({
  required void Function(String filename, Uint8List bytes) onFileSelected,
}) async {
  try {
    final input = web.document.createElement('input') as web.HTMLInputElement;
    input.type = 'file';
    input.multiple = true;
    input.onchange = ((web.Event _) {
      final files = input.files;
      if (files == null || files.length == 0) return;
      for (var i = 0; i < files.length; i++) {
        final file = files.item(i);
        if (file == null) continue;
        final name = file.name;
        file.arrayBuffer().toDart.then((buffer) {
          final bytes = buffer.toDart.asUint8List();
          onFileSelected(name, bytes);
        });
      }
    }).toJS;
    input.click();
  } catch (_) {}
}


