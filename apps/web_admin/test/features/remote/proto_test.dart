import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';

void main() {
  group('BvdkkhFrame Binary Protocol Tests', () {
    test('channel IDs match bvdkkh-proto/src/frame.rs', () {
      expect(BvdkkhChannel.control.code, 1);
      expect(BvdkkhChannel.video.code, 2);
      expect(BvdkkhChannel.audio.code, 3);
      expect(BvdkkhChannel.input.code, 4);
      expect(BvdkkhChannel.clipboard.code, 5);
      expect(BvdkkhChannel.fileTransfer.code, 6);
      expect(BvdkkhChannel.chat.code, 7);
      expect(BvdkkhChannel.whiteboard.code, 8);
      expect(BvdkkhChannel.ping.code, 9);
      expect(BvdkkhChannel.signaling.code, 10);
      expect(BvdkkhChannel.signaling.isEncryptable, isFalse);
      expect(BvdkkhChannel.control.isEncryptable, isTrue);
    });

    test('encodes and decodes exact 10B BK v1 header with u8 flags', () {
      final frame = BvdkkhFrame.json(
        BvdkkhChannel.control,
        {'type': 'auth_request', 'auto_auth': true},
        flags: BvdkkhProtocolConstants.flagEncrypted |
            BvdkkhProtocolConstants.flagCompressed,
      );
      final encoded = frame.encode();
      expect(encoded[0], 0x42);
      expect(encoded[1], 0x4B);
      expect(encoded[2], 1);
      expect(encoded[3], 1); // BvdkkhChannel.control
      expect(encoded[4], 0x03); // single-byte flags
      expect(encoded[5], 0x00); // reserved
      final len = ByteData.sublistView(encoded).getUint32(6, Endian.big);
      expect(len, encoded.length - 10);

      int consumed = 0;
      final decoded = BvdkkhFrame.tryDecode(encoded, (n) => consumed = n);
      expect(decoded, isNotNull);
      expect(consumed, encoded.length);
      expect(decoded!.channel, BvdkkhChannel.control);
      expect(decoded.flags, 0x03);
      expect(decoded.parseJson()['type'], 'auth_request');
    });

    test('encodes and decodes H264 video packet payload', () {
      final vf = BvdkkhVideoFrame(
        codec: BvdkkhVideoCodec.h264,
        isKey: true,
        width: 1920,
        height: 1080,
        timestampUs: 123456789,
        data: Uint8List.fromList([0, 0, 0, 1, 0x67]),
      );
      final raw = vf.encodePayload();
      final decoded = BvdkkhVideoFrame.decodePayload(raw);
      expect(decoded.codec, BvdkkhVideoCodec.h264);
      expect(decoded.isKey, isTrue);
      expect(decoded.width, 1920);
      expect(decoded.height, 1080);
      expect(decoded.timestampUs, 123456789);
      expect(decoded.data, [0, 0, 0, 1, 0x67]);

      final h265 = BvdkkhVideoFrame(
        codec: BvdkkhVideoCodec.h265,
        isKey: true,
        width: 1280,
        height: 720,
        timestampUs: 42,
        data: Uint8List.fromList([0, 0, 0, 1, 0x40]),
      );
      expect(BvdkkhVideoCodec.h265.code, 5);
      expect(BvdkkhVideoFrame.decodePayload(h265.encodePayload()).codec,
          BvdkkhVideoCodec.h265);
    });

    test('encodes and decodes 14B audio frame header', () {
      final pcm = Uint8List.fromList([0x00, 0x01, 0xFF, 0x7F]);
      final af = BvdkkhAudioFrame(
        codec: BvdkkhAudioCodec.pcm16,
        channels: 2,
        sampleRate: 48000,
        timestampUs: 987654321,
        data: pcm,
      );
      final raw = af.encodePayload();
      expect(raw.length, 14 + pcm.length);
      expect(raw[0], 2);
      expect(raw[1], 2);
      expect(ByteData.sublistView(raw).getUint32(2, Endian.big), 48000);

      final decoded = BvdkkhAudioFrame.decodePayload(raw);
      expect(decoded.codec, BvdkkhAudioCodec.pcm16);
      expect(decoded.channels, 2);
      expect(decoded.sampleRate, 48000);
      expect(decoded.timestampUs, 987654321);
      expect(decoded.data, pcm);

      expect(
        () => BvdkkhAudioFrame.decodePayload(Uint8List(13)),
        throwsFormatException,
      );
      final badCodec = Uint8List.fromList(raw)..[0] = 99;
      expect(
        () => BvdkkhAudioFrame.decodePayload(badCodec),
        throwsFormatException,
      );
    });

    test('encodes and decodes 13B file chunk header', () {
      final chunk = BvdkkhFileChunk(
        transferId: 42,
        offset: 65536 * 3,
        isLast: true,
        data: Uint8List.fromList([1, 2, 3, 4, 5]),
      );
      final raw = chunk.encodePayload();
      expect(raw.length, 13 + 5);
      expect(raw[12], 1);

      final decoded = BvdkkhFileChunk.decodePayload(raw);
      expect(decoded.transferId, 42);
      expect(decoded.offset, 65536 * 3);
      expect(decoded.isLast, isTrue);
      expect(decoded.data, [1, 2, 3, 4, 5]);

      expect(
        () => BvdkkhFileChunk.decodePayload(Uint8List(12)),
        throwsFormatException,
      );
    });

    test('encodes and decodes 9B ping payload', () {
      const ts = 1734567890123;
      const ping = BvdkkhPingPayload(timestampMs: ts, isPong: true);
      final raw = ping.encode();
      expect(raw.length, 9);
      expect(raw[8], 1);

      final decoded = BvdkkhPingPayload.decode(raw);
      expect(decoded.timestampMs, ts);
      expect(decoded.isPong, isTrue);
      expect(() => BvdkkhPingPayload.decode(Uint8List(8)), throwsFormatException);
    });

    test('maps BvdkkhControlKey to Rust RemoteControlKey snake_case names', () {
      expect(BvdkkhControlKey.enter.wireName, 'return');
      expect(BvdkkhControlKey.ctrlAltDel.wireName, 'ctrl_alt_del');
      expect(BvdkkhControlKey.lockScreen.wireName, 'lock_screen');
      expect(BvdkkhControlKey.downArrow.wireName, 'down_arrow');
      expect(BvdkkhControlKey.capsLock.wireName, 'caps_lock');
      expect(BvdkkhControlKey.lControl.wireName, 'l_control');
      expect(BvdkkhControlKey.numpadEnter.wireName, 'numpad_enter');

      final keyJson = BvdkkhKeyEvent(
        down: true,
        controlKey: BvdkkhControlKey.enter,
        modifiers: [BvdkkhControlKey.lShift, BvdkkhControlKey.ctrlAltDel],
      ).toJson();
      expect(keyJson['control_key'], 'return');
      expect(keyJson['modifiers'], ['l_shift', 'ctrl_alt_del']);
    });

    test('parses Rust ClipboardSync, FileDirectory, and WhiteboardStroke JSON',
        () {
      final cb = BvdkkhClipboardMsg.fromJson({
        'type': 'clipboard_sync',
        'text': 'hello hospital',
        'compressed': false,
      });
      expect(utf8.decode(cb.content), 'hello hospital');
      expect(cb.toSyncJson()['type'], 'clipboard_sync');

      final dir = BvdkkhFileDirectory.fromJson({
        'type': 'dir_list',
        'request_id': 77,
        'path': r'C:\',
        'entries': [
          {
            'name': 'D:',
            'entry_type': 'dir_drive',
            'size': 0,
            'modified_time': 1700000100,
          },
          {
            'name': 'Shortcut',
            'entry_type': 'dir_link',
            'size': 0,
            'modified_time': 1700000200,
          },
        ],
      });
      expect(dir.id, 77);
      expect(dir.entries[0].entryType, BvdkkhFileEntryType.dir);
      expect(dir.entries[0].modifiedTime, 1700000100);
      expect(dir.entries[1].entryType, BvdkkhFileEntryType.symlink);

      const stroke = BvdkkhWhiteboardStroke(
        colorHex: '#FF00AA',
        strokeWidth: 4.0,
        normalizedPoints: [
          [0.1, 0.2],
          [0.3, 0.4],
        ],
      );
      final controlJson = stroke.toControlJson(strokeId: 's-1');
      expect(controlJson['type'], 'whiteboard_stroke');
      expect(controlJson['color_argb'], 0xFFFF00AA);
      final parsedStroke = BvdkkhWhiteboardStroke.fromJson(controlJson);
      expect(parsedStroke.colorHex, '#FF00AA');
      expect(parsedStroke.strokeWidth, 4.0);
    });
  });
}
