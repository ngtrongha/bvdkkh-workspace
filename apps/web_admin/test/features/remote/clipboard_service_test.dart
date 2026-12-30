import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/clipboard/clipboard_service.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';

void main() {
  group('ClipboardService Tests', () {
    test('handles remote clipboard text and anti-loop deduplication', () async {
      final svc = ClipboardService();
      final received = <String>[];
      svc.textStream.listen(received.add);

      await svc.handleRemoteClipboard(BvdkkhClipboardMsg(
        content: Uint8List.fromList(utf8.encode('Hello BVDKKH')),
      ));
      await svc.handleRemoteClipboard(BvdkkhClipboardMsg(
        content: Uint8List.fromList(utf8.encode('Hello BVDKKH')),
      ));
      await Future<void>.delayed(Duration.zero);

      expect(received, ['Hello BVDKKH']);
      svc.dispose();
    });

    test('detects remote file path in clipboard', () async {
      final svc = ClipboardService();
      final files = <RemoteFileClipboardEvent>[];
      svc.fileClipboardStream.listen(files.add);

      await svc.handleRemoteClipboard(BvdkkhClipboardMsg(
        content: Uint8List.fromList(utf8.encode(r'D:\report.pdf')),
      ));
      await Future<void>.delayed(Duration.zero);

      expect(files.length, 1);
      expect(files.first.filename, 'report.pdf');
      svc.dispose();
    });
  });
}
