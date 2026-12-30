import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/crypto/bvdkkh_session_crypto.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';

void main() {
  group('BvdkkhSessionCrypto Tests', () {
    test('X25519 + ChaCha20-Poly1305 roundtrip initiator <-> responder', () {
      final viewerKp = BvdkkhEphemeralKeyPair.generate();
      final hostKp = BvdkkhEphemeralKeyPair.generate();

      expect(viewerKp.publicKey.length, 32);
      expect(hostKp.publicKey.length, 32);

      final viewer =
          viewerKp.deriveSessionCipher(hostKp.publicKey, isInitiator: true);
      final host =
          hostKp.deriveSessionCipher(viewerKp.publicKey, isInitiator: false);

      final aadControl = Uint8List.fromList([BvdkkhChannel.control.code]);
      final msg1 = Uint8List.fromList(utf8.encode('hello from viewer'));
      final sealed1 = viewer.encrypt(msg1, aadControl);
      expect(sealed1.length, 8 + msg1.length + 16);
      expect(host.decrypt(sealed1, aadControl), equals(msg1));

      final aadVideo = Uint8List.fromList([BvdkkhChannel.video.code]);
      final msg2 = Uint8List.fromList([0, 0, 0, 1, 0x67, 0x42, 0x00, 0x1F]);
      final sealed2 = host.encrypt(msg2, aadVideo);
      expect(viewer.decrypt(sealed2, aadVideo), equals(msg2));

      // Empty plaintext roundtrip
      final emptySealed = viewer.encrypt(Uint8List(0), aadControl);
      expect(emptySealed.length, 8 + 16);
      expect(host.decrypt(emptySealed, aadControl), isEmpty);

      expect(viewer.sendSeq, 2);
      expect(host.expectedRecvSeq, 2);
      expect(host.sendSeq, 1);
      expect(viewer.expectedRecvSeq, 1);
    });

    test('rejects tampered AAD, tampered ciphertext, wrong direction, and replay',
        () {
      final viewerKp = BvdkkhEphemeralKeyPair.generate();
      final hostKp = BvdkkhEphemeralKeyPair.generate();

      final viewer =
          viewerKp.deriveSessionCipher(hostKp.publicKey, isInitiator: true);
      final host =
          hostKp.deriveSessionCipher(viewerKp.publicKey, isInitiator: false);

      final aadInput = Uint8List.fromList([BvdkkhChannel.input.code]);
      final aadChat = Uint8List.fromList([BvdkkhChannel.chat.code]);
      final pkt0 = viewer.encrypt(Uint8List.fromList([10, 20, 30]), aadInput);
      final pkt1 = viewer.encrypt(Uint8List.fromList([40, 50, 60]), aadInput);

      // AAD tampering fails and does not advance expectedRecvSeq
      expect(() => host.decrypt(pkt0, aadChat), throwsA(anything));
      expect(host.expectedRecvSeq, 0);

      // Wrong directional key fails (viewer cannot decrypt own packet)
      expect(() => viewer.decrypt(pkt0, aadInput), throwsA(anything));

      // Ciphertext tampering fails
      final tampered = Uint8List.fromList(pkt0)..[10] ^= 0xFF;
      expect(() => host.decrypt(tampered, aadInput), throwsA(anything));

      // Skipping ahead to pkt1 succeeds and blocks replay of pkt0 and pkt1
      expect(host.decrypt(pkt1, aadInput), equals([40, 50, 60]));
      expect(() => host.decrypt(pkt0, aadInput), throwsStateError);
      expect(() => host.decrypt(pkt1, aadInput), throwsStateError);

      // Truncated packet fails
      expect(() => host.decrypt(Uint8List(10), aadInput), throwsFormatException);
    });
  });
}
