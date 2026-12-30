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
    this.customFps = 30,
    this.customBitrateKbps = 4000,
    this.preferredCodec = 'auto',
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
    this.lanPeers = const [],
    this.isScanningLan = false,
    this.gridView = true,
  });

  final String viewMode;
  final String scrollMode;
  final String qualityPreset;
  final int customFps;
  final int customBitrateKbps;
  final String preferredCodec;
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
  final List<LanDiscoveredPeer> lanPeers;
  final bool isScanningLan;
  final bool gridView;

  RemoteClientPrefs copyWith({
    String? viewMode,
    String? scrollMode,
    String? qualityPreset,
    int? customFps,
    int? customBitrateKbps,
    String? preferredCodec,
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
    List<LanDiscoveredPeer>? lanPeers,
    bool? isScanningLan,
    bool? gridView,
  }) => RemoteClientPrefs(
    viewMode: viewMode ?? this.viewMode,
    scrollMode: scrollMode ?? this.scrollMode,
    qualityPreset: qualityPreset ?? this.qualityPreset,
    customFps: customFps ?? this.customFps,
    customBitrateKbps: customBitrateKbps ?? this.customBitrateKbps,
    preferredCodec: preferredCodec ?? this.preferredCodec,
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
    lanPeers: lanPeers ?? this.lanPeers,
    isScanningLan: isScanningLan ?? this.isScanningLan,
    gridView: gridView ?? this.gridView,
  );
}

class RemoteClientPrefsController extends Notifier<RemoteClientPrefs> {
  @override
  RemoteClientPrefs build() => const RemoteClientPrefs();

  void update({
    String? viewMode,
    String? scrollMode,
    String? qualityPreset,
    int? customFps,
    int? customBitrateKbps,
    String? preferredCodec,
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
      customFps: customFps,
      customBitrateKbps: customBitrateKbps,
      preferredCodec: preferredCodec,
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
  }

  void toggleFavorite(String deviceCode) {
    final code = deviceCode.trim();
    if (code.isEmpty) return;
    final next = Set<String>.from(state.favoriteCodes);
    if (!next.remove(code)) {
      next.add(code);
    }
    state = state.copyWith(favoriteCodes: next);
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
