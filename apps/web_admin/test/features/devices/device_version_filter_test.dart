import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/bloc/device_bloc.dart';

void main() {
  group('Device Version Filter Tests', () {
    test('DeviceFetchRequested correctly retains version parameter', () {
      final event = DeviceFetchRequested(
        page: 1,
        pageSize: 20,
        version: '1.5.17',
        status: 'online',
      );

      expect(event.version, '1.5.17');
      expect(event.page, 1);
      expect(event.status, 'online');
    });

    test('DeviceLoaded retains selectedVersion and copyWith updates it', () {
      final loaded = DeviceLoaded(
        devices: const [],
        total: 0,
        currentPage: 1,
        pageSize: 10,
        selectedVersion: '1.5.17',
      );

      expect(loaded.selectedVersion, '1.5.17');

      final updated = loaded.copyWith(selectedVersion: '1.4.8');
      expect(updated.selectedVersion, '1.4.8');

      final cleared = loaded.copyWith(selectedVersion: '');
      expect(cleared.selectedVersion, '');
    });

    test('DeviceModel parses version from json properly', () {
      final json = {
        'id': 10,
        'device_code': '987654321',
        'hostname': 'PC-VIP-01',
        'username': 'doctor',
        'os': 'Windows 10 Pro',
        'memory': '32 GB',
        'cpu': 'Intel Core i9',
        'version': '1.5.17',
        'status': 1,
        'disabled': false,
        'is_online': true,
        'conns': 1,
        'ip': '172.16.3.100',
        'note': 'Khoa Ngoại',
        'group_name': 'Khoa Lâm Sàng',
        'group_guid': 'group-guid-99',
        'hardware_info': '',
        'network_info': '',
        'allow_auto_password': true,
        'created_at': '2026-10-20 10:00:00',
        'updated_at': '2026-10-20 12:00:00',
      };

      final device = DeviceModel.fromJson(json);
      expect(device.version, '1.5.17');
      expect(device.displayOs, 'Windows 10 Pro');
    });
  });
}
