import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../chat/providers/chat_providers.dart';

final class RecentRemotePeer {
  const RecentRemotePeer({
    required this.deviceCode,
    this.hostname = '',
    this.ipAddress = '',
    required this.connectedAtMs,
  });

  final String deviceCode;
  final String hostname;
  final String ipAddress;
  final int connectedAtMs;

  Map<String, dynamic> toJson() => {
    'device_code': deviceCode,
    'hostname': hostname,
    'ip_address': ipAddress,
    'connected_at_ms': connectedAtMs,
  };

  factory RecentRemotePeer.fromJson(Map<String, dynamic> json) =>
      RecentRemotePeer(
        deviceCode: json['device_code'] as String? ?? '',
        hostname: json['hostname'] as String? ?? '',
        ipAddress: json['ip_address'] as String? ?? '',
        connectedAtMs: (json['connected_at_ms'] as num?)?.toInt() ?? 0,
      );
}

final class LanDiscoveredPeer {
  const LanDiscoveredPeer({
    required this.deviceCode,
    this.hostname = '',
    this.ipAddress = '',
    this.osVersion = '',
  });

  final String deviceCode;
  final String hostname;
  final String ipAddress;
  final String osVersion;

  factory LanDiscoveredPeer.fromJson(Map<String, dynamic> json) =>
      LanDiscoveredPeer(
        deviceCode:
            (json['device_code'] as String?) ??
            (json['id'] as String?) ??
            '',
        hostname:
            (json['hostname'] as String?) ??
            (json['name'] as String?) ??
            '',
        ipAddress:
            (json['ip_address'] as String?) ??
            (json['ip'] as String?) ??
            '',
        osVersion: json['os_version'] as String? ?? '',
      );
}

final class RemoteClientPrefs {
  const RemoteClientPrefs({
    this.viewMode = 'fit',
    this.scrollMode = 'auto',
    this.qualityPreset = 'balanced',
    this.customQuality = 75,
    this.customFps = 30,
    this.adaptiveBitrate = true,
    this.maxWidth = 0,
    this.customBitrateKbps = 4000,
    this.preferredCodec = 'auto',
    this.trackpadSpeed = 100,
    this.showRemoteCursor = true,
    this.showQualityHud = true,
    this.lockOnDisconnect = false,
    this.muteAudioOnConnect = false,
    this.disableClipboardOnConnect = false,
    this.blockInputOnConnect = false,
    this.privacyCurtainOnConnect = false,
    this.grabSystemKeys = false,
    this.incomingPrintMode = 'default',
    this.preferredPrinterName = '',
    this.autoPrintWithoutDialog = false,
    this.favoriteCodes = const {},
    this.recentPeers = const [],
    this.savedPasswordTargets = const {},
    this.lanPeers = const [],
    this.isScanningLan = false,
    this.gridView = true,
  });

  static String normalizeQualityPreset(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return switch (normalized) {
      'best' || 'high' => 'best',
      'balanced' => 'balanced',
      'low' || 'fast' => 'low',
      'saver' => 'saver',
      'custom' => 'custom',
      _ => 'balanced',
    };
  }

  static String normalizeCodec(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return switch (normalized) {
      'auto' => 'auto',
      'h264' => 'h264',
      'h265' || 'hevc' => 'h265',
      'vp9' => 'vp9',
      'av1' => 'av1',
      _ => 'auto',
    };
  }

  static String qualityPresetLabel(String raw) =>
      switch (normalizeQualityPreset(raw)) {
        'best' => 'Sắc nét',
        'balanced' => 'Cân bằng',
        'low' => 'Tốc độ cao',
        'saver' => 'Tiết kiệm',
        'custom' => 'Tùy chỉnh',
        _ => 'Cân bằng',
      };

  final String viewMode;
  final String scrollMode;
  final String qualityPreset;
  final int customQuality;
  final int customFps;
  final bool adaptiveBitrate;
  final int maxWidth;
  final int customBitrateKbps;
  final String preferredCodec;
  final int trackpadSpeed;
  final bool showRemoteCursor;
  final bool showQualityHud;
  final bool lockOnDisconnect;
  final bool muteAudioOnConnect;
  final bool disableClipboardOnConnect;
  final bool blockInputOnConnect;
  final bool privacyCurtainOnConnect;
  final bool grabSystemKeys;

  final String incomingPrintMode;
  final String preferredPrinterName;
  final bool autoPrintWithoutDialog;

  final Set<String> favoriteCodes;
  final List<RecentRemotePeer> recentPeers;
  final Set<String> savedPasswordTargets;
  final List<LanDiscoveredPeer> lanPeers;
  final bool isScanningLan;
  final bool gridView;

