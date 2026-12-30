import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/crypto/bvdkkh_session_crypto.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/connection_models.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/file_transfer_service.dart';

void main() {
  group('FileTransferService & BvdkkhFileEntry Tests', () {
    test('creates dedicated FileTransferService and parses BvdkkhFileEntry', () {
      final conn = BvdkkhRemoteConnection(const ConnectionConfig(
        peerId: '102938475',
        rendezvousServer: '172.16.3.28',
      ));
      final ft = FileTransferService(conn);
      expect(ft.connection.config.isFileTransfer, isTrue);

      final entry = BvdkkhFileEntry.fromJson({
        'name': 'benh_an.pdf',
        'entry_type': 'file',
        'size': 2048,
        'modified_time': 1700000000,
      });
      expect(entry.isDir, isFalse);
      expect(entry.size, 2048);
      expect(entry.modifiedTime, 1700000000);

      ft.dispose();
      conn.dispose();
    });

    test('sends Rust-aligned FileControlMsg JSON and binary FileChunk uploads',
        () async {
      final sent = <BvdkkhFrame>[];
      final conn = BvdkkhRemoteConnection(
        const ConnectionConfig(
          peerId: '102938475',
          rendezvousServer: '172.16.3.28',
          isFileTransfer: true,
        ),
        onFrameSent: sent.add,
      );

      // Complete handshake so connection status is connected
      conn.submitPassword('secret');
      final viewerPub = Uint8List.fromList(
        (sent.removeLast().parseJson()['ephemeral_public_key'] as List)
            .cast<int>(),
      );
      final hostKp = BvdkkhEphemeralKeyPair.generate();
      final hostCipher =
          hostKp.deriveSessionCipher(viewerPub, isInitiator: false);
      conn.handleIncomingFrameForTest(BvdkkhFrame.json(BvdkkhChannel.control, {
        'type': 'auth_result',
        'success': true,
        'ephemeral_public_key': hostKp.publicKey.toList(),
      }));

      final ft = FileTransferService(conn);
      final payload = Uint8List.fromList(List.generate(12, (i) => i));
      await ft.uploadFile(r'C:\Temp', 'note.bin', payload);

      expect(sent.length, 3);
      for (final f in sent) {
        expect(f.channel, BvdkkhChannel.fileTransfer);
        expect(f.flags & BvdkkhProtocolConstants.flagEncrypted, 0x01);
      }

      final aad = Uint8List.fromList([BvdkkhChannel.fileTransfer.code]);
      final startJson = BvdkkhFrame(
        channel: BvdkkhChannel.fileTransfer,
        payload: hostCipher.decrypt(sent[0].payload, aad),
      ).parseJson();
      expect(startJson['type'], 'upload_start');
      expect(startJson['remote_dir'], r'C:\Temp');
      expect(startJson['filename'], 'note.bin');
      expect(startJson['total_bytes'], 12);
      final transferId = startJson['transfer_id'] as int;

      final chunk = BvdkkhFileChunk.decodePayload(
        hostCipher.decrypt(sent[1].payload, aad),
      );
      expect(chunk.transferId, transferId);
      expect(chunk.offset, 0);
      expect(chunk.isLast, isTrue);
      expect(chunk.data, payload);

      final doneJson = BvdkkhFrame(
        channel: BvdkkhChannel.fileTransfer,
        payload: hostCipher.decrypt(sent[2].payload, aad),
      ).parseJson();
      expect(doneJson['type'], 'transfer_done');
      expect(doneJson['transfer_id'], transferId);
      expect(doneJson['total_bytes'], 12);

      ft.dispose();
      conn.dispose();
    });
  });
}
