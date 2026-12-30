import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/utils/os_utils.dart';

void main() {
  group('os_utils Tests', () {
    test(
        'formatOs removes windows/ prefix and formats Windows versions cleanly',
        () {
      expect(
        formatOs('windows / Windows 7 Ultimate - 0 (7601)'),
        'Windows 7 Ultimate',
      );
      expect(
        formatOs('windows / Windows 10 Pro - 10 (15063)'),
        'Windows 10 Pro',
      );
      expect(
        formatOs('windows / Windows 10 Pro - 10 (19045.3803)'),
        'Windows 10 Pro',
      );
      expect(
        formatOs('windows / Windows 11 Home Single Language - 11 (26200)'),
        'Windows 11 Home Single Language',
      );
      expect(formatOs('windows / Windows 10'), 'Windows 10');
      expect(formatOs('windows/Windows 7 Ultimate'), 'Windows 7 Ultimate');
      expect(formatOs('windows'), 'Windows');
    });

    test('formatOs cleans Linux, macOS, Android, and iOS', () {
      expect(formatOs('linux / Ubuntu 22.04.3 LTS'), 'Ubuntu 22.04.3 LTS');
      expect(
        formatOs('linux / Debian GNU/Linux 12 (bookworm)'),
        'Debian GNU/Linux 12 (bookworm)',
      );
      expect(formatOs('linux'), 'Linux');
      expect(formatOs('darwin / macOS 14.2.1'), 'macOS 14.2.1');
      expect(formatOs('darwin'), 'macOS');
      expect(formatOs('android / Android 14'), 'Android 14');
      expect(formatOs('ios / iOS 17.2'), 'iOS 17.2');
    });

    test('formatOs handles empty, null and custom fallbacks', () {
      expect(formatOs(''), '—');
      expect(formatOs(null), '—');
      expect(formatOs('   '), '—');
      expect(formatOs('', fallback: 'Windows'), 'Windows');
      expect(formatOs(null, fallback: 'Unknown'), 'Unknown');
    });
  });
}
