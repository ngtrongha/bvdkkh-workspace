import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../domain/models/staff_user.dart';
import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';
import '../domain/remote_models.dart';
import 'remote_client_prefs_provider.dart';
import 'remote_file_transfer_provider.dart';

bool isDirectLanIpTarget(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.startsWith('[')) {
    final closeIdx = trimmed.indexOf(']');
    if (closeIdx <= 1) return false;
    final host = trimmed.substring(1, closeIdx);
    final rest = trimmed.substring(closeIdx + 1);
    if (!host.contains(':')) return false;
    if (rest.isEmpty) return true;
    if (!rest.startsWith(':')) return false;
    final port = int.tryParse(rest.substring(1));
    return port != null && port >= 1 && port <= 65535;
  }
  String host = trimmed;
  final colonIdx = trimmed.indexOf(':');
  if (colonIdx != -1) {
    if (trimmed.indexOf(':', colonIdx + 1) != -1) return false;
    host = trimmed.substring(0, colonIdx);
    final port = int.tryParse(trimmed.substring(colonIdx + 1));
    if (port == null || port < 1 || port > 65535) return false;
  }
  final parts = host.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) return false;
    final val = int.tryParse(part);
    if (val == null || val < 0 || val > 255) return false;
  }
  return true;
}

({String signalUrl, String relayUrl}) deriveRelayWsUrls(String rawBaseUrl) {
  var trimmed = rawBaseUrl.trim();
  while (trimmed.endsWith('/')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  if (trimmed.endsWith('/ws/bvdkkh/signal')) {
    final prefix = trimmed.substring(
      0,
      trimmed.length - '/ws/bvdkkh/signal'.length,
    );
    return (
      signalUrl: trimmed,
      relayUrl: '$prefix/ws/bvdkkh/relay',
    );
  }
  if (trimmed.endsWith('/ws/bvdkkh/relay')) {
    final prefix = trimmed.substring(
      0,
      trimmed.length - '/ws/bvdkkh/relay'.length,
    );
    return (
      signalUrl: '$prefix/ws/bvdkkh/signal',
      relayUrl: trimmed,
    );
  }
  if (trimmed.endsWith('/ws/bvdkkh')) {
    return (
      signalUrl: '$trimmed/signal',
      relayUrl: '$trimmed/relay',
    );
  }
  return (
    signalUrl: '$trimmed/ws/bvdkkh/signal',
    relayUrl: '$trimmed/ws/bvdkkh/relay',
  );
}

final class RemoteWorkspaceState {
  const RemoteWorkspaceState({
    this.sessions = const {},
    this.activeTarget,
    this.showFileTransfer = false,
    this.lastError,
  });

  final Map<String, RemoteSessionTabState> sessions;
  final String? activeTarget;
  final bool showFileTransfer;
  final String? lastError;

  RemoteSessionTabState? get activeSession =>
      activeTarget == null ? null : sessions[activeTarget!];

  RemoteWorkspaceState copyWith({
    Map<String, RemoteSessionTabState>? sessions,
    String? activeTarget,
    bool clearActive = false,
    bool? showFileTransfer,
    String? lastError,
    bool clearError = false,
  }) => RemoteWorkspaceState(
    sessions: sessions ?? this.sessions,
    activeTarget: clearActive ? null : (activeTarget ?? this.activeTarget),
    showFileTransfer: showFileTransfer ?? this.showFileTransfer,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

/// Replaces legacy `ClientBloc` with a Riverpod 3 `Notifier`.
class RemoteSessionController extends Notifier<RemoteWorkspaceState> {
  Timer? _pollTimer;

  @override
  RemoteWorkspaceState build() {
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
    });
    return const RemoteWorkspaceState();
  }

  void _ensurePolling() {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!ref.mounted || state.sessions.isEmpty) {
        _pollTimer?.cancel();
        _pollTimer = null;
        return;
      }
      _pollOnce();
    });
  }

  List<RemoteDisplayInfo> _parseDisplays(dynamic rawDisplays) {
    if (rawDisplays is! List) return const [];
    return rawDisplays
        .whereType<Map>()
        .map(
          (m) => RemoteDisplayInfo.fromJson(
            m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  void _pollOnce() {
    final rust = ref.read(rustCoreServiceProvider);
    for (final ev in rust.remotePollEvents()) {
      if (ev.kind.startsWith('file_')) {
        ref
            .read(remoteFileTransferProvider.notifier)
            .handleBridgeEvent(ev.kind, ev.dataJson);
      } else if (ev.kind == 'session_closed') {
        final next = Map<String, RemoteSessionTabState>.from(state.sessions);
        final prev = next[ev.target];
        if (prev != null) {
          final decoded = jsonDecode(ev.dataJson);
          final err = decoded is Map<String, dynamic>
              ? decoded['error'] as String?
              : null;
          next[ev.target] = prev.copyWith(
            connected: false,
            connecting: false,
            lastError: err,
          );
          state = state.copyWith(sessions: next);
        }
      } else if (ev.kind == 'peer_info') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final map = decoded.map((k, v) => MapEntry(k.toString(), v));
          final displays = _parseDisplays(map['displays']);
          final curDisplay =
              (map['current_display'] as num?)?.toInt() ?? prev.currentDisplay;
          final activeCodec = map['active_codec'] as String?;
          final caps = map['capabilities'];
          List<String>? peerCodecs;
          if (caps is Map) {
            final rawCodecs = caps['supported_codecs'];
            if (rawCodecs is List) {
              final list = rawCodecs
                  .whereType<String>()
                  .map((c) => c.trim().toLowerCase())
                  .where((c) => c.isNotEmpty)
                  .toList();
              if (list.isNotEmpty) peerCodecs = list;
            }
          }
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          final clientPrefs = ref.read(remoteClientPrefsProvider);
          next[ev.target] = prev.copyWith(
            displays: displays.isNotEmpty ? displays : prev.displays,
            currentDisplay: curDisplay,
            activeCodec: (activeCodec != null && activeCodec.isNotEmpty)
                ? activeCodec
                : prev.activeCodec,
            peerCodecs: peerCodecs ?? prev.peerCodecs,
            audioMuted: clientPrefs.muteAudioOnConnect || prev.audioMuted,
          );
          state = state.copyWith(sessions: next);

          // Auto-apply saved Remote quality & session options on handshake.
          try {
            setQuality(
              ev.target,
              quality: clientPrefs.qualityPreset,
              customQuality: clientPrefs.customQuality,
              fps: clientPrefs.customFps,
              adaptiveBitrate: clientPrefs.adaptiveBitrate,
              maxWidth: clientPrefs.maxWidth,
              codec: clientPrefs.preferredCodec,
            );
            if (clientPrefs.muteAudioOnConnect) {
              rust.remoteSetAudioMuted(target: ev.target, muted: true);
            }
            if (clientPrefs.blockInputOnConnect) {
              toggleOption(ev.target, name: 'block_input', value: true);
            }
            if (clientPrefs.privacyCurtainOnConnect) {
              toggleOption(ev.target, name: 'privacy_mode', value: true);
            }
          } catch (_) {}
        } catch (_) {}
      } else if (ev.kind == 'displays_updated') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final map = decoded.map((k, v) => MapEntry(k.toString(), v));
          final displays = _parseDisplays(map['displays']);
          final curDisplay =
              (map['current_display'] as num?)?.toInt() ?? prev.currentDisplay;
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          next[ev.target] = prev.copyWith(
            displays: displays.isNotEmpty ? displays : prev.displays,
            currentDisplay: curDisplay,
          );
          state = state.copyWith(sessions: next);
        } catch (_) {}
      } else if (ev.kind == 'clipboard') {
        final clientPrefs = ref.read(remoteClientPrefsProvider);
        if (clientPrefs.disableClipboardOnConnect) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is Map && decoded['text'] is String) {
            final text = decoded['text'] as String;
            if (text.isNotEmpty) {
              unawaited(Clipboard.setData(ClipboardData(text: text)));
            }
          }
        } catch (_) {}
      } else if (ev.kind == 'chat') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final text = decoded['text']?.toString() ?? '';
          if (text.isEmpty) continue;
          final item = RemoteSessionChatItem(
            sender: decoded['sender']?.toString() ?? prev.displayName,
            text: text,
            timestampMs:
                (decoded['timestamp_ms'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          );
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          next[ev.target] = prev.copyWith(
            chatMessages: [...prev.chatMessages, item],
          );
          state = state.copyWith(sessions: next);
        } catch (_) {}
      } else if (ev.kind == 'back_notification') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          next[ev.target] = prev.copyWith(
            blockInput: decoded['block_input_state'] is bool
                ? decoded['block_input_state'] as bool
                : prev.blockInput,
            privacyMode: decoded['privacy_mode_state'] is bool
                ? decoded['privacy_mode_state'] as bool
                : prev.privacyMode,
            uacActive: decoded['uac_active'] is bool
                ? decoded['uac_active'] as bool
                : prev.uacActive,
          );
          state = state.copyWith(sessions: next);
        } catch (_) {}
      } else if (ev.kind == 'elevation_response') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          final rawStatus = decoded is Map
              ? (decoded['status']?.toString() ?? '')
              : '';
          final msg = switch (rawStatus) {
            'No need to elevate' =>
              'Tài khoản hiện tại đã có quyền quản trị cao nhất.',
            'Ok' => 'Đã gửi yêu cầu nâng quyền UAC tới máy đích.',
            'No permission' => 'Máy đích từ chối yêu cầu nâng quyền.',
            _ => rawStatus.isEmpty
                ? 'Đã nhận phản hồi nâng quyền UAC.'
                : 'Kết quả nâng quyền UAC: $rawStatus',
          };
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          next[ev.target] = prev.copyWith(notificationMessage: msg);
          state = state.copyWith(sessions: next);
        } catch (_) {}
      } else if (ev.kind == 'codec_status') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          next[ev.target] = prev.copyWith(
            activeCodec: decoded['active_codec']?.toString() ?? prev.activeCodec,
            codecHw: decoded['hardware_accelerated'] == true,
          );
          state = state.copyWith(sessions: next);
        } catch (_) {}
      } else if (ev.kind == 'whiteboard_stroke') {
        final prev = state.sessions[ev.target];
        if (prev == null) continue;
        try {
          final decoded = jsonDecode(ev.dataJson);
          if (decoded is! Map) continue;
          final clearAll = decoded['clear_all'] == true;
          final next = Map<String, RemoteSessionTabState>.from(state.sessions);
          if (clearAll) {
            next[ev.target] = prev.copyWith(whiteboardStrokes: const []);
          } else {
            final rawPts = decoded['points'];
            final pts = rawPts is List
                ? rawPts
                      .whereType<List>()
                      .where((p) => p.length >= 2)
                      .map(
                        (p) => <double>[
                          (p[0] as num).toDouble(),
                          (p[1] as num).toDouble(),
                        ],
                      )
                      .toList()
                : <List<double>>[];
            if (pts.isNotEmpty) {
              final stroke = RemoteWhiteboardStroke(
                strokeId:
                    decoded['stroke_id']?.toString() ??
                    DateTime.now().microsecondsSinceEpoch.toString(),
                colorArgb:
                    (decoded['color_argb'] as num?)?.toInt() ?? 0xFF0D9488,
                width: (decoded['width'] as num?)?.toDouble() ?? 3.0,
                points: pts,
              );
              next[ev.target] = prev.copyWith(
                whiteboardStrokes: [...prev.whiteboardStrokes, stroke],
              );
            }
          }
          state = state.copyWith(sessions: next);
        } catch (_) {}
      }
    }

    final active = state.activeTarget;
    if (active == null) return;
    final st = rust.remoteStatus(target: active);
    final frame = rust.remotePollFrame(target: active);
    final prev = state.sessions[active];
    if (prev == null) return;

    final updated = prev.copyWith(
      connected: st.connected,
      connecting: st.connecting,
      fps: st.fps,
      rttMs: st.rttMs,
      supportedCodecs: st.supportedCodecs.isNotEmpty
          ? st.supportedCodecs
          : prev.supportedCodecs,
      hwCodecs: st.hwCodecs.isNotEmpty ? st.hwCodecs : prev.hwCodecs,
      peerCodecs: st.peerCodecs.isNotEmpty ? st.peerCodecs : prev.peerCodecs,
      activeCodec: st.activeCodec,
      codecHw: st.codecHw,
      lastError: st.lastError,
      clearError: st.lastError == null,
      frameSeq: frame?.frameSeq ?? prev.frameSeq,
      width: frame?.width ?? prev.width,
      height: frame?.height ?? prev.height,
      rgba: frame?.rgba ?? prev.rgba,
    );
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[active] = updated;
    state = state.copyWith(sessions: next);
  }

  void selectSession(String targetDeviceCode) {
    if (state.sessions.containsKey(targetDeviceCode)) {
      state = state.copyWith(activeTarget: targetDeviceCode);
    }
  }

  void toggleFileTransfer() {
    state = state.copyWith(showFileTransfer: !state.showFileTransfer);
  }

  Future<bool> connectByDeviceCode(
    String deviceCode, {
    String displayName = '',
    String mode = 'desktop',
    int? supportTicketId,
    String? password,
  }) {
    final clean = deviceCode.trim();
    if (isDirectLanIpTarget(clean)) {
      return _connectDirectLanIp(
        clean,
        displayName: displayName,
        mode: mode,
        password: password,
      );
    }
    return _connectIssued(
      deviceCode: clean,
      displayName: displayName,
      mode: mode,
      supportTicketId: supportTicketId,
    );
  }

  Future<String?> lookupServerDevicePassword({
    String? deviceCode,
    String? ipAddress,
  }) async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (token == null ||
        token.isEmpty ||
        !(auth.user?.canControlRemoteDevices ?? false)) {
      return null;
    }
    try {
      final prefs = ref.read(appPreferencesProvider);
      final api = ref.read(hospitalApiClientProvider);
      final cred = await api.fetchDeviceCredential(
        baseUrl: prefs.lanServerUrl,
        accessToken: token,
        deviceCode: deviceCode,
        ipAddress: ipAddress,
      );
      final pw = cred?.password?.trim();
      return (pw != null && pw.isNotEmpty) ? pw : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _connectDirectLanIp(
    String ipTarget, {
    String displayName = '',
    String mode = 'desktop',
    String? password,
  }) async {
    final auth = ref.read(authControllerProvider);
    if (!(auth.user?.canControlRemoteDevices ?? false)) {
      state = state.copyWith(
        lastError:
            'Tài khoản của bạn chưa được cấp quyền điều khiển máy trạm từ xa (devices:control).',
      );
      return false;
    }
    state = state.copyWith(clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final clientPrefs = ref.read(remoteClientPrefsProvider);
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[ipTarget] = RemoteSessionTabState(
        targetDeviceCode: ipTarget,
        displayName: displayName.isNotEmpty ? displayName : ipTarget,
        connecting: true,
        qualityPreset: RemoteClientPrefs.normalizeQualityPreset(
          clientPrefs.qualityPreset,
        ),
        customQuality: clientPrefs.customQuality,
        targetFps: clientPrefs.customFps,
        adaptiveBitrate: clientPrefs.adaptiveBitrate,
        maxWidth: clientPrefs.maxWidth,
        preferredCodec: RemoteClientPrefs.normalizeCodec(
          clientPrefs.preferredCodec,
        ),
      );
      state = state.copyWith(
        sessions: next,
        activeTarget: ipTarget,
        clearError: true,
      );
      final rust = ref.read(rustCoreServiceProvider);
      rust.remoteInit(
        deviceCode: ref.read(boundDeviceCodeProvider) ?? '',
        relayWsUrl: '',
        apiInternalUrl: prefs.lanServerUrl,
        apiAuthToken: auth.accessToken ?? '',
      );
      final trimmedPassword = password?.trim();
      rust.remoteConnect(
        target: ipTarget,
        password: (trimmedPassword != null && trimmedPassword.isNotEmpty)
            ? trimmedPassword
            : null,
        viewerName: auth.user?.fullName,
        mode: mode,
      );
      _ensurePolling();
      return true;
    } catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(lastError: err.toString());
      return false;
    }
  }

  /// 1-click remote control by staff `user_id` directly from Chat or Support Ticket.
  Future<bool> connectToUser(
    String userId, {
    String displayName = '',
    String mode = 'desktop',
    int? supportTicketId,
  }) => _connectIssued(
    userId: userId.trim(),
    displayName: displayName,
    mode: mode,
    supportTicketId: supportTicketId,
  );

  Future<bool> _connectIssued({
    String? deviceCode,
    String? userId,
    String displayName = '',
    String mode = 'desktop',
    int? supportTicketId,
  }) async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (token == null || token.isEmpty) {
      state = state.copyWith(lastError: 'Vui lòng đăng nhập lại máy chủ LAN.');
      return false;
    }
    state = state.copyWith(clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final api = ref.read(hospitalApiClientProvider);
      final issued = await api.requestRemoteSessionToken(
        baseUrl: prefs.lanServerUrl,
        accessToken: token,
        deviceCode: deviceCode,
        userId: userId,
        mode: mode,
        supportTicketId: supportTicketId,
      );
      if (!ref.mounted) return false;
      final target = issued.targetDeviceCode;
      final clientPrefs = ref.read(remoteClientPrefsProvider);
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[target] = RemoteSessionTabState(
        targetDeviceCode: target,
        displayName: displayName.isNotEmpty ? displayName : target,
        connecting: true,
        isVip: issued.isVipTarget,
        qualityPreset: RemoteClientPrefs.normalizeQualityPreset(
          clientPrefs.qualityPreset,
        ),
        customQuality: clientPrefs.customQuality,
        targetFps: clientPrefs.customFps,
        adaptiveBitrate: clientPrefs.adaptiveBitrate,
        maxWidth: clientPrefs.maxWidth,
        preferredCodec: RemoteClientPrefs.normalizeCodec(
          clientPrefs.preferredCodec,
        ),
      );
      state = state.copyWith(
        sessions: next,
        activeTarget: target,
        clearError: true,
      );

      final rust = ref.read(rustCoreServiceProvider);
      final derived = deriveRelayWsUrls(issued.relayWsUrl);
      final sigUrl = derived.signalUrl;
      final relUrl = derived.relayUrl;
      rust.remoteInit(
        deviceCode: ref.read(boundDeviceCodeProvider) ?? '',
        relayWsUrl: sigUrl,
        apiInternalUrl: prefs.lanServerUrl,
        apiAuthToken: token,
      );
      rust.remoteConnect(
        target: target,
        sessionToken: issued.relayToken,
        password: issued.devicePassword,
        sessionId: issued.sessionId,
        viewerName: auth.user?.fullName,
        signalWsUrl: sigUrl,
        relayWsUrl: relUrl,
        mode: mode,
      );
      _ensurePolling();
      return true;
    } catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(lastError: err.toString());
      return false;
    }
  }

  void disconnectSession(String targetDeviceCode) {
    final prev = state.sessions[targetDeviceCode];
    if (prev != null &&
        prev.connected &&
        ref.read(remoteClientPrefsProvider).lockOnDisconnect) {
      try {
        sendSystemAction(targetDeviceCode, 'lock_screen');
      } catch (_) {}
    }
    ref.read(rustCoreServiceProvider).remoteDisconnect(target: targetDeviceCode);
    final next = Map<String, RemoteSessionTabState>.from(state.sessions)
      ..remove(targetDeviceCode);
    state = state.copyWith(
      sessions: next,
      activeTarget: next.isEmpty ? null : next.keys.first,
      clearActive: next.isEmpty,
    );
  }

  void clearSessionNotification(String targetDeviceCode) {
    final prev = state.sessions[targetDeviceCode];
    if (prev == null || prev.notificationMessage == null) return;
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(clearNotification: true);
    state = state.copyWith(sessions: next);
  }

  void setSessionNotification(String targetDeviceCode, String message) {
    final prev = state.sessions[targetDeviceCode];
    if (prev == null) return;
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(notificationMessage: message);
    state = state.copyWith(sessions: next);
  }

  void toggleGrabSystemKeys(String targetDeviceCode) {
    final prev = state.sessions[targetDeviceCode];
    if (prev == null) return;
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(
      grabSystemKeys: !prev.grabSystemKeys,
    );
    state = state.copyWith(sessions: next);
  }

  Future<void> syncClipboardNow(String targetDeviceCode) async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.isEmpty) {
        setSessionNotification(
          targetDeviceCode,
          'Clipboard hiện tại đang trống.',
        );
        return;
      }
      sendControlPayload(targetDeviceCode, {
        'type': 'clipboard_sync',
        'text': text,
        'compressed': false,
      });
      setSessionNotification(
        targetDeviceCode,
        'Đã gửi nội dung Clipboard tới máy đích.',
      );
    } catch (_) {
      setSessionNotification(
        targetDeviceCode,
        'Không thể đọc Clipboard cục bộ.',
      );
    }
  }

  void sendSessionChat(String targetDeviceCode, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final prev = state.sessions[targetDeviceCode];
    if (prev == null) return;
    final sender = ref.read(authControllerProvider).user?.fullName ?? 'CNTT';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    sendControlPayload(targetDeviceCode, {
      'type': 'chat_message',
      'sender': sender,
      'text': trimmed,
      'timestamp_ms': nowMs,
    });
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(
      chatMessages: [
        ...prev.chatMessages,
        RemoteSessionChatItem(
          sender: sender,
          text: trimmed,
          timestampMs: nowMs,
          isSelf: true,
        ),
      ],
    );
    state = state.copyWith(sessions: next);
  }

  void addWhiteboardStroke(
    String targetDeviceCode,
    RemoteWhiteboardStroke stroke,
  ) {
    final prev = state.sessions[targetDeviceCode];
    if (prev == null) return;
    sendControlPayload(targetDeviceCode, {
      'type': 'whiteboard_stroke',
      'stroke_id': stroke.strokeId,
      'color_argb': stroke.colorArgb,
      'width': stroke.width,
      'points': stroke.points,
      'clear_all': false,
    });
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(
      whiteboardStrokes: [...prev.whiteboardStrokes, stroke],
    );
    state = state.copyWith(sessions: next);
  }

  void clearWhiteboard(String targetDeviceCode) {
    final prev = state.sessions[targetDeviceCode];
    if (prev == null) return;
    sendControlPayload(targetDeviceCode, {
      'type': 'whiteboard_stroke',
      'stroke_id': 'clear',
      'color_argb': 0,
      'width': 0.0,
      'points': const <List<double>>[],
      'clear_all': true,
    });
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = prev.copyWith(whiteboardStrokes: const []);
    state = state.copyWith(sessions: next);
  }

  void disconnectAll() {
    ref.read(rustCoreServiceProvider).remoteDisconnectAll();
    state = const RemoteWorkspaceState();
  }

  void toggleMute(String targetDeviceCode) {
    final cur = state.sessions[targetDeviceCode];
    if (cur == null) return;
    final muted = !cur.audioMuted;
    ref
        .read(rustCoreServiceProvider)
        .remoteSetAudioMuted(target: targetDeviceCode, muted: muted);
    final next = Map<String, RemoteSessionTabState>.from(state.sessions);
    next[targetDeviceCode] = cur.copyWith(audioMuted: muted);
    state = state.copyWith(sessions: next);
  }

  void sendRawInputJson(String targetDeviceCode, String inputJson) {
    try {
      ref
          .read(rustCoreServiceProvider)
          .remoteSendInputJson(target: targetDeviceCode, inputJson: inputJson);
    } catch (_) {}
  }

  void sendMouseEvent({
    required String targetDeviceCode,
    required int mask,
    required int x,
    required int y,
    List<String> modifiers = const [],
  }) {
    sendRawInputJson(
      targetDeviceCode,
      jsonEncode({
        'kind': 'mouse',
        'mask': mask,
        'x': x,
        'y': y,
        'modifiers': modifiers,
      }),
    );
  }

  void setQuality(
    String targetDeviceCode, {
    required String quality,
    int? customQuality,
    int? fps,
    bool? adaptiveBitrate,
    int? maxWidth,
    String? codec,
  }) {
    final prev = state.sessions[targetDeviceCode];
    final normalizedQuality = RemoteClientPrefs.normalizeQualityPreset(quality);
    final normalizedCodec = RemoteClientPrefs.normalizeCodec(
      codec ?? prev?.preferredCodec,
    );
    final clampedQuality = (customQuality ?? prev?.customQuality ?? 75).clamp(
      10,
      100,
    );
    final clampedFps = (fps ?? prev?.targetFps ?? 30).clamp(5, 120);
    final nextAbr = adaptiveBitrate ?? prev?.adaptiveBitrate ?? true;
    final nextMaxWidth = (maxWidth ?? prev?.maxWidth ?? 0).clamp(0, 7680);

    sendControlPayload(targetDeviceCode, {
      'type': 'set_quality',
      'quality': normalizedQuality,
      'custom_quality': clampedQuality,
      'fps': clampedFps,
      'adaptive_bitrate': nextAbr,
      'max_width': nextMaxWidth,
      'codec': normalizedCodec,
    });

    if (prev != null) {
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[targetDeviceCode] = prev.copyWith(
        qualityPreset: normalizedQuality,
        customQuality: clampedQuality,
        targetFps: clampedFps,
        adaptiveBitrate: nextAbr,
        maxWidth: nextMaxWidth,
        preferredCodec: normalizedCodec,
      );
      state = state.copyWith(sessions: next);
    }
  }

  void changeResolution(
    String targetDeviceCode, {
    required int width,
    required int height,
    int? displayIndex,
  }) {
    sendControlPayload(targetDeviceCode, {
      'type': 'change_resolution',
      'width': width,
      'height': height,
      'display_index': ?displayIndex,
    });
  }

  void switchDisplay(String targetDeviceCode, int displayIndex) {
    sendControlPayload(targetDeviceCode, {
      'type': 'switch_display',
      'display_index': displayIndex,
    });
    final prev = state.sessions[targetDeviceCode];
    if (prev != null) {
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[targetDeviceCode] = prev.copyWith(currentDisplay: displayIndex);
      state = state.copyWith(sessions: next);
    }
  }

  void toggleOption(
    String targetDeviceCode, {
    required String name,
    required bool value,
  }) {
    sendControlPayload(targetDeviceCode, {
      'type': 'toggle_option',
      'name': name,
      'value': value,
    });
  }

  void sendSystemAction(String targetDeviceCode, String action) {
    final mapped = switch (action) {
      'restart' => 'restart_device',
      'shutdown' => 'shutdown_device',
      _ => action,
    };
    sendControlPayload(targetDeviceCode, {
      'type': 'system_action',
      'action': mapped,
    });
  }

  void sendKeyEvent({
    required String targetDeviceCode,
    required String key,
    required bool down,
    List<String> modifiers = const [],
  }) {
    final normalizedMods = modifiers
        .map((m) => m == 'ctrl' ? 'control' : m)
        .toList();
    final isSingleChar = key.runes.length == 1;
    sendRawInputJson(
      targetDeviceCode,
      jsonEncode({
        'kind': 'key',
        'down': down,
        'press': false,
        'control_key': isSingleChar ? null : key,
        'chr': isSingleChar ? key.runes.first : null,
        'unicode': isSingleChar ? key : null,
        'modifiers': normalizedMods,
      }),
    );
  }

  void sendControlPayload(
    String targetDeviceCode,
    Map<String, dynamic> payload,
  ) {
    ref
        .read(rustCoreServiceProvider)
        .remoteSendControlJson(
          target: targetDeviceCode,
          controlJson: jsonEncode(payload),
        );
  }
}

final remoteSessionProvider =
    NotifierProvider<RemoteSessionController, RemoteWorkspaceState>(
      RemoteSessionController.new,
    );

/// Stores the workstation `device_code` cryptographically bound via IPC after login.
class BoundDeviceCodeNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setCode(String? code) => state = code;
}

final boundDeviceCodeProvider =
    NotifierProvider<BoundDeviceCodeNotifier, String?>(
      BoundDeviceCodeNotifier.new,
    );
