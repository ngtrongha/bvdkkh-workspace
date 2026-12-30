import 'dart:convert';

class AuditModel {
  final int id;
  final String action;
  final String connId;
  final String fromId;
  final String peerName;
  final String toId;
  final String toHostname;
  final String ip;
  final String rawIp;
  final String deviceIp;
  final String createdAt;
  final String closedAt;
  final int type;
  final String sessionId;
  final String uuid;
  final String note;

  const AuditModel({
    required this.id,
    required this.action,
    required this.connId,
    required this.fromId,
    this.peerName = '',
    required this.toId,
    this.toHostname = '',
    required this.ip,
    this.rawIp = '',
    this.deviceIp = '',
    required this.createdAt,
    this.closedAt = '',
    this.type = 0,
    this.sessionId = '',
    this.uuid = '',
    this.note = '',
  });

  factory AuditModel.fromJson(Map<String, dynamic> json) {
    String rawFrom =
        json['peer_id']?.toString() ?? json['from_id']?.toString() ?? '';
    String parsedPeerName = json['peer_name']?.toString() ?? '';

    // Parse JSON array peer string if peer_id is not directly available
    final rawPeer = json['peer']?.toString() ?? '';
    if (rawFrom.isEmpty && rawPeer.isNotEmpty) {
      if (rawPeer.startsWith('[')) {
        try {
          final decoded = jsonDecode(rawPeer);
          if (decoded is List && decoded.isNotEmpty) {
            rawFrom = decoded[0].toString();
            if (decoded.length > 1 && parsedPeerName.isEmpty) {
              parsedPeerName = decoded[1].toString();
            }
          }
        } catch (_) {
          rawFrom = rawPeer;
        }
      } else {
        rawFrom = rawPeer;
      }
    }

    final rawTo =
        json['to_id']?.toString() ?? json['device_code']?.toString() ?? '';
    final parsedToHostname = json['to_hostname']?.toString() ?? '';
    final parsedDeviceIp = json['device_ip']?.toString() ?? '';
    final parsedRawIp = json['raw_ip']?.toString() ?? '';

    return AuditModel(
      id: json['id'] as int? ?? 0,
      action: json['action']?.toString() ?? 'connect',
      connId: json['conn_id']?.toString() ?? '',
      fromId: rawFrom.trim(),
      peerName: parsedPeerName.trim(),
      toId: rawTo.trim(),
      toHostname: parsedToHostname.trim(),
      ip: json['ip']?.toString() ?? '',
      rawIp: parsedRawIp.trim(),
      deviceIp: parsedDeviceIp.trim(),
      createdAt: json['created_at']?.toString() ?? '',
      closedAt: json['closed_at']?.toString() ?? '',
      type: json['type'] is int
          ? json['type'] as int
          : int.tryParse(json['type']?.toString() ?? '0') ?? 0,
      sessionId: json['session_id']?.toString() ?? '',
      uuid: json['uuid']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
    );
  }

  /// Kiểm tra xem phiên này đã được xác thực danh tính máy điều khiển (KTV) hay chưa
  bool get isAuthenticatedSession => fromId.isNotEmpty;

  /// Tiêu đề dễ hiểu cho người quản lý & Non-IT
  String get friendlyActionTitle {
    if (type == 1) return 'Truyền gửi tệp tin';
    if (type == 2) return 'Chuyển tiếp cổng (Port Forward)';
    if (type == 3) return 'Xem Camera từ xa';
    if (type == 4) return 'Phiên dòng lệnh (Terminal)';
    if (action.toLowerCase().contains('close') ||
        action.toLowerCase().contains('disconnect')) {
      return 'Ngắt kết nối';
    }
    if (isAuthenticatedSession) {
      return 'Phiên điều khiển từ xa';
    }
    return 'Yêu cầu kết nối (Chưa xác thực)';
  }

  /// Mô tả ngắn gọn người nào kết nối vào máy nào
  String get friendlySummary {
    final toName = toHostname.isNotEmpty ? toHostname : '';
    final to = toName.isNotEmpty
        ? (toId.isNotEmpty ? '$toName ($toId)' : toName)
        : (toId.isNotEmpty ? toId : 'Máy trạm');
    if (isAuthenticatedSession) {
      final from = peerName.isNotEmpty ? '$fromId ($peerName)' : fromId;
      return '$from → $to';
    }
    final source = ip.isNotEmpty ? 'Từ IP $ip' : 'Chưa rõ nguồn';
    return '$source → $to';
  }

  /// Loại mạng (Nội bộ bệnh viện hay Internet)
  String get networkType {
    if (ip.isEmpty) return 'Chưa rõ IP';
    if (isInternalNetwork) {
      return 'Mạng nội bộ (LAN BV)';
    }
    return 'Mạng bên ngoài (Internet)';
  }

  bool get isInternalNetwork {
    if (ip.isEmpty) return false;
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('172.16.') ||
        ip.startsWith('172.17.') ||
        ip.startsWith('172.18.') ||
        ip.startsWith('172.19.') ||
        ip.startsWith('172.20.') ||
        ip.startsWith('172.21.') ||
        ip.startsWith('172.22.') ||
        ip.startsWith('172.23.') ||
        ip.startsWith('172.24.') ||
        ip.startsWith('172.25.') ||
        ip.startsWith('172.26.') ||
        ip.startsWith('172.27.') ||
        ip.startsWith('172.28.') ||
        ip.startsWith('172.29.') ||
        ip.startsWith('172.30.') ||
        ip.startsWith('172.31.') ||
        ip == '127.0.0.1' ||
        ip == '::1';
  }
}
