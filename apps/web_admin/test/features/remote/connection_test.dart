import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/crypto/bvdkkh_session_crypto.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/connection_models.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';

void main() {
  group('BvdkkhRemoteConnection Lifecycle & E2EE Tests', () {
    test('resolves clean-room signal and relay WS URLs', () {
      final conn = BvdkkhRemoteConnection(const ConnectionConfig(
        peerId: '102938475',
        rendezvousServer: '172.16.3.28',
        sessionToken: 'jwt-token',
      ));
      expect(conn.status, ConnectionStatus.idle);
      expect(conn.resolveSignalWsUrl(), 'ws://172.16.3.28:21114/ws/bvdkkh/signal');
      expect(conn.resolveRelayWsUrl(), 'ws://172.16.3.28:21114/ws/bvdkkh/relay');
      expect(conn.options['show-remote-cursor'], isTrue);
      conn.dispose();

      final connWithOverride = BvdkkhRemoteConnection(const ConnectionConfig(
        peerId: '102938475',
        rendezvousServer: '172.16.3.28',
        relayWsUrl: 'wss://172.16.3.28/ws/bvdkkh/signal',
      ));
      expect(connWithOverride.resolveSignalWsUrl(),
          'wss://172.16.3.28/ws/bvdkkh/signal');
      expect(connWithOverride.resolveRelayWsUrl(),
          'wss://172.16.3.28/ws/bvdkkh/relay');
      connWithOverride.dispose();
    });

    test('performs X25519 E2EE handshake and encrypts/decrypts channel frames',
        () async {
      final sentFrames = <BvdkkhFrame>[];
      final events = <RemoteEvent>[];
      final audioFrames = <BvdkkhAudioFrame>[];
      final fileResponses = <BvdkkhFileResponse>[];

      final conn = BvdkkhRemoteConnection(
        const ConnectionConfig(
          peerId: '102938475',
          rendezvousServer: '172.16.3.28',
          sessionToken: 'jwt-token',
          autoAuthAllowed: true,
        ),
        onFrameSent: sentFrames.add,
      );
      conn.eventStream.listen(events.add);
      conn.audioFrameStream.listen(audioFrames.add);
      conn.fileResponseStream.listen(fileResponses.add);

      // 1. relay_bound triggers plaintext auth_request with ephemeral pubkey & auto_auth=true
      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.signaling, {
        'type': 'relay_bound',
        'session_id': 'sess-1',
        'role': 'viewer',
      }));
      expect(sentFrames.length, 1);
      final authReqFrame = sentFrames.removeLast();
      expect(authReqFrame.channel, BvdkkhChannel.control);
      expect(authReqFrame.flags, 0);
      final authReq = authReqFrame.parseJson();
      expect(authReq['type'], 'auth_request');
      expect(authReq['auto_auth'], isTrue);
      final viewerPub = Uint8List.fromList(
        (authReq['ephemeral_public_key'] as List).cast<int>(),
      );
      expect(viewerPub.length, 32);

      // 2. Host derives responder cipher and replies plaintext auth_result
      final hostKp = BvdkkhEphemeralKeyPair.generate();
      final hostCipher = hostKp.deriveSessionCipher(viewerPub, isInitiator: false);
      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.control, {
        'type': 'auth_result',
        'success': true,
        'error': null,
        'ephemeral_public_key': hostKp.publicKey.toList(),
        'peer_info': {
          'device_code': '102938475',
          'username': 'admin',
          'hostname': 'PC-KHOA-NOI',
          'platform': 'windows',
          'version': '2.0.0',
          'current_display': 0,
          'displays': [],
        },
      }));
      expect(conn.status, ConnectionStatus.connected);
      expect(conn.isSecure, isTrue);
      expect(conn.peerInfo?.hostname, 'PC-KHOA-NOI');

      // 3. Viewer outbound switchWindowsSession sends encrypted windows_sid
      conn.switchWindowsSession(3);
      final sysFrame = sentFrames.removeLast();
      expect(sysFrame.channel, BvdkkhChannel.control);
      expect(sysFrame.flags & BvdkkhProtocolConstants.flagEncrypted, 0x01);
      final sysJson = jsonDecode(utf8.decode(hostCipher.decrypt(
        sysFrame.payload,
        Uint8List.fromList([BvdkkhChannel.control.code]),
      ))) as Map<String, dynamic>;
      expect(sysJson['windows_sid'], 3);
      expect(sysJson.containsKey('sid'), isFalse);

      // 4. Host sends encrypted Ping -> viewer replies encrypted Pong
      final pingTs = DateTime.now().millisecondsSinceEpoch - 25;
      final pingPlain =
          BvdkkhPingPayload(timestampMs: pingTs, isPong: false).encode();
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.ping,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          pingPlain,
          Uint8List.fromList([BvdkkhChannel.ping.code]),
        ),
      ));
      final pongFrame = sentFrames.removeLast();
      expect(pongFrame.channel, BvdkkhChannel.ping);
      final pongDecoded = BvdkkhPingPayload.decode(hostCipher.decrypt(
        pongFrame.payload,
        Uint8List.fromList([BvdkkhChannel.ping.code]),
      ));
      expect(pongDecoded.isPong, isTrue);
      expect(pongDecoded.timestampMs, pingTs);

      // 5. Host sends encrypted Pong -> emits ping_rtt
      final pongPlain =
          BvdkkhPingPayload(timestampMs: pingTs, isPong: true).encode();
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.ping,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          pongPlain,
          Uint8List.fromList([BvdkkhChannel.ping.code]),
        ),
      ));
      await Future<void>.delayed(Duration.zero);
      expect(events.any((e) => e.type == 'ping_rtt' && (e.data as int) >= 0),
          isTrue);

      // 6. Host sends encrypted BackNotification + ElevationResponse
      final bnBytes = Uint8List.fromList(utf8.encode(jsonEncode({
        'type': 'back_notification',
        'block_input_state': true,
        'privacy_mode_state': false,
        'uac_active': true,
        'foreground_elevated': true,
      })));
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.control,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          bnBytes,
          Uint8List.fromList([BvdkkhChannel.control.code]),
        ),
      ));
      final elevBytes = Uint8List.fromList(utf8.encode(jsonEncode({
        'type': 'elevation_response',
        'status': 'Ok',
      })));
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.control,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          elevBytes,
          Uint8List.fromList([BvdkkhChannel.control.code]),
        ),
      ));

      // 7. Host sends encrypted AudioFrame (14B header) & FileChunk (13B header)
      final audioBytes = BvdkkhAudioFrame(
        codec: BvdkkhAudioCodec.pcm16,
        channels: 2,
        sampleRate: 48000,
        data: Uint8List.fromList([0, 0, 1, 0]),
      ).encodePayload();
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.audio,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          audioBytes,
          Uint8List.fromList([BvdkkhChannel.audio.code]),
        ),
      ));
      final chunkBytes = BvdkkhFileChunk(
        transferId: 9,
        offset: 0,
        isLast: true,
        data: Uint8List.fromList([7, 8, 9]),
      ).encodePayload();
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.fileTransfer,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          chunkBytes,
          Uint8List.fromList([BvdkkhChannel.fileTransfer.code]),
        ),
      ));
      final actionOkBytes = Uint8List.fromList(utf8.encode(jsonEncode({
        'type': 'action_ok',
        'request_id': 55,
      })));
      conn.handleIncomingFrameForTest(BvdkkhFrame(
        channel: BvdkkhChannel.fileTransfer,
        flags: BvdkkhProtocolConstants.flagEncrypted,
        payload: hostCipher.encrypt(
          actionOkBytes,
          Uint8List.fromList([BvdkkhChannel.fileTransfer.code]),
        ),
      ));

      await Future<void>.delayed(Duration.zero);
      expect(conn.options['block-input'], isTrue);
      expect(conn.options['privacy-mode'], isFalse);
      expect(events.any((e) => e.type == 'uac' && e.data == true), isTrue);
      expect(
        events.any(
            (e) => e.type == 'foreground_window_elevated' && e.data == true),
        isTrue,
      );
      expect(
        events.any((e) => e.type == 'elevation_response' && e.data == 'Ok'),
        isTrue,
      );
      expect(audioFrames.length, 1);
      expect(audioFrames.first.sampleRate, 48000);
      expect(fileResponses.length, 2);
      expect(fileResponses[0].block?.id, 9);
      expect(fileResponses[0].block?.data, [7, 8, 9]);
      expect(fileResponses[1].actionOkRequestId, 55);

      conn.dispose();
    });

    test('handles session_reject, session_close, and auth failure', () {
      final conn = BvdkkhRemoteConnection(const ConnectionConfig(
        peerId: '102938475',
        rendezvousServer: '172.16.3.28',
      ));

      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.signaling, {
        'type': 'session_reject',
        'session_id': 's1',
        'code': 'offline',
        'message': 'Host is offline',
      }));
      expect(conn.status, ConnectionStatus.error);
      expect(conn.errorMessage, 'Host is offline');

      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.signaling, {
        'type': 'session_close',
        'session_id': 's1',
        'reason': 'ended',
      }));
      expect(conn.status, ConnectionStatus.disconnected);

      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.control, {
        'type': 'auth_result',
        'success': false,
        'error': 'Wrong password',
      }));
      expect(conn.status, ConnectionStatus.passwordRequired);
      expect(conn.errorMessage, 'Wrong password');
      conn.dispose();
    });
  });
}
