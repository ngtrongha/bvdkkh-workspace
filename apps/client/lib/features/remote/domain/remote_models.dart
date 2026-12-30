import 'dart:typed_data';

final class ManagedDeviceItem {
  const ManagedDeviceItem({
    required this.deviceCode,
    this.hostname = '',
    this.os = '',
    this.ipAddress = '',
    this.username = '',
    this.note = '',
    this.isOnline = false,
    this.isVip = false,
    this.disabled = false,
    this.agentVersion = '',
  });

  final String deviceCode;
  final String hostname;
  final String os;
  final String ipAddress;
  final String username;
  final String note;
  final bool isOnline;
  final bool isVip;
  final bool disabled;
  final String agentVersion;

  factory ManagedDeviceItem.fromJson(Map<String, dynamic> json) =>
      ManagedDeviceItem(
        deviceCode: json['device_code'] as String? ?? '',
        hostname: json['hostname'] as String? ?? '',
        os: json['os'] as String? ?? '',
        ipAddress: json['ip_address'] as String? ?? '',
        username: json['username'] as String? ?? '',
        note: json['note'] as String? ?? '',
        isOnline: json['is_online'] as bool? ?? false,
        isVip: json['is_vip'] as bool? ?? false,
        disabled: json['disabled'] as bool? ?? false,
        agentVersion: json['agent_version'] as String? ?? '',
      );
}

final class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.entryType,
    required this.size,
    required this.modifiedTime,
  });

  final String name;
  final String entryType;
  final int size;
  final int modifiedTime;

  bool get isDir =>
      entryType == 'dir' ||
      entryType == 'dir_drive' ||
      entryType == 'dir_link';

  factory RemoteFileEntry.fromJson(Map<String, dynamic> json) =>
      RemoteFileEntry(
        name: json['name'] as String? ?? '',
        entryType: json['entry_type'] as String? ?? 'file',
        size: (json['size'] as num?)?.toInt() ?? 0,
        modifiedTime: (json['modified_time'] as num?)?.toInt() ?? 0,
      );
}

final class RemoteTransferItem {
  const RemoteTransferItem({
    required this.transferId,
    required this.direction,
    required this.transferred,
    required this.total,
    this.done = false,
    this.error,
  });

  final int transferId;
  final String direction;
  final int transferred;
  final int total;
  final bool done;
  final String? error;

  double get progress =>
      total <= 0 ? (done ? 1.0 : 0.0) : (transferred / total).clamp(0.0, 1.0);

  RemoteTransferItem copyWith({
    int? transferred,
    int? total,
    bool? done,
    String? error,
  }) => RemoteTransferItem(
    transferId: transferId,
    direction: direction,
    transferred: transferred ?? this.transferred,
    total: total ?? this.total,
    done: done ?? this.done,
    error: error,
  );
}

final class RemoteSessionTabState {
  const RemoteSessionTabState({
    required this.targetDeviceCode,
    this.displayName = '',
    this.connected = false,
    this.connecting = false,
    this.isVip = false,
    this.audioMuted = false,
    this.frameSeq = 0,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.rttMs,
    this.lastError,
    this.activeCodec,
    this.rgba,
  });

  final String targetDeviceCode;
  final String displayName;
  final bool connected;
  final bool connecting;
  final bool isVip;
  final bool audioMuted;
  final int frameSeq;
  final int width;
  final int height;
  final double fps;
  final int? rttMs;
  final String? lastError;
  final String? activeCodec;
  final Uint8List? rgba;

  RemoteSessionTabState copyWith({
    String? displayName,
    bool? connected,
    bool? connecting,
    bool? isVip,
    bool? audioMuted,
    int? frameSeq,
    int? width,
    int? height,
    double? fps,
    int? rttMs,
    String? lastError,
    bool clearError = false,
    String? activeCodec,
    Uint8List? rgba,
  }) => RemoteSessionTabState(
    targetDeviceCode: targetDeviceCode,
    displayName: displayName ?? this.displayName,
    connected: connected ?? this.connected,
    connecting: connecting ?? this.connecting,
    isVip: isVip ?? this.isVip,
    audioMuted: audioMuted ?? this.audioMuted,
    frameSeq: frameSeq ?? this.frameSeq,
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    rttMs: rttMs ?? this.rttMs,
    lastError: clearError ? null : (lastError ?? this.lastError),
    activeCodec: activeCodec ?? this.activeCodec,
    rgba: rgba ?? this.rgba,
  );
}

final class SupportTicketItem {
  const SupportTicketItem({
    required this.id,
    required this.deviceCode,
    required this.description,
    this.category = 'general',
    this.priority = 'normal',
    this.status = 'open',
    this.hostname = '',
    this.contactName = '',
    this.createdAt,
  });

  final int id;
  final String deviceCode;
  final String description;
  final String category;
  final String priority;
  final String status;
  final String hostname;
  final String contactName;
  final DateTime? createdAt;

  factory SupportTicketItem.fromJson(Map<String, dynamic> json) =>
      SupportTicketItem(
        id: (json['id'] as num?)?.toInt() ?? 0,
        deviceCode: json['device_code'] as String? ?? '',
        description: json['description'] as String? ?? '',
        category: json['category'] as String? ?? 'general',
        priority: json['priority'] as String? ?? 'normal',
        status: json['status'] as String? ?? 'open',
        hostname: json['hostname'] as String? ?? '',
        contactName: json['contact_name'] as String? ?? '',
        createdAt: json['created_at'] is String
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
      );
}
