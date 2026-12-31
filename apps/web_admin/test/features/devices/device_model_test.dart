// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';

void main() {
  group('DeviceModel Tests', () {
    test(
        'hardware serials and GPU identifiers remain distinct after API parsing',
        () {
      final device = DeviceModel.fromJson({
        'id': 1,
        'device_code': '123',
        'hardware_info': jsonEncode({
          'cpu_details': {'SerialNumber': '', 'ProcessorId': 'CPU-ID'},
          'ram_modules': [
            {'SerialNumber': 'RAM-123'}
          ],
          'storage_drives': [
            {'SerialNumber': 'SSD-123'},
            {'SerialNumber': 'HDD-456'}
          ],
          'gpus': [
            {
              'SerialNumber': 'GPU-SERIAL',
              'UUID': 'GPU-UUID',
              'PNPDeviceID': 'PCI-ID'
            },
            {'SerialNumber': '', 'PNPDeviceID': 'PCI-ID-2'},
          ],
        }),
      });
      expect(device.cpuDetails?['SerialNumber'], isEmpty);
      expect(device.cpuDetails?['ProcessorId'], 'CPU-ID');
      expect(device.ramModules.single['SerialNumber'], 'RAM-123');
      expect(device.storageDrives.map((d) => d['SerialNumber']),
          ['SSD-123', 'HDD-456']);
      expect(device.gpus.first['SerialNumber'], 'GPU-SERIAL');
      expect(device.gpus.first['UUID'], 'GPU-UUID');
      expect(device.gpus.last['SerialNumber'], isEmpty);
      expect(device.gpus.last['PNPDeviceID'], 'PCI-ID-2');
    });

    test('fromJson parses note correctly', () {
      final json = {
        'id': 1,
        'device_code': '123456789',
        'hostname': 'DESKTOP-TEST',
        'username': 'admin',
        'os': 'Windows 11',
        'memory': '16 GB',
        'cpu': 'Intel Core i7',
        'version': '1.3.0',
        'status': 1,
        'disabled': false,
        'is_online': true,
        'conns': 0,
        'ip': '192.168.1.50',
        'note': 'Phòng Kế toán - Tầng 2',
        'group_name': 'Kế toán',
        'group_guid': 'group-guid-1',
        'hardware_info': '',
        'network_info': '',
        'allow_auto_password': true,
        'created_at': '2026-08-20 10:00:00',
        'updated_at': '2026-08-20 12:00:00',
      };

      final device = DeviceModel.fromJson(json);

      expect(device.id, 1);
      expect(device.deviceCode, '123456789');
      expect(device.hostname, 'DESKTOP-TEST');
      expect(device.note, 'Phòng Kế toán - Tầng 2');
      expect(device.isOnline, true);
    });

    test('copyWith updates note properly', () {
      const device = DeviceModel(
        id: 1,
        deviceCode: '123456789',
        hostname: 'DESKTOP-TEST',
        username: 'admin',
        os: 'Windows 11',
        memory: '16 GB',
        cpu: 'Intel Core i7',
        version: '1.3.0',
        status: 1,
        disabled: false,
        isOnline: true,
        conns: 0,
        ip: '192.168.1.50',
        note: 'Ghi chú cũ',
        groupName: 'Kế toán',
        groupGuid: 'group-guid-1',
        hardwareInfo: '',
        networkInfo: '',
        createdAt: '2026-08-20 10:00:00',
        updatedAt: '2026-08-20 12:00:00',
      );

      final updated = device.copyWith(note: 'Ghi chú mới đã sửa');

      expect(updated.note, 'Ghi chú mới đã sửa');
      expect(updated.deviceCode, device.deviceCode);
      expect(updated.hostname, device.hostname);
    });

    test('displayOs formats raw OS strings cleanly', () {
      DeviceModel makeWithOs(String os) {
        return DeviceModel(
          id: 1,
          deviceCode: '123',
          hostname: 'PC',
          username: 'user',
          os: os,
          memory: '',
          cpu: '',
          version: '',
          status: 1,
          disabled: false,
          isOnline: true,
          conns: 0,
          ip: '',
          groupName: '',
          groupGuid: '',
          hardwareInfo: '',
          networkInfo: '',
          createdAt: '',
          updatedAt: '',
        );
      }

      // Windows with prefix and build number
      expect(makeWithOs('windows / Windows 10 Pro - 10 (19045.3803)').displayOs, 'Windows 10 Pro');
      expect(makeWithOs('windows / Windows 10').displayOs, 'Windows 10');
      expect(makeWithOs('windows / Windows 11 Home Single Language - 11 (26200)').displayOs, 'Windows 11 Home Single Language');
      expect(makeWithOs('windows / Windows 7 Ultimate - 0 (7601.24544)').displayOs, 'Windows 7 Ultimate');
      expect(makeWithOs('windows').displayOs, 'Windows');

      // Linux / macOS / Android / iOS
      expect(makeWithOs('linux / Ubuntu 22.04.3 LTS').displayOs, 'Ubuntu 22.04.3 LTS');
      expect(makeWithOs('linux / Debian GNU/Linux 12 (bookworm)').displayOs, 'Debian GNU/Linux 12 (bookworm)');
      expect(makeWithOs('linux').displayOs, 'Linux');
      expect(makeWithOs('darwin / macOS 14.2.1').displayOs, 'macOS 14.2.1');
      expect(makeWithOs('darwin').displayOs, 'macOS');
      expect(makeWithOs('android / Android 14').displayOs, 'Android 14');
      expect(makeWithOs('ios / iOS 17.2').displayOs, 'iOS 17.2');

      // Empty fallback
      expect(makeWithOs('').displayOs, '—');
    });

    test('macAddresses and primaryMac extract clean MACs correctly', () {
      final json = {
        'id': 1,
        'device_code': '123456',
        'hostname': 'PC-LAN',
        'username': 'user',
        'os': 'Windows 11',
        'memory': '16 GB',
        'cpu': 'Intel',
        'version': '1.3.0',
        'status': 1,
        'disabled': false,
        'is_online': false,
        'conns': 0,
        'ip': '192.168.1.100',
        'group_name': '',
        'group_guid': '',
        'hardware_info': '',
        'network_info': '[{"name":"Ethernet","mac":"00:11:22:33:44:55","ips":["192.168.1.100/24"]},{"name":"Virtual","mac":"00:00:00:00:00:00","ips":["10.0.0.1"]},{"name":"WiFi","mac":"AA:BB:CC:DD:EE:FF","ips":["192.168.1.105/24"]}]',
        'created_at': '',
        'updated_at': '',
      };

      final device = DeviceModel.fromJson(json);

      expect(device.hasMacAddress, true);
      expect(device.macAddresses.length, 2);
      expect(device.macAddresses, ['00:11:22:33:44:55', 'AA:BB:CC:DD:EE:FF']);
      expect(device.primaryMac, '00:11:22:33:44:55');
    });

    test('hasValidHostname and displayName handle localhost and placeholders', () {
      final devValid = DeviceModel.fromJson({
        'id': 1,
        'device_code': '999888777',
        'hostname': 'PC-CAPCUU-01',
        'username': 'bs.tuan',
        'note': 'Phòng Cấp cứu',
      });
      expect(devValid.hasValidHostname, true);
      expect(devValid.displayName, 'PC-CAPCUU-01');

      final devLocalhost = DeviceModel.fromJson({
        'id': 2,
        'device_code': '999888778',
        'hostname': 'localhost',
        'username': 'bs.nam',
        'note': 'Phòng Khám 02',
      });
      expect(devLocalhost.hasValidHostname, false);
      expect(devLocalhost.displayName, 'Phòng Khám 02');

      final devUnknown = DeviceModel.fromJson({
        'id': 3,
        'device_code': '999888779',
        'hostname': 'unknown',
        'username': 'yta.hoa',
      });
      expect(devUnknown.hasValidHostname, false);
      expect(devUnknown.displayName, 'yta.hoa');

      final devEmpty = DeviceModel.fromJson({
        'id': 4,
        'device_code': '999888780',
        'hostname': '',
      });
      expect(devEmpty.hasValidHostname, false);
      expect(devEmpty.displayName, '999888780');
    });

    test('parses detailed hardware information correctly', () {
      final hwJson = jsonEncode({
        'motherboard': {
          'Manufacturer': 'ASUS',
          'Product': 'PRIME H510M-K',
          'SerialNumber': '210584729100123',
          'Version': 'Rev 1.xx'
        },
        'bios': {
          'Manufacturer': 'American Megatrends Inc.',
          'Version': '1201',
          'SerialNumber': 'MB-12345',
          'ReleaseDate': '2023-04-12'
        },
        'system': {
          'Manufacturer': 'ASUSTeK COMPUTER INC.',
          'Model': 'System Product Name',
          'SystemType': 'x64-based PC',
          'UUID': '4C4C4544-004B-3910-8054-B2C04F473332'
        },
        'cpu_details': {
          'Name': '11th Gen Intel(R) Core(TM) i5-11400 @ 2.60GHz',
          'Manufacturer': 'GenuineIntel',
          'ProcessorId': 'BFEBFBFF000806C1',
          'Cores': 6,
          'Threads': 12,
          'MaxClockSpeed': 2600,
          'Socket': 'LGA1200'
        },
        'ram_modules': [
          {
            'DeviceLocator': 'ChannelA-DIMM0',
            'CapacityGB': 8,
            'Speed': 3200,
            'Manufacturer': 'Kingston',
            'PartNumber': 'KF432C16BB/8',
            'SerialNumber': 'A1B2C3D4'
          }
        ],
        'storage_drives': [
          {
            'Model': 'Samsung SSD 980 500GB',
            'SerialNumber': 'S64CNX0T123456',
            'SizeGB': 500.0,
            'InterfaceType': 'NVMe',
            'MediaType': 'SSD',
            'Partitions': 2,
            'Status': 'OK'
          }
        ],
        'monitors': [
          {
            'Name': 'Dell P2419H',
            'Manufacturer': 'DEL',
            'SerialNumber': 'CN012345',
            'Year': 2021,
            'Week': 24
          }
        ],
        'gpus': [
          {
            'Name': 'Intel(R) UHD Graphics 730',
            'DriverVersion': '31.0.101.4575',
            'AdapterRAM_MB': 1024,
            'Resolution': '1920x1080@60Hz'
          }
        ],
        'printers': [
          {
            'Name': 'Canon LBP2900',
            'PortName': 'USB001',
            'DriverName': 'Canon LBP2900',
            'Default': true,
            'Network': false,
            'WorkOffline': false,
            'Shared': false
          }
        ],
        'usb_devices': [
          {
            'Name': 'Barcode Scanner POS',
            'Description': 'USB POS Barcode Scanner',
            'Class': 'HIDClass',
            'Manufacturer': 'Honeywell',
            'DeviceID': 'USB\\VID_0C2E&PID_0200\\12345678',
            'SerialNumber': '12345678',
            'Status': 'OK'
          }
        ],
        'os_detail': {
          'Caption': 'Microsoft Windows 10 Pro',
          'Version': '10.0.19045',
          'BuildNumber': '19045',
          'OSArchitecture': '64-bit',
          'InstallDate': '2023-01-15 10:30:00',
          'Uptime': '5 ngày, 8 giờ 30 phút',
          'WindowsSerial': '00330-80000-00000-AAOEM'
        },
        'sound_devices': [
          {
            'Name': 'Realtek High Definition Audio',
            'Manufacturer': 'Realtek',
            'Status': 'OK'
          }
        ],
        'com_ports': [
          {
            'DeviceID': 'COM1',
            'Name': 'Communications Port (COM1)',
            'Description': 'Cổng giao tiếp thiết bị y tế'
          }
        ],
        'battery': [
          {
            'Name': 'Internal Battery',
            'EstimatedChargeRemaining': 95,
            'BatteryStatus': 2
          }
        ],
        'antivirus': [
          {
            'Name': 'Windows Defender',
            'Path': 'C:\\Program Files\\Windows Defender\\MsMpEng.exe'
          }
        ]
      });

      final dev = DeviceModel.fromJson({
        'id': 10,
        'device_code': '111222333',
        'hostname': 'PC-XQUANG-01',
        'hardware_info': hwJson,
        'network_info': jsonEncode([
          {
            'name': 'Ethernet',
            'mac': '00:11:22:33:44:55',
            'ips': ['192.168.1.100'],
            'gateway': '192.168.1.1',
            'dns': ['8.8.8.8', '1.1.1.1'],
            'dhcp': '192.168.1.1',
            'subnet': '255.255.255.0'
          }
        ]),
      });

      expect(dev.motherboard?['Manufacturer'], 'ASUS');
      expect(dev.motherboard?['Product'], 'PRIME H510M-K');
      expect(dev.motherboard?['SerialNumber'], '210584729100123');

      expect(dev.bios?['Version'], '1201');
      expect(dev.systemInfo?['UUID'], '4C4C4544-004B-3910-8054-B2C04F473332');

      expect(dev.cpuDetails?['ProcessorId'], 'BFEBFBFF000806C1');
      expect(dev.cpuDetails?['Cores'], 6);

      expect(dev.ramModules.length, 1);
      expect(dev.ramModules[0]['CapacityGB'], 8);
      expect(dev.ramModules[0]['PartNumber'], 'KF432C16BB/8');

      expect(dev.storageDrives.length, 1);
      expect(dev.storageDrives[0]['Model'], 'Samsung SSD 980 500GB');
      expect(dev.storageDrives[0]['SerialNumber'], 'S64CNX0T123456');

      expect(dev.monitors.length, 1);
      expect(dev.monitors[0]['Name'], 'Dell P2419H');

      expect(dev.gpus.length, 1);
      expect(dev.gpus[0]['Name'], 'Intel(R) UHD Graphics 730');

      expect(dev.printers.length, 1);
      expect(dev.printers[0]['Name'], 'Canon LBP2900');
      expect(dev.printers[0]['PortName'], 'USB001');

      expect(dev.usbDevices.length, 1);
      expect(dev.usbDevices[0]['Name'], 'Barcode Scanner POS');
      expect(dev.usbDevices[0]['SerialNumber'], '12345678');

      // Phase 2 getters
      expect(dev.osDetail?['BuildNumber'], '19045');
      expect(dev.osDetail?['WindowsSerial'], '00330-80000-00000-AAOEM');
      expect(dev.osDetail?['Uptime'], '5 ngày, 8 giờ 30 phút');

      expect(dev.soundDevices.length, 1);
      expect(dev.soundDevices[0]['Name'], 'Realtek High Definition Audio');

      expect(dev.comPorts.length, 1);
      expect(dev.comPorts[0]['DeviceID'], 'COM1');

      expect(dev.battery.length, 1);
      expect(dev.battery[0]['EstimatedChargeRemaining'], 95);

      expect(dev.antivirus.length, 1);
      expect(dev.antivirus[0]['Name'], 'Windows Defender');

      expect(dev.networkInterfaces.length, 1);
      expect(dev.networkInterfaces[0]['gateway'], '192.168.1.1');
      expect(dev.networkInterfaces[0]['dhcp'], '192.168.1.1');
      expect(dev.networkInterfaces[0]['subnet'], '255.255.255.0');
    });

    test('fromJson handles ip_address, agent_version, and Map/List JSONB fields',
        () {
      final dev = DeviceModel.fromJson({
        'device_code': '400000001',
        'hostname': 'PC-RUST-01',
        'ip_address': '172.16.10.20',
        'agent_version': '2.0.5',
        'hardware_info': {
          'cpu_details': {'Name': 'Intel Core i5', 'Cores': 6},
        },
        'network_info': [
          {
            'name': 'Ethernet',
            'mac': 'AA:BB:CC:DD:EE:FF',
            'ips': ['172.16.10.20'],
          }
        ],
      });

      expect(dev.ip, '172.16.10.20');
      expect(dev.version, '2.0.5');
      expect(dev.cpuDetails?['Name'], 'Intel Core i5');
      expect(dev.macAddresses, ['AA:BB:CC:DD:EE:FF']);
      expect(dev.allIps, ['172.16.10.20']);
    });
  });
}


