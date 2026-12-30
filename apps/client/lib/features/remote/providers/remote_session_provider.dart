import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../domain/models/staff_user.dart';
import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';
import '../domain/remote_models.dart';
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
      activeCodec: st.activeCodec,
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
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[ipTarget] = RemoteSessionTabState(
        targetDeviceCode: ipTarget,
        displayName: displayName.isNotEmpty ? displayName : ipTarget,
        connecting: true,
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
        sessionToken: (trimmedPassword != null && trimmedPassword.isNotEmpty)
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
      final next = Map<String, RemoteSessionTabState>.from(state.sessions);
      next[target] = RemoteSessionTabState(
        targetDeviceCode: target,
        displayName: displayName.isNotEmpty ? displayName : target,
        connecting: true,
        isVip: issued.isVipTarget,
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
    ref.read(rustCoreServiceProvider).remoteDisconnect(target: targetDeviceCode);
    final next = Map<String, RemoteSessionTabState>.from(state.sessions)
      ..remove(targetDeviceCode);
    state = state.copyWith(
      sessions: next,
      activeTarget: next.isEmpty ? null : next.keys.first,
      clearActive: next.isEmpty,
    );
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

  void sendMouseEvent({
    required String targetDeviceCode,
    required int mask,
    required int x,
    required int y,
  }) {
    ref
        .read(rustCoreServiceProvider)
        .remoteSendInputJson(
          target: targetDeviceCode,
          inputJson: jsonEncode({
            'kind': 'mouse',
            'mask': mask,
            'x': x,
            'y': y,
            'modifiers': const <String>[],
          }),
        );
  }

  void sendSystemAction(String targetDeviceCode, String action) {
    ref
        .read(rustCoreServiceProvider)
        .remoteSendControlJson(
          target: targetDeviceCode,
          controlJson: jsonEncode({
            'kind': 'system_action',
            'action': action,
          }),
        );
  }

  void sendKeyEvent({
    required String targetDeviceCode,
    required String key,
    required bool down,
    List<String> modifiers = const [],
  }) {
    ref
        .read(rustCoreServiceProvider)
        .remoteSendInputJson(
          target: targetDeviceCode,
          inputJson: jsonEncode({
            'kind': 'key',
            'key': key,
            'down': down,
            'modifiers': modifiers,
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
