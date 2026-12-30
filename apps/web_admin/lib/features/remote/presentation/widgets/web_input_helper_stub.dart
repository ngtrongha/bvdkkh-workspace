import 'dart:async';
import 'dart:typed_data';

StreamSubscription? preventContextMenu() => null;
StreamSubscription? preventBrowserZoom() => null;
StreamSubscription? preventBrowserShortcuts(
  bool Function() isFocused, {
  void Function(String shortcut)? onSpecialShortcut,
}) =>
    null;
Future<bool> requestKeyboardLock() async => true;
void releaseKeyboardLock() {}
void closeBrowserTab() {}
Future<bool> requestClipboardPermission() async => true;
Future<String?> readWebClipboardText() async => null;
Future<bool> writeWebClipboardText(String text) async => true;
StreamSubscription? listenPasteEvent(
        void Function(String text) onPaste, bool Function() isFocused) =>
    null;
List<StreamSubscription> listenDragAndDrop({
  required void Function(String filename, Uint8List bytes) onFileDropped,
  required void Function(bool isDragging) onDragStateChanged,
}) =>
    [];
Future<bool> toggleBrowserFullscreen([bool? goFullscreen]) async => false;
bool isBrowserFullscreen() => false;
StreamSubscription? listenFullscreenChange(
        void Function(bool isFullscreen) onChange) =>
    null;
StreamSubscription? listenWindowFocusChange(
        void Function(bool hasFocus) onChange) =>
    null;
void openStandaloneWindow(String url,
    {String name = 'remote_window', int width = 1280, int height = 720}) {}
void applyMobileTouchOptimizations() {}
StreamSubscription? listenTabVisibilityChange(void Function() onVisible) => null;
Future<void> pickAndUploadFiles({
  required void Function(String filename, Uint8List bytes) onFileSelected,
}) async {}


