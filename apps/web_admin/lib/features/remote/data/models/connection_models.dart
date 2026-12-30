class ConnectionConfig {
  final String peerId;
  final String rendezvousServer;
  final String? relayServer;
  final String? sessionId;
  final String? sessionToken;
  final String? relayWsUrl;
  final String? storedPassword;
  final String? token;
  final String? myId;
  final String? myName;
  final bool isFileTransfer;
  final String? initialDir;
  final bool autoEnablePrivacyMode;
  final bool? autoAuthAllowed;

  const ConnectionConfig({
    required this.peerId,
    required this.rendezvousServer,
    this.relayServer,
    this.sessionId,
    this.sessionToken,
    this.relayWsUrl,
    this.storedPassword,
    this.token,
    this.myId,
    this.myName,
    this.isFileTransfer = false,
    this.initialDir,
    this.autoEnablePrivacyMode = false,
    this.autoAuthAllowed,
  });

  ConnectionConfig copyWith({
    String? peerId,
    String? rendezvousServer,
    String? relayServer,
    String? sessionId,
    String? sessionToken,
    String? relayWsUrl,
    String? storedPassword,
    String? token,
    String? myId,
    String? myName,
    bool? isFileTransfer,
    String? initialDir,
    bool? autoEnablePrivacyMode,
    bool? autoAuthAllowed,
  }) {
    return ConnectionConfig(
      peerId: peerId ?? this.peerId,
      rendezvousServer: rendezvousServer ?? this.rendezvousServer,
      relayServer: relayServer ?? this.relayServer,
      sessionId: sessionId ?? this.sessionId,
      sessionToken: sessionToken ?? this.sessionToken,
      relayWsUrl: relayWsUrl ?? this.relayWsUrl,
      storedPassword: storedPassword ?? this.storedPassword,
      token: token ?? this.token,
      myId: myId ?? this.myId,
      myName: myName ?? this.myName,
      isFileTransfer: isFileTransfer ?? this.isFileTransfer,
      initialDir: initialDir ?? this.initialDir,
      autoEnablePrivacyMode:
          autoEnablePrivacyMode ?? this.autoEnablePrivacyMode,
      autoAuthAllowed: autoAuthAllowed ?? this.autoAuthAllowed,
    );
  }
}

class PeerDisplay {
  final int displayIndex;
  final int width;
  final int height;
  final int x;
  final int y;
  final String name;
  final bool isOnline;
  final double scale;
  final bool cursorEmbedded;

  const PeerDisplay({
    required this.displayIndex,
    required this.width,
    required this.height,
    this.x = 0,
    this.y = 0,
    this.name = '',
    this.isOnline = true,
    this.scale = 1.0,
    this.cursorEmbedded = false,
  });

  factory PeerDisplay.fromJson(int index, Map<String, dynamic> json) {
    final scaleVal = (json['scale'] as num?)?.toDouble() ?? 1.0;
    return PeerDisplay(
      displayIndex: (json['index'] as num?)?.toInt() ?? index,
      width: (json['width'] as num?)?.toInt() ?? 1920,
      height: (json['height'] as num?)?.toInt() ?? 1080,
      x: (json['x'] as num?)?.toInt() ?? 0,
      y: (json['y'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      isOnline: json['online'] as bool? ?? true,
      scale: scaleVal > 0 ? scaleVal : 1.0,
      cursorEmbedded: json['cursor_embedded'] as bool? ?? false,
    );
  }
}

class WindowsSessionModel {
  final int sid;
  final String name;

  const WindowsSessionModel({required this.sid, required this.name});

  factory WindowsSessionModel.fromJson(Map<String, dynamic> json) {
    return WindowsSessionModel(
      sid: (json['sid'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
    );
  }
}

class DeviceCapabilitiesModel {
  final int cpuCores;
  final int ramMb;
  final int osMajor;
  final String gpuVendor;
  final List<String> supportedCodecs;
  final List<String> hwCodecs;

  const DeviceCapabilitiesModel({
    this.cpuCores = 0,
    this.ramMb = 0,
    this.osMajor = 0,
    this.gpuVendor = '',
    this.supportedCodecs = const ['h264'],
    this.hwCodecs = const [],
  });

  factory DeviceCapabilitiesModel.fromJson(Map<String, dynamic> json) {
    return DeviceCapabilitiesModel(
      cpuCores: (json['cpu_cores'] as num?)?.toInt() ?? 0,
      ramMb: (json['ram_mb'] as num?)?.toInt() ?? 0,
      osMajor: (json['os_major'] as num?)?.toInt() ?? 0,
      gpuVendor: json['gpu_vendor'] as String? ?? '',
      supportedCodecs: (json['supported_codecs'] as List<dynamic>? ?? ['h264'])
          .map((e) => e.toString().toLowerCase())
          .toList(),
      hwCodecs: (json['hw_codecs'] as List<dynamic>? ?? [])
          .map((e) => e.toString().toLowerCase())
          .toList(),
    );
  }

  String get summaryLabel {
    final parts = <String>[];
    if (cpuCores > 0) parts.add('$cpuCores nhân');
    if (ramMb > 0) {
      final gb = (ramMb / 1024).round();
      parts.add('${gb > 0 ? gb : 1} GB');
    }
    if (gpuVendor.isNotEmpty) parts.add(gpuVendor);
    return parts.join(' · ');
  }
}

class PeerInfoModel {
  final String username;
  final String hostname;
  final String platform;
  final String version;
  final int currentDisplay;
  final List<PeerDisplay> displays;
  final List<WindowsSessionModel> windowsSessions;
  final bool sasEnabled;
  final DeviceCapabilitiesModel? capabilities;
  final String? activeCodec;
  final String? recommendedPreset;

  const PeerInfoModel({
    required this.username,
    required this.hostname,
    required this.platform,
    required this.version,
    required this.currentDisplay,
    required this.displays,
    this.windowsSessions = const [],
    this.sasEnabled = false,
    this.capabilities,
    this.activeCodec,
    this.recommendedPreset,
  });

  factory PeerInfoModel.fromJson(Map<String, dynamic> json) {
    final rawDisplays = (json['displays'] as List<dynamic>? ?? []);
    final displays = <PeerDisplay>[];
    for (var i = 0; i < rawDisplays.length; i++) {
      displays.add(
          PeerDisplay.fromJson(i, rawDisplays[i] as Map<String, dynamic>));
    }
    final sessions = (json['windows_sessions'] as List<dynamic>? ?? [])
        .map((s) => WindowsSessionModel.fromJson(s as Map<String, dynamic>))
        .toList();
    final rawCaps = json['capabilities'];
    return PeerInfoModel(
      username: json['username'] as String? ?? '',
      hostname: json['hostname'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      version: json['version'] as String? ?? '2.0.0',
      currentDisplay: (json['current_display'] as num?)?.toInt() ?? 0,
      displays: displays,
      windowsSessions: sessions,
      sasEnabled: json['sas_enabled'] as bool? ?? false,
      capabilities: rawCaps is Map<String, dynamic>
          ? DeviceCapabilitiesModel.fromJson(rawCaps)
          : null,
      activeCodec: json['active_codec'] as String?,
      recommendedPreset: json['recommended_preset'] as String?,
    );
  }

  PeerDisplay? get activeDisplay {
    if (displays.isEmpty) return null;
    if (currentDisplay >= 0 && currentDisplay < displays.length) {
      return displays[currentDisplay];
    }
    return displays.first;
  }
}
