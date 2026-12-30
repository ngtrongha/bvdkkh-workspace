import 'dart:async';
import 'dart:typed_data';
import '../protocol/bvdkkh_remote_protocol.dart';
import 'lan_webrtc_stub.dart'
    if (dart.library.js_interop) 'lan_webrtc_web.dart';
import 'websocket_client_stub.dart'
    if (dart.library.js_interop) 'websocket_client_web.dart' as ws_impl;

/// Clean-room WebSocket transport framing `BvdkkhFrame` binary packets.
class WebSocketTransport {
  final String uri;
  final bool isRendezvous;

  late final ws_impl.PlatformWebSocket _socket;
  final StreamController<BvdkkhFrame> _frameController =
      StreamController<BvdkkhFrame>.broadcast();
  final List<BvdkkhFrame> _buffer = [];
  final BytesBuilder _rxAccum = BytesBuilder(copy: false);

  LanWebrtcTransport? _rtc;
  bool _isOpen = false;
  bool _isClosed = false;
  int _latency = 0;
  int _openStartTime = 0;

  WebSocketTransport(this.uri, {this.isRendezvous = true}) {
    _socket = ws_impl.PlatformWebSocket(uri);
  }

  bool get isOpen => _isOpen;
  bool get isClosed => _isClosed;
  int get latency => _latency;
  bool get hasBufferedMessages => _buffer.isNotEmpty;

  Stream<BvdkkhFrame> get frameStream => _frameController.stream;

  List<BvdkkhFrame> drainBuffer() {
    final copy = List<BvdkkhFrame>.from(_buffer);
    _buffer.clear();
    return copy;
  }

  Future<void> open({Duration timeout = const Duration(seconds: 12)}) async {
    _openStartTime = DateTime.now().millisecondsSinceEpoch;
    final completer = Completer<void>();
    final timeoutTimer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
            TimeoutException('WebSocket connection timeout: $uri'));
        close();
      }
    });

    _socket.onOpen = () {
      _latency = DateTime.now().millisecondsSinceEpoch - _openStartTime;
      _isOpen = true;
      timeoutTimer.cancel();
      if (!completer.isCompleted) {
        completer.complete();
      }
    };

    _socket.onClose = (code, reason) {
      if (_rtc != null) return;
      _isOpen = false;
      _isClosed = true;
      timeoutTimer.cancel();
      if (!completer.isCompleted) {
        completer.completeError(
            StateError('WebSocket closed ($code): $reason'));
      }
    };

    _socket.onError = (err) {
      timeoutTimer.cancel();
      if (!completer.isCompleted) {
        completer.completeError(err);
      }
    };

    _socket.onData = (Uint8List data) {
      _ingestBytes(data);
    };

    _socket.connect();
    return completer.future;
  }

  void _ingestBytes(Uint8List chunk) {
    _rxAccum.add(chunk);
    var combined = _rxAccum.toBytes();
    while (combined.isNotEmpty) {
      int consumed = 0;
      final frame = BvdkkhFrame.tryDecode(combined, (n) => consumed = n);
      if (frame == null) break;
      if (_frameController.hasListener) {
        _frameController.add(frame);
      } else {
        _buffer.add(frame);
      }
      combined = Uint8List.fromList(combined.sublist(consumed));
    }
    _rxAccum.clear();
    if (combined.isNotEmpty) {
      _rxAccum.add(combined);
    }
  }

  void sendFrame(BvdkkhFrame frame) {
    if (!_isOpen || _isClosed) return;
    _socket.send(frame.encode());
  }

  void attachRtc(LanWebrtcTransport rtc) {
    _rtc = rtc;
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _isOpen = false;
    _socket.close();
    if (!_frameController.isClosed) {
      _frameController.close();
    }
  }
}