  Map<String, dynamic> toJson() => {
    'view_mode': viewMode,
    'scroll_mode': scrollMode,
    'quality_preset': normalizeQualityPreset(qualityPreset),
    'custom_quality': customQuality.clamp(10, 100),
    'custom_fps': customFps.clamp(5, 120),
    'adaptive_bitrate': adaptiveBitrate,
    'max_width': maxWidth,
    'custom_bitrate_kbps': customBitrateKbps,
    'preferred_codec': normalizeCodec(preferredCodec),
    'trackpad_speed': trackpadSpeed.clamp(50, 200),
    'show_remote_cursor': showRemoteCursor,
    'show_quality_hud': showQualityHud,
    'lock_on_disconnect': lockOnDisconnect,
    'mute_audio_on_connect': muteAudioOnConnect,
    'disable_clipboard_on_connect': disableClipboardOnConnect,
    'block_input_on_connect': blockInputOnConnect,
    'privacy_curtain_on_connect': privacyCurtainOnConnect,
    'grab_system_keys': grabSystemKeys,
    'incoming_print_mode': incomingPrintMode,
    'preferred_printer_name': preferredPrinterName,
    'auto_print_without_dialog': autoPrintWithoutDialog,
    'grid_view': gridView,
    'favorite_codes': favoriteCodes.toList(),
    'recent_peers': recentPeers.map((p) => p.toJson()).toList(),
  };

  factory RemoteClientPrefs.fromJson(Map<String, dynamic> json) =>
      RemoteClientPrefs(
        viewMode: json['view_mode'] == 'original' ? 'original' : 'fit',
        scrollMode: const {'auto', 'scrollbar', 'edge'}
                .contains(json['scroll_mode'])
            ? json['scroll_mode'] as String
            : 'auto',
        qualityPreset: normalizeQualityPreset(
          json['quality_preset'] as String?,
        ),
        customQuality: ((json['custom_quality'] as num?)?.toInt() ?? 75).clamp(
          10,
          100,
        ),
        customFps: ((json['custom_fps'] as num?)?.toInt() ?? 30).clamp(5, 120),
        adaptiveBitrate: json['adaptive_bitrate'] as bool? ?? true,
        maxWidth: ((json['max_width'] as num?)?.toInt() ?? 0).clamp(0, 7680),
        customBitrateKbps:
            (json['custom_bitrate_kbps'] as num?)?.toInt() ?? 4000,
        preferredCodec: normalizeCodec(json['preferred_codec'] as String?),
        trackpadSpeed: ((json['trackpad_speed'] as num?)?.toInt() ?? 100).clamp(
          50,
          200,
        ),
        showRemoteCursor: json['show_remote_cursor'] as bool? ?? true,
        showQualityHud: json['show_quality_hud'] as bool? ?? true,
        lockOnDisconnect: json['lock_on_disconnect'] as bool? ?? false,
        muteAudioOnConnect: json['mute_audio_on_connect'] as bool? ?? false,
        disableClipboardOnConnect:
            json['disable_clipboard_on_connect'] as bool? ?? false,
        blockInputOnConnect: json['block_input_on_connect'] as bool? ?? false,
        privacyCurtainOnConnect:
            json['privacy_curtain_on_connect'] as bool? ?? false,
        grabSystemKeys: json['grab_system_keys'] as bool? ?? false,
        incomingPrintMode: const {'ignore', 'default', 'named'}
                .contains(json['incoming_print_mode'])
            ? json['incoming_print_mode'] as String
            : 'default',
        preferredPrinterName: json['preferred_printer_name'] as String? ?? '',
        autoPrintWithoutDialog:
            json['auto_print_without_dialog'] as bool? ?? false,
        gridView: json['grid_view'] as bool? ?? true,
        favoriteCodes: (json['favorite_codes'] is List)
            ? (json['favorite_codes'] as List)
                  .whereType<String>()
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toSet()
            : const {},
        recentPeers: (json['recent_peers'] is List)
            ? (json['recent_peers'] as List)
                  .whereType<Map>()
                  .map(
                    (m) => RecentRemotePeer.fromJson(
                      m.map((k, v) => MapEntry(k.toString(), v)),
                    ),
                  )
                  .where((p) => p.deviceCode.isNotEmpty)
                  .take(20)
                  .toList()
            : const [],
      );

