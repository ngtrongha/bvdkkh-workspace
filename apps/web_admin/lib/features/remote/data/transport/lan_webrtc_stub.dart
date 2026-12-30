import 'dart:typed_data';

class LanWebrtcTransport {
  void Function(Uint8List)? onData;
  void Function()? onClose;
  void Function(String state)? onConnectionStateChange;
  Future<String> offer() async => throw UnsupportedError('WebRTC unavailable');
  Future<void> answer(String endpoint) async =>
      throw UnsupportedError('WebRTC unavailable');
  void activate() {}
  void send(Uint8List data) {}
  void close() {}
}
