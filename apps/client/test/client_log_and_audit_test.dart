import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace/core/services/client_log_service.dart';
import 'package:path/path.dart' as p;

void main() {
  test('ClientLogService redacts secrets, rotates files, and exports bundle', () async {
    final tempDir = await Directory.systemTemp.createTemp('bvdkkh_client_log_');
    try {
      final logger = ClientLogService.instance;
      await logger.init(
        overrideLogsDir: tempDir,
        maxFileBytes: 220,
        retentionDays: 14,
      );

      // Write an expired log file that should be pruned on init/next rollover
      final expired = File(p.join(tempDir.path, 'client-2020-01-01.jsonl'));
      await expired.writeAsString('{"msg":"old"}\n');
      await logger.init(
        overrideLogsDir: tempDir,
        maxFileBytes: 220,
        retentionDays: 14,
      );
      expect(await expired.exists(), isFalse);

      logger.warn(
        'auth',
        'Login failed Authorization: Bearer eyJhbGciOiJFZERTQSJ9.secret.sig {"password":"SuperSecret!","refresh_token":"rt_123"}',
        requestId: 'req-abc-123',
      );
      logger.error(
        'api',
        'POST /api/v1/auth/login activation_code=ACT999999999 failed',
      );
      await logger.flush();

      final logFiles = await tempDir
          .list()
          .where((e) => e is File && e.path.endsWith('.jsonl'))
          .cast<File>()
          .toList();
      expect(logFiles.length, greaterThanOrEqualTo(2));

      final combined = (await Future.wait(logFiles.map((f) => f.readAsString())))
          .join('\n');
      expect(combined, contains('[REDACTED]'));
      expect(combined, isNot(contains('SuperSecret!')));
      expect(combined, isNot(contains('rt_123')));
      expect(combined, isNot(contains('ACT999999999')));
      expect(combined, isNot(contains('eyJhbGciOiJFZERTQSJ9')));

      final exportPath = p.join(tempDir.path, 'diag.log');
      final exported = await logger.exportDiagnosticBundle(
        exportPath,
        metadata: {'app_version': '0.1.0'},
      );
      expect(await exported.exists(), isTrue);
      final exportContent = await exported.readAsString();
      expect(exportContent, contains('BVDKKH Workspace Client Diagnostic Log'));
      expect(exportContent, contains('req-abc-123'));
      expect(exportContent, isNot(contains('SuperSecret!')));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