  RemoteClientPrefs copyWith({
    String? viewMode,
    String? scrollMode,
    String? qualityPreset,
    int? customQuality,
    int? customFps,
    bool? adaptiveBitrate,
    int? maxWidth,
    int? customBitrateKbps,
    String? preferredCodec,
    int? trackpadSpeed,
    bool? showRemoteCursor,
    bool? showQualityHud,
    bool? lockOnDisconnect,
    bool? muteAudioOnConnect,
    bool? disableClipboardOnConnect,
    bool? blockInputOnConnect,
    bool? privacyCurtainOnConnect,
    bool? grabSystemKeys,
    String? incomingPrintMode,
    String? preferredPrinterName,
    bool? autoPrintWithoutDialog,
    Set<String>? favoriteCodes,
    List<RecentRemotePeer>? recentPeers,
    Set<String>? savedPasswordTargets,
    List<LanDiscoveredPeer>? lanPeers,
    bool? isScanningLan,
    bool? gridView,
  }) => RemoteClientPrefs(
    viewMode: viewMode ?? this.viewMode,
    scrollMode: scrollMode ?? this.scrollMode,
    qualityPreset: qualityPreset != null
        ? normalizeQualityPreset(qualityPreset)
        : normalizeQualityPreset(this.qualityPreset),
    customQuality: (customQuality ?? this.customQuality).clamp(10, 100),
    customFps: (customFps ?? this.customFps).clamp(5, 120),
    adaptiveBitrate: adaptiveBitrate ?? this.adaptiveBitrate,
    maxWidth: (maxWidth ?? this.maxWidth).clamp(0, 7680),
    customBitrateKbps: customBitrateKbps ?? this.customBitrateKbps,
    preferredCodec: preferredCodec != null
        ? normalizeCodec(preferredCodec)
        : normalizeCodec(this.preferredCodec),
    trackpadSpeed: (trackpadSpeed ?? this.trackpadSpeed).clamp(50, 200),
    showRemoteCursor: showRemoteCursor ?? this.showRemoteCursor,
    showQualityHud: showQualityHud ?? this.showQualityHud,
    lockOnDisconnect: lockOnDisconnect ?? this.lockOnDisconnect,
    muteAudioOnConnect: muteAudioOnConnect ?? this.muteAudioOnConnect,
    disableClipboardOnConnect:
        disableClipboardOnConnect ?? this.disableClipboardOnConnect,
    blockInputOnConnect: blockInputOnConnect ?? this.blockInputOnConnect,
    privacyCurtainOnConnect:
        privacyCurtainOnConnect ?? this.privacyCurtainOnConnect,
    grabSystemKeys: grabSystemKeys ?? this.grabSystemKeys,
    incomingPrintMode: incomingPrintMode ?? this.incomingPrintMode,
    preferredPrinterName: preferredPrinterName ?? this.preferredPrinterName,
    autoPrintWithoutDialog:
        autoPrintWithoutDialog ?? this.autoPrintWithoutDialog,
    favoriteCodes: favoriteCodes ?? this.favoriteCodes,
    recentPeers: recentPeers ?? this.recentPeers,
    savedPasswordTargets: savedPasswordTargets ?? this.savedPasswordTargets,
    lanPeers: lanPeers ?? this.lanPeers,
    isScanningLan: isScanningLan ?? this.isScanningLan,
    gridView: gridView ?? this.gridView,
  );
}

