// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:convert';
import '../../../../core/utils/os_utils.dart';

class DeviceModel {
  final int id;
  final String deviceCode;
  final String hostname;
  final String username;
  final String os;
  final String memory;
  final String cpu;
  final String version;
  final String protocolVersion;
  final int status;
  final bool disabled;
  final bool isOnline;
  final int conns;
  final String ip;
  final String note;
  final String groupName;
  final String groupGuid;
  final String hardwareInfo;
  final String networkInfo;
  final bool isVip;
  final bool isAccessible;
  final List<int> authorizedUserIds;
  final String createdAt;
  final String updatedAt;

  const DeviceModel({
    required this.id,
    required this.deviceCode,
    required this.hostname,
    required this.username,
    required this.os,
    required this.memory,
    required this.cpu,
    required this.version,
    this.protocolVersion = 'v2-workspace',
    required this.status,
    required this.disabled,
    required this.isOnline,
    required this.conns,
    required this.ip,
    this.note = '',
    required this.groupName,
    required this.groupGuid,
    required this.hardwareInfo,
    required this.networkInfo,
    this.isVip = false,
    this.isAccessible = true,
    this.authorizedUserIds = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  DeviceModel copyWith({
    int? id,
    String? deviceCode,
    String? hostname,
    String? username,
    String? os,
    String? memory,
    String? cpu,
    String? version,
    String? protocolVersion,
    int? status,
    bool? disabled,
    bool? isOnline,
    int? conns,
    String? ip,
    String? note,
    String? groupName,
    String? groupGuid,
    String? hardwareInfo,
    String? networkInfo,
    bool? isVip,
    bool? isAccessible,
    List<int>? authorizedUserIds,
    String? createdAt,
    String? updatedAt,
  }) {
    return DeviceModel(
      id: id ?? this.id,
      deviceCode: deviceCode ?? this.deviceCode,
      hostname: hostname ?? this.hostname,
      username: username ?? this.username,
      os: os ?? this.os,
      memory: memory ?? this.memory,
      cpu: cpu ?? this.cpu,
      version: version ?? this.version,
      protocolVersion: protocolVersion ?? this.protocolVersion,
      status: status ?? this.status,
      disabled: disabled ?? this.disabled,
      isOnline: isOnline ?? this.isOnline,
      conns: conns ?? this.conns,
      ip: ip ?? this.ip,
      note: note ?? this.note,
      groupName: groupName ?? this.groupName,
      groupGuid: groupGuid ?? this.groupGuid,
      hardwareInfo: hardwareInfo ?? this.hardwareInfo,
      networkInfo: networkInfo ?? this.networkInfo,
      isVip: isVip ?? this.isVip,
      isAccessible: isAccessible ?? this.isAccessible,
      authorizedUserIds: authorizedUserIds ?? this.authorizedUserIds,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  bool get isActive => !disabled && status == 1;
  bool get isV2Cleanroom =>
      protocolVersion == 'v2-workspace' || protocolVersion == 'v2-cleanroom';

  /// Formats raw OS telemetry string into a clean, human-readable name
  String get displayOs => formatOs(os);

  /// Returns the primary IP address (or parses from network_info if empty)
  String get displayIp {
    if (ip.isNotEmpty) return ip;
    final ips = allIps;
    if (ips.isNotEmpty) return ips.first;
    return '';
  }

  /// Extracts all IP addresses from network_info JSON
  List<String> get allIps {
    final List<String> result = [];
    if (networkInfo.isEmpty) {
      if (ip.isNotEmpty) result.add(ip);
      return result;
    }
    try {
      final decoded = jsonDecode(networkInfo);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map && item['ips'] is List) {
            for (final ipItem in item['ips']) {
              final ipStr = ipItem.toString().trim();
              if (ipStr.isNotEmpty && !result.contains(ipStr)) {
                result.add(ipStr);
              }
            }
          }
        }
      }
    } catch (_) {}
    if (result.isEmpty && ip.isNotEmpty) {
      result.add(ip);
    }
    return result;
  }

  /// Parses network interfaces from network_info
  List<Map<String, dynamic>> get networkInterfaces {
    if (networkInfo.isEmpty) return [];
    try {
      final decoded = jsonDecode(networkInfo);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return [];
  }

  /// Extracts all valid MAC addresses from network_info
  List<String> get macAddresses {
    final List<String> result = [];
    for (final iface in networkInterfaces) {
      final mac = iface['mac']?.toString().trim() ?? '';
      if (mac.isNotEmpty &&
          mac != '—' &&
          mac != '00:00:00:00:00:00' &&
          mac != 'ff:ff:ff:ff:ff:ff' &&
          !result.contains(mac)) {
        result.add(mac);
      }
    }
    return result;
  }

  /// Returns the primary MAC address if available
  String? get primaryMac {
    final macs = macAddresses;
    return macs.isNotEmpty ? macs.first : null;
  }

  /// Whether this device has at least one recorded MAC address
  bool get hasMacAddress => macAddresses.isNotEmpty;

  /// Parses hardware data from hardware_info
  Map<String, dynamic>? get parsedHardwareInfo {
    if (hardwareInfo.isEmpty) return null;
    try {
      final decoded = jsonDecode(hardwareInfo);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  /// Extracts disks from hardware_info
  List<Map<String, dynamic>> get disks {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['disks'] == null) return [];
    final raw = hw['disks'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts peripherals from hardware_info
  List<Map<String, dynamic>> get peripherals {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['peripherals'] == null) return [];
    final raw = hw['peripherals'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts motherboard information
  Map<String, dynamic>? get motherboard {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['motherboard'] == null) return null;
    final mb = hw['motherboard'];
    return mb is Map<String, dynamic> ? mb : null;
  }

  /// Extracts BIOS information
  Map<String, dynamic>? get bios {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['bios'] == null) return null;
    final b = hw['bios'];
    return b is Map<String, dynamic> ? b : null;
  }

  /// Extracts computer system model/UUID
  Map<String, dynamic>? get systemInfo {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['system'] == null) return null;
    final s = hw['system'];
    return s is Map<String, dynamic> ? s : null;
  }

  /// Extracts detailed CPU information
  Map<String, dynamic>? get cpuDetails {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['cpu_details'] == null) return null;
    final c = hw['cpu_details'];
    return c is Map<String, dynamic> ? c : null;
  }

  /// Extracts individual RAM modules
  List<Map<String, dynamic>> get ramModules {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['ram_modules'] == null) return [];
    final raw = hw['ram_modules'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts physical storage drives (SSD / HDD)
  List<Map<String, dynamic>> get storageDrives {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['storage_drives'] == null) return [];
    final raw = hw['storage_drives'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts monitor/display information
  List<Map<String, dynamic>> get monitors {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['monitors'] == null) return [];
    final raw = hw['monitors'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts GPU / graphics cards
  List<Map<String, dynamic>> get gpus {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['gpus'] == null) return [];
    final raw = hw['gpus'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts installed printers (USB, network, etc.)
  List<Map<String, dynamic>> get printers {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['printers'] == null) return [];
    final raw = hw['printers'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts USB connected devices
  List<Map<String, dynamic>> get usbDevices {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['usb_devices'] == null) return [];
    final raw = hw['usb_devices'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts detailed OS telemetry (edition, build, install date, uptime, serial)
  Map<String, dynamic>? get osDetail {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['os_detail'] == null) return null;
    final o = hw['os_detail'];
    return o is Map<String, dynamic> ? o : null;
  }

  /// Extracts audio and sound devices
  List<Map<String, dynamic>> get soundDevices {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['sound_devices'] == null) return [];
    final raw = hw['sound_devices'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts COM / Serial ports
  List<Map<String, dynamic>> get comPorts {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['com_ports'] == null) return [];
    final raw = hw['com_ports'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts battery status (laptop/UPS)
  List<Map<String, dynamic>> get battery {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['battery'] == null) return [];
    final raw = hw['battery'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Extracts installed antivirus software
  List<Map<String, dynamic>> get antivirus {
    final hw = parsedHardwareInfo;
    if (hw == null || hw['antivirus'] == null) return [];
    final raw = hw['antivirus'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  static String _stringifyJsonField(dynamic raw) {
    if (raw == null) return '';
    if (raw is String) return raw;
    if (raw is Map || raw is List) return jsonEncode(raw);
    return raw.toString();
  }

  factory DeviceModel.fromJson(Map<String, dynamic> json) {
    final bool online = json['is_online'] == true ||
        json['online'] == true ||
        json['status_online'] == 1 ||
        json['connected'] == true;

    final bool isDisabled = json['disabled'] == true || json['disabled'] == 1;

    String resolvedIp = json['ip']?.toString() ??
        json['ip_address']?.toString() ??
        json['remote_ip']?.toString() ??
        '';
    final String netInfo = _stringifyJsonField(json['network_info']);

    // If ip is empty, extract primary IPv4 from netInfo
    if (resolvedIp.isEmpty && netInfo.isNotEmpty) {
      try {
        final decoded = jsonDecode(netInfo);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && item['ips'] is List) {
              for (final ipItem in item['ips']) {
                final s = ipItem.toString().trim();
                if (s.isNotEmpty &&
                    !s.contains(':') &&
                    !s.startsWith('127.') &&
                    !s.startsWith('169.254.')) {
                  resolvedIp = s;
                  break;
                }
              }
            }
            if (resolvedIp.isNotEmpty) break;
          }
        }
      } catch (_) {}
    }

    final rawVersion = json['version']?.toString() ??
        json['agent_version']?.toString() ??
        json['client_version']?.toString() ??
        '';
    final rawProto = json['protocol_version']?.toString() ?? 'v2-workspace';

    return DeviceModel(
      id: json['id'] as int? ?? 0,
      deviceCode: json['device_code']?.toString() ??
          json['device_id']?.toString() ??
          json['id_str']?.toString() ??
          '',
      hostname: json['hostname']?.toString() ?? json['name']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      os: json['os']?.toString() ?? json['device_os']?.toString() ?? 'Windows',
      memory: json['memory']?.toString() ?? json['ram']?.toString() ?? '',
      cpu: json['cpu']?.toString() ?? '',
      version: rawVersion,
      protocolVersion: rawProto,
      status: json['status'] as int? ?? (isDisabled ? 0 : 1),
      disabled: isDisabled,
      isOnline: online,
      conns: json['conns'] as int? ?? 0,
      ip: resolvedIp,
      note: json['note']?.toString() ??
          json['remark']?.toString() ??
          json['description']?.toString() ??
          '',
      groupName:
          json['group_name']?.toString() ?? json['group']?.toString() ?? '',
      groupGuid: json['group_guid']?.toString() ?? '',
      hardwareInfo: _stringifyJsonField(json['hardware_info']),
      networkInfo: netInfo,
      isVip: json['is_vip'] == true || json['is_vip'] == 1,
      isAccessible: json['is_accessible'] != false && json['is_accessible'] != 0,
      authorizedUserIds: (json['authorized_user_ids'] as List<dynamic>?)
              ?.map((e) => int.tryParse(e.toString()) ?? 0)
              .where((e) => e > 0)
              .toList() ??
          const [],
      createdAt: json['created_at']?.toString() ?? '',
      updatedAt: json['updated_at']?.toString() ?? '',
    );
  }

  bool get hasValidHostname {
    final h = hostname.trim().toLowerCase();
    return h.isNotEmpty &&
        h != 'localhost' &&
        h != 'localhost.localdomain' &&
        h != 'unknown' &&
        h != '127.0.0.1';
  }

  String get displayName {
    if (hasValidHostname) {
      return hostname.trim();
    }
    if (note.trim().isNotEmpty) {
      return note.trim();
    }
    if (username.trim().isNotEmpty) {
      return username.trim();
    }
    return deviceCode;
  }
}

