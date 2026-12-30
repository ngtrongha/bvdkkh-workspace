import 'dart:async';
import 'dart:typed_data';

/// Platform-agnostic stub / VM implementation of PlatformWebSocket for testing and fallback.
class PlatformWebSocket {
  final String uri;

  void Function()? onOpen;
  void Function(int? code, String? reason)? onClose;
  void Function(dynamic error)? onError;
  void Function(Uint8List bytes)? onData;

  PlatformWebSocket(this.uri);

  void connect() {
    // In stub/VM mode, simulates immediate open for tests or can be overridden
    Timer.run(() => onOpen?.call());
  }

  void send(Uint8List data) {
    // Stub send
  }

  void close() {
    onClose?.call(1000, 'Closed');
  }
}