class RemoteClientPrefsController extends Notifier<RemoteClientPrefs> {
  @override
  RemoteClientPrefs build() {
    final prefs = ref.read(appPreferencesProvider);
    RemoteClientPrefs loaded = const RemoteClientPrefs();
    final raw = prefs.remoteClientPrefsJson;
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          loaded = RemoteClientPrefs.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      } catch (_) {}
    }
    return loaded.copyWith(
      savedPasswordTargets: prefs.savedRemotePasswords.keys.toSet(),
    );
  }

  void _persistPrefs(RemoteClientPrefs next) {
    unawaited(
      ref
          .read(appPreferencesProvider)
          .setRemoteClientPrefsJson(jsonEncode(next.toJson())),
    );
  }

  String? getSavedPassword(String target) =>
      ref.read(appPreferencesProvider).getSavedRemotePassword(target);

  Future<void> saveDevicePassword(String target, String password) async {
    final clean = target.trim();
    final pw = password.trim();
    if (clean.isEmpty || pw.isEmpty) return;
    await ref.read(appPreferencesProvider).saveRemotePassword(clean, pw);
    if (!ref.mounted) return;
    state = state.copyWith(
      savedPasswordTargets: ref
          .read(appPreferencesProvider)
          .savedRemotePasswords
          .keys
          .toSet(),
    );
  }

  Future<void> removeDevicePassword(String target) async {
    final clean = target.trim();
    if (clean.isEmpty) return;
    await ref.read(appPreferencesProvider).removeRemotePassword(clean);
    if (!ref.mounted) return;
    state = state.copyWith(
      savedPasswordTargets: ref
          .read(appPreferencesProvider)
          .savedRemotePasswords
          .keys
          .toSet(),
    );
  }

  void update({
    String? viewMode,
    String? scrollMode,
    String? qualityPreset,
    int? customQuality,
    int? customFps,
    bool? adaptiveBitrate,
    int? maxWidth,
    int? customBitrateKbps,
    String? preferredCodec,
    int? trackpadSpeed,
    bool? showRemoteCursor,
    bool? showQualityHud,
    bool? lockOnDisconnect,
    bool? muteAudioOnConnect,
    bool? disableClipboardOnConnect,
    bool? blockInputOnConnect,
    bool? privacyCurtainOnConnect,
    bool? grabSystemKeys,
    String? incomingPrintMode,
    String? preferredPrinterName,
    bool? autoPrintWithoutDialog,
    bool? gridView,
  }) {
    state = state.copyWith(
      viewMode: viewMode,
      scrollMode: scrollMode,
      qualityPreset: qualityPreset,
      customQuality: customQuality,
      customFps: customFps,
      adaptiveBitrate: adaptiveBitrate,
      maxWidth: maxWidth,
      customBitrateKbps: customBitrateKbps,
      preferredCodec: preferredCodec,
      trackpadSpeed: trackpadSpeed,
      showRemoteCursor: showRemoteCursor,
      showQualityHud: showQualityHud,
      lockOnDisconnect: lockOnDisconnect,
      muteAudioOnConnect: muteAudioOnConnect,
      disableClipboardOnConnect: disableClipboardOnConnect,
      blockInputOnConnect: blockInputOnConnect,
      privacyCurtainOnConnect: privacyCurtainOnConnect,
      grabSystemKeys: grabSystemKeys,
      incomingPrintMode: incomingPrintMode,
      preferredPrinterName: preferredPrinterName,
      autoPrintWithoutDialog: autoPrintWithoutDialog,
      gridView: gridView,
    );
    _persistPrefs(state);
  }

  void toggleFavorite(String deviceCode) {
    final code = deviceCode.trim();
    if (code.isEmpty) return;
    final next = Set<String>.from(state.favoriteCodes);
    if (!next.remove(code)) {
      next.add(code);
    }
    state = state.copyWith(favoriteCodes: next);
    _persistPrefs(state);
  }

  void recordRecent(
    String deviceCode, {
    String hostname = '',
    String ipAddress = '',
  }) {
    final code = deviceCode.trim();
    if (code.isEmpty) return;
    final next = <RecentRemotePeer>[
      RecentRemotePeer(
        deviceCode: code,
        hostname: hostname,
        ipAddress: ipAddress,
        connectedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      ...state.recentPeers.where((p) => p.deviceCode != code),
    ];
    state = state.copyWith(recentPeers: next.take(20).toList());
    _persistPrefs(state);
  }

  Future<void> scanLanPeers() async {
    if (state.isScanningLan) return;
    state = state.copyWith(isScanningLan: true);
    try {
      final raw = await Future<String>.microtask(
        () => ref
            .read(rustCoreServiceProvider)
            .remoteScanLanPeersJson(timeoutMs: 800),
      );
      if (!ref.mounted) return;
      final decoded = jsonDecode(raw);
      final peers = decoded is List
          ? decoded
                .whereType<Map<String, dynamic>>()
                .map(LanDiscoveredPeer.fromJson)
                .where((p) => p.deviceCode.isNotEmpty || p.ipAddress.isNotEmpty)
                .toList()
          : const <LanDiscoveredPeer>[];
      state = state.copyWith(lanPeers: peers, isScanningLan: false);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(isScanningLan: false);
    }
  }

  int sendWol(List<String> macs, {String? subnet}) {
    final cleaned = macs
        .map((m) => m.trim())
        .where((m) => m.isNotEmpty)
        .toList();
    if (cleaned.isEmpty) return 0;
    try {
      return ref
          .read(rustCoreServiceProvider)
          .remoteSendWol(macs: cleaned, subnet: subnet);
    } catch (_) {
      return 0;
    }
  }
}

final remoteClientPrefsProvider =
    NotifierProvider<RemoteClientPrefsController, RemoteClientPrefs>(
      RemoteClientPrefsController.new,
    );
