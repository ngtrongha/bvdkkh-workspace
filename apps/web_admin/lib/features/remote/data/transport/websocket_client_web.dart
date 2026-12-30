import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

/// Browser-native WebSocket implementation using package:web.
class PlatformWebSocket {
  final String uri;
  web.WebSocket? _socket;

  void Function()? onOpen;
  void Function(int? code, String? reason)? onClose;
  void Function(dynamic error)? onError;
  void Function(Uint8List bytes)? onData;

  PlatformWebSocket(this.uri);

  void connect() {
    try {
      final ws = web.WebSocket(uri);
      ws.binaryType = 'arraybuffer';

      ws.onopen = ((web.Event event) {
        onOpen?.call();
      }).toJS;

      ws.onclose = ((web.CloseEvent event) {
        onClose?.call(event.code, event.reason);
      }).toJS;

      ws.onerror = ((web.Event event) {
        onError?.call(event);
      }).toJS;

      ws.onmessage = ((web.MessageEvent event) {
        final data = event.data;
        if (data != null && data.isA<JSArrayBuffer>()) {
          final jsBuffer = data as JSArrayBuffer;
          final dartBuffer = jsBuffer.toDart;
          final uint8list = dartBuffer.asUint8List();
          onData?.call(uint8list);
        } else if (data != null && data.isA<web.Blob>()) {
          final blob = data as web.Blob;
          final reader = web.FileReader();
          reader.onload = ((web.Event _) {
            final res = reader.result;
            if (res != null && res.isA<JSArrayBuffer>()) {
              final jsBuffer = res as JSArrayBuffer;
              final dartBuffer = jsBuffer.toDart;
              onData?.call(dartBuffer.asUint8List());
            }
          }).toJS;
          reader.readAsArrayBuffer(blob);
        }
      }).toJS;

      _socket = ws;
    } catch (e) {
      onError?.call(e);
    }
  }

  void send(Uint8List data) {
    if (_socket != null && _socket!.readyState == web.WebSocket.OPEN) {
      _socket!.send(data.toJS);
    }
  }

  void close() {
    if (_socket != null) {
      if (_socket!.readyState == web.WebSocket.OPEN ||
          _socket!.readyState == web.WebSocket.CONNECTING) {
        _socket!.close(1000, 'Normal closure');
      }
      _socket = null;
    }
  }
}
