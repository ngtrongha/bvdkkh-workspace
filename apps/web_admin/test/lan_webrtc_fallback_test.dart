import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';

void main() {
  group('LAN WebRTC Fallback Cooldown Tests', () {
    setUp(() {
      BvdkkhRemoteConnection.clearLanWebrtcFallback();
    });

    test('enforces 10-minute cooldown after WebRTC stall fallback', () {
      final now = DateTime(2026, 12, 17, 10, 0, 0);
      expect(
          BvdkkhRemoteConnection.isLanWebrtcInCooldown('365198213', now: now),
          isFalse);

      BvdkkhRemoteConnection.markLanWebrtcFallback('365198213', now: now);
      expect(
        BvdkkhRemoteConnection.isLanWebrtcInCooldown('365198213',
            now: now.add(const Duration(minutes: 9))),
        isTrue,
      );
      expect(
        BvdkkhRemoteConnection.isLanWebrtcInCooldown('365198213',
            now: now.add(const Duration(minutes: 10))),
        isFalse,
      );
    });
  });
}
