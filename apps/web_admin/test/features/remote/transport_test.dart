import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/audio/audio_player_service.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/transport/websocket_transport.dart';

void main() {
  group('Clean-Room Transport & AudioPlayerService Tests', () {
    test('WebSocketTransport resolves clean-room URI', () {
      final t = WebSocketTransport('ws://172.16.3.28:21128/ws/bvdkkh/signal');
      expect(t.isOpen, isFalse);
      expect(t.isClosed, isFalse);
      t.close();
      expect(t.isClosed, isTrue);
    });

    test('AudioPlayerService tracks packets and respects mute', () {
      final audio = AudioPlayerService();
      audio.init(2, 48000);
      audio.feedAudioFrame(
          BvdkkhAudioFrame(data: Uint8List.fromList([1, 2, 3, 4])));
      expect(audio.packetCount, 1);
      expect(audio.totalBytes, 4);

      audio.setMuted(true);
      audio.feed(Uint8List.fromList([5, 6, 7, 8]));
      expect(audio.packetCount, 1);
      audio.dispose();
    });
  });
}
