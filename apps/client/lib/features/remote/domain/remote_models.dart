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

final class RemoteDisplayMode {
  const RemoteDisplayMode({required this.width, required this.height});

  final int width;
  final int height;

  String get label => '${width}x$height';

  factory RemoteDisplayMode.fromJson(Map<String, dynamic> json) =>
      RemoteDisplayMode(
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RemoteDisplayMode &&
          width == other.width &&
          height == other.height;

  @override
  int get hashCode => Object.hash(width, height);
}

final class RemoteDisplayInfo {
  const RemoteDisplayInfo({
    required this.index,
    required this.width,
    required this.height,
    required this.name,
    this.resolutions = const [],
  });

  final int index;
  final int width;
  final int height;
  final String name;
  final List<RemoteDisplayMode> resolutions;

  factory RemoteDisplayInfo.fromJson(Map<String, dynamic> json) {
    final rawRes = json['resolutions'];
    final modes = rawRes is List
        ? rawRes
              .whereType<Map>()
              .map(
                (m) => RemoteDisplayMode.fromJson(
                  m.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .where((m) => m.width > 0 && m.height > 0)
              .toList()
        : const <RemoteDisplayMode>[];
    return RemoteDisplayInfo(
      index: (json['index'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      resolutions: modes,
    );
  }
}

final class RemoteSessionChatItem {
  const RemoteSessionChatItem({
    required this.sender,
    required this.text,
    required this.timestampMs,
    this.isSelf = false,
  });

  final String sender;
  final String text;
  final int timestampMs;
  final bool isSelf;
}

final class RemoteWhiteboardStroke {
  const RemoteWhiteboardStroke({
    required this.strokeId,
    required this.colorArgb,
    required this.width,
    required this.points,
  });

  final String strokeId;
  final int colorArgb;
  final double width;
  final List<List<double>> points;
}

final class RemoteSessionTabState {
  const RemoteSessionTabState({
    required this.targetDeviceCode,
    this.displayName = '',
    this.connected = false,
    this.connecting = false,
    this.isVip = false,
    this.audioMuted = false,
    this.blockInput = false,
    this.privacyMode = false,
    this.uacActive = false,
    this.grabSystemKeys = false,
    this.frameSeq = 0,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.rttMs,
    this.lastError,
    this.notificationMessage,
    this.qualityPreset = 'balanced',
    this.customQuality = 75,
    this.targetFps = 30,
    this.adaptiveBitrate = true,
    this.maxWidth = 0,
    this.preferredCodec = 'auto',
    this.supportedCodecs = const [],
    this.hwCodecs = const [],
    this.peerCodecs = const [],
    this.activeCodec,
    this.codecHw = false,
    this.currentDisplay = 0,
    this.displays = const [],
    this.chatMessages = const [],
    this.whiteboardStrokes = const [],
    this.rgba,
  });

  final String targetDeviceCode;
  final String displayName;
  final bool connected;
  final bool connecting;
  final bool isVip;
  final bool audioMuted;
  final bool blockInput;
  final bool privacyMode;
  final bool uacActive;
  final bool grabSystemKeys;
  final int frameSeq;
  final int width;
  final int height;
  final double fps;
  final int? rttMs;
  final String? lastError;
  final String? notificationMessage;
  final String qualityPreset;
  final int customQuality;
  final int targetFps;
  final bool adaptiveBitrate;
  final int maxWidth;
  final String preferredCodec;
  final List<String> supportedCodecs;
  final List<String> hwCodecs;
  final List<String> peerCodecs;
  final String? activeCodec;
  final bool codecHw;
  final int currentDisplay;
  final List<RemoteDisplayInfo> displays;
  final List<RemoteSessionChatItem> chatMessages;
  final List<RemoteWhiteboardStroke> whiteboardStrokes;
  final Uint8List? rgba;

  RemoteDisplayInfo? get activeDisplayInfo {
    if (displays.isEmpty) return null;
    for (final d in displays) {
      if (d.index == currentDisplay) return d;
    }
    return displays.first;
  }

  List<RemoteDisplayMode> get activeDisplayResolutions =>
      activeDisplayInfo?.resolutions ?? const [];

  RemoteSessionTabState copyWith({
    String? displayName,
    bool? connected,
    bool? connecting,
    bool? isVip,
    bool? audioMuted,
    bool? blockInput,
    bool? privacyMode,
    bool? uacActive,
    bool? grabSystemKeys,
    int? frameSeq,
    int? width,
    int? height,
    double? fps,
    int? rttMs,
    String? lastError,
    bool clearError = false,
    String? notificationMessage,
    bool clearNotification = false,
    String? qualityPreset,
    int? customQuality,
    int? targetFps,
    bool? adaptiveBitrate,
    int? maxWidth,
    String? preferredCodec,
    List<String>? supportedCodecs,
    List<String>? hwCodecs,
    List<String>? peerCodecs,
    String? activeCodec,
    bool? codecHw,
    int? currentDisplay,
    List<RemoteDisplayInfo>? displays,
    List<RemoteSessionChatItem>? chatMessages,
    List<RemoteWhiteboardStroke>? whiteboardStrokes,
    Uint8List? rgba,
  }) => RemoteSessionTabState(
    targetDeviceCode: targetDeviceCode,
    displayName: displayName ?? this.displayName,
    connected: connected ?? this.connected,
    connecting: connecting ?? this.connecting,
    isVip: isVip ?? this.isVip,
    audioMuted: audioMuted ?? this.audioMuted,
    blockInput: blockInput ?? this.blockInput,
    privacyMode: privacyMode ?? this.privacyMode,
    uacActive: uacActive ?? this.uacActive,
    grabSystemKeys: grabSystemKeys ?? this.grabSystemKeys,
    frameSeq: frameSeq ?? this.frameSeq,
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    rttMs: rttMs ?? this.rttMs,
    lastError: clearError ? null : (lastError ?? this.lastError),
    notificationMessage: clearNotification
        ? null
        : (notificationMessage ?? this.notificationMessage),
    qualityPreset: qualityPreset ?? this.qualityPreset,
    customQuality: customQuality ?? this.customQuality,
    targetFps: targetFps ?? this.targetFps,
    adaptiveBitrate: adaptiveBitrate ?? this.adaptiveBitrate,
    maxWidth: maxWidth ?? this.maxWidth,
    preferredCodec: preferredCodec ?? this.preferredCodec,
    supportedCodecs: supportedCodecs ?? this.supportedCodecs,
    hwCodecs: hwCodecs ?? this.hwCodecs,
    peerCodecs: peerCodecs ?? this.peerCodecs,
    activeCodec: activeCodec ?? this.activeCodec,
    codecHw: codecHw ?? this.codecHw,
    currentDisplay: currentDisplay ?? this.currentDisplay,
    displays: displays ?? this.displays,
    chatMessages: chatMessages ?? this.chatMessages,
    whiteboardStrokes: whiteboardStrokes ?? this.whiteboardStrokes,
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
