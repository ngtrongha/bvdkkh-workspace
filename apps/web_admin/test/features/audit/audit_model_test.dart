import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/models/audit_model.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/models/file_transfer_model.dart';

void main() {
  group('AuditModel Non-IT Friendly Tests', () {
    test('fromJson parses correctly and generates friendly titles', () {
      final json = {
        'id': 101,
        'action': 'connect',
        'conn_id': 12345,
        'device_code': '987 654 321',
        'peer_id': '123 456 789',
        'ip': '192.168.1.55',
        'created_at': '2026-08-20 14:00:00',
        'type': 0,
        'session_id': 'sess-uuid-001',
      };

      final audit = AuditModel.fromJson(json);

      expect(audit.id, 101);
      expect(audit.fromId, '123 456 789');
      expect(audit.toId, '987 654 321');
      expect(audit.friendlyActionTitle, 'Phiên điều khiển từ xa');
      expect(audit.friendlySummary, '123 456 789 → 987 654 321');
      expect(audit.networkType, 'Mạng nội bộ (LAN BV)');
      expect(audit.isInternalNetwork, true);
    });

    test('networkType identifies internet IP', () {
      final json = {
        'id': 102,
        'action': 'connect',
        'device_code': '987 654 321',
        'ip': '113.161.45.22',
        'created_at': '2026-08-20 14:05:00',
      };

      final audit = AuditModel.fromJson(json);
      expect(audit.isInternalNetwork, false);
      expect(audit.networkType, 'Mạng bên ngoài (Internet)');
      // Verify unauthenticated connection does NOT duplicate ID
      expect(audit.fromId, '');
      expect(audit.isAuthenticatedSession, false);
      expect(audit.friendlyActionTitle, 'Yêu cầu kết nối (Chưa xác thực)');
      expect(audit.friendlySummary, 'Từ IP 113.161.45.22 → 987 654 321');
    });

    test('fromJson parses peer JSON array and peerName correctly', () {
      final json = {
        'id': 103,
        'action': 'connect',
        'conn_id': 12346,
        'device_code': '528558118',
        'peer': '["398614993", "IT-Support"]',
        'ip': '10.0.2.9',
        'created_at': '2026-08-25 08:05:07',
        'type': 0,
      };

      final audit = AuditModel.fromJson(json);
      expect(audit.fromId, '398614993');
      expect(audit.peerName, 'IT-Support');
      expect(audit.toId, '528558118');
      expect(audit.isAuthenticatedSession, true);
      expect(audit.friendlyActionTitle, 'Phiên điều khiển từ xa');
      expect(audit.friendlySummary, '398614993 (IT-Support) → 528558118');
    });

    test('fromJson parses to_hostname, device_ip, and raw_ip properly', () {
      final json = {
        'id': 104,
        'action': 'connect',
        'conn_id': 12347,
        'device_code': '1269884809',
        'to_hostname': 'PC-Linh-KhoaNhi',
        'device_ip': '192.168.1.150',
        'raw_ip': '172.21.0.3',
        'ip': '192.168.1.150',
        'peer_id': 'ha-nguyen-web',
        'peer_name': 'Hà Nguyễn',
        'created_at': '2026-08-28 16:06:09',
      };

      final audit = AuditModel.fromJson(json);
      expect(audit.toHostname, 'PC-Linh-KhoaNhi');
      expect(audit.deviceIp, '192.168.1.150');
      expect(audit.rawIp, '172.21.0.3');
      expect(audit.ip, '192.168.1.150');
      expect(audit.friendlySummary, 'ha-nguyen-web (Hà Nguyễn) → PC-Linh-KhoaNhi (1269884809)');
    });
  });

  group('FileTransferModel Non-IT Friendly Tests', () {
    test('fromJson extracts file name, directory, and stream flow cleanly', () {
      final json = {
        'id': 201,
        'device_code': '987 654 321',
        'to_hostname': 'PC-Huyen',
        'peer_id': '123 456 789',
        'path': r'C:\Hospital\Reports\BenhAn_2026.pdf',
        'type': 1,
        'created_at': '2026-08-20 14:10:00',
      };

      final transfer = FileTransferModel.fromJson(json);

      expect(transfer.fileName, 'BenhAn_2026.pdf');
      expect(transfer.toHostname, 'PC-Huyen');
      expect(transfer.directionTitle, 'Gửi lên máy đích (Upload)');
      expect(transfer.friendlySummary, '123 456 789 → PC-Huyen (987 654 321)');
    });

    test('fromJson recovers Ctrl+C / Ctrl+V clipboard file name and size from info when path is empty', () {
      final json = {
        'id': 202,
        'device_code': '222886985',
        'to_hostname': 'yhct-gbn',
        'peer_id': '281202709',
        'path': '',
        'info': '{"files":[["C:\\\\Users\\\\KTV\\\\Desktop\\\\DS_BenhNhan.xlsx",102400]],"ip":"172.16.3.50","name":"KTV-Truc","num":1}',
        'type': 1,
        'created_at': '2026-10-08 14:26:42',
      };

      final transfer = FileTransferModel.fromJson(json);

      expect(transfer.isClipboard, true);
      expect(transfer.fileName, 'DS_BenhNhan.xlsx');
      expect(transfer.directoryPath, 'C:/Users/KTV/Desktop');
      expect(transfer.fileCount, 1);
      expect(transfer.totalSize, 102400);
      expect(transfer.formattedTotalSize, '100.0 KB');
      expect(transfer.peerName, 'KTV-Truc');
      expect(transfer.friendlySummary, '281202709 (KTV-Truc) → yhct-gbn (222886985)');
    });

    test('fromJson formats multi-file Ctrl+C / Ctrl+V clipboard batch and directory uploads accurately', () {
      final multiClipJson = {
        'id': 203,
        'device_code': '478231728',
        'to_hostname': 'san-gb4',
        'peer_id': '281202709',
        'path': r'D:\Drivers\printer.inf',
        'raw_path': '',
        'is_clipboard': true,
        'file_count': 3,
        'total_size': 2097152,
        'files': [
          {'name': r'D:\Drivers\printer.inf', 'size': 1048576},
          {'name': r'D:\Drivers\printer.cat', 'size': 524288},
          {'name': r'D:\Drivers\printer.dll', 'size': 524288},
        ],
        'type': 1,
        'created_at': '2026-10-08 08:58:10',
      };

      final multiTransfer = FileTransferModel.fromJson(multiClipJson);
      expect(multiTransfer.isClipboard, true);
      expect(multiTransfer.fileName, 'printer.inf (+2 tệp khác)');
      expect(multiTransfer.directoryPath, 'D:/Drivers');
      expect(multiTransfer.formattedTotalSize, '2.00 MB');
      expect(multiTransfer.files.length, 3);

      final dirUploadJson = {
        'id': 204,
        'device_code': '532718243',
        'to_hostname': 'cntt-tuan',
        'peer_id': 'Phước CNTT-web',
        'path': 'C:/Users/Public/Downloads',
        'is_file': false,
        'info': '{"files":[["ultraview_setup.exe",3145728]],"ip":"172.16.1.10","name":"Phước CNTT-web","num":1}',
        'type': 1,
        'created_at': '2026-10-07 21:01:38',
      };

      final dirTransfer = FileTransferModel.fromJson(dirUploadJson);
      expect(dirTransfer.isClipboard, false);
      expect(dirTransfer.fileName, 'ultraview_setup.exe');
      expect(dirTransfer.directoryPath, 'C:/Users/Public/Downloads');
    });
  });
}
