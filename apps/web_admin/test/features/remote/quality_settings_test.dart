import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/connection_models.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';

void main() {
  group('Quality & Options Tests', () {
    test('toggles privacy-mode, block-input, and sends WAN ABR quality payload',
        () {
      final sent = <BvdkkhFrame>[];
      final conn = BvdkkhRemoteConnection(
        const ConnectionConfig(
          peerId: '102938475',
          rendezvousServer: '172.16.3.28',
        ),
        onFrameSent: sent.add,
      );
      conn.togglePrivacyMode(true);
      expect(conn.options['privacy-mode'], isTrue);

      conn.toggleBlockInput(true);
      expect(conn.options['block-input'], isTrue);

      conn.setImageQuality(
        'saver',
        customQuality: 65,
        fps: 15,
        adaptiveBitrate: true,
        maxWidth: 960,
        codec: 'h265',
      );
      expect(conn.options['image-quality'], 'saver');
      expect(conn.options['adaptive-bitrate'], isTrue);
      expect(conn.options['max-width'], 960);
      expect(conn.options['video-codec'], 'h265');
      final payload = sent.last.parseJson();
      expect(payload['type'], 'set_quality');
      expect(payload['quality'], 'saver');
      expect(payload['fps'], 15);
      expect(payload['adaptive_bitrate'], isTrue);
      expect(payload['max_width'], 960);
      expect(payload['codec'], 'h265');

      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.control, {
        'type': 'codec_status',
        'active_codec': 'h265',
        'hardware_accelerated': true,
        'auto_preset': 'best',
      }));
      expect(conn.activeCodec, 'h265');
      expect(conn.codecHardwareAccelerated, isTrue);
      expect(conn.autoPreset, 'best');
      conn.dispose();
    });
  });
}
