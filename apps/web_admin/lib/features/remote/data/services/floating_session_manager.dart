// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/security/encrypted_storage_service.dart';
import '../../../auth/data/repositories/auth_repository.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../models/connection_models.dart';
import '../models/floating_session_model.dart';
import '../../presentation/bloc/remote_session_bloc.dart';
import '../../presentation/bloc/remote_session_event.dart';

class FloatingSessionManager extends ChangeNotifier {
  final List<FloatingSessionModel> _sessions = [];
  final Map<String, StreamSubscription> _blocSubs = {};
  int _nextZIndex = 1;
  int _counter = 0;
  String? _activeFocusedSessionId;

  List<FloatingSessionModel> get sessions => List.unmodifiable(_sessions);
  int get activeSessionCount => _sessions.length;
  String? get activeFocusedSessionId => _activeFocusedSessionId;

  Future<FloatingSessionModel> openSession({
    required String peerId,
    String? hostname,
    String? password,
    Map<String, dynamic>? preIssuedToken,
  }) async {
    final cleanPeerId = peerId.replaceAll(' ', '').trim();

    // Check if session with same peerId already exists
    final existingIndex = _sessions.indexWhere((s) => s.peerId == cleanPeerId);
    if (existingIndex != -1) {
      final existing = _sessions[existingIndex];
      existing.isMinimized = false;
      bringToFront(existing.sessionId);
      if (password != null && password.isNotEmpty) {
        existing.bloc.add(RemoteSessionSubmitPassword(password));
      }
      notifyListeners();
      return existing;
    }

    _counter++;
    final sessionId =
        'session_${DateTime.now().millisecondsSinceEpoch}_$_counter';
    final offsetStep = (_sessions.length % 8);
    final initialPos =
        Offset(80.0 + offsetStep * 35.0, 60.0 + offsetStep * 25.0);
    final initialSize = const Size(960, 640);

    final bloc = RemoteSessionBloc();

    final session = FloatingSessionModel(
      sessionId: sessionId,
      peerId: cleanPeerId,
      hostname: hostname ?? '',
      position: initialPos,
      size: initialSize,
      bloc: bloc,
      zIndex: _nextZIndex++,
    );

    // Listen to bloc stream for peer_info events
    final sub = bloc.stream.listen((state) {
      final host = state.peerInfo?.hostname;
      if (host == null || host.isEmpty || host == session.liveHostname) return;
      session.hostname = host;
      session.liveHostname = host;
      notifyListeners();
    });
    _blocSubs[sessionId] = sub;

    _sessions.add(session);
    _activeFocusedSessionId = sessionId;

    // Resolve same-origin clean-room WS URLs if running on Web
    String rendezvousServer = '/ws/bvdkkh/signal';
    String relayServer = '/ws/bvdkkh/relay';

    if (kIsWeb) {
      final base = Uri.base;
      final proto = base.scheme == 'https' ? 'wss:' : 'ws:';
      final portSuffix = base.hasPort ? ':${base.port}' : '';
      rendezvousServer = '$proto//${base.host}$portSuffix/ws/bvdkkh/signal';
      relayServer = '$proto//${base.host}$portSuffix/ws/bvdkkh/relay';
    }

    final userInfoFuture = getIt.isRegistered<AuthRepository>()
        ? getIt<AuthRepository>().getUserInfo().catchError((Object _) => null)
        : null;
    final autoPrivacyFuture = getIt.isRegistered<DeviceRepository>()
        ? getIt<DeviceRepository>()
            .shouldAutoEnablePrivacyMode(cleanPeerId)
            .catchError((Object _) => false)
        : Future<bool>.value(false);

    // Dual Principal Ed25519 Relay JWT handles session authorization (no static server password).
    String? effectivePassword = password;
    if (effectivePassword == null || effectivePassword.isEmpty) {
      try {
        if (getIt.isRegistered<EncryptedStorageService>()) {
          final storage = getIt<EncryptedStorageService>();
          effectivePassword = await storage.getString('remote_pwd_$cleanPeerId');
        }
      } catch (_) {}
    }

    final userInfo = await userInfoFuture;
    if (userInfo != null &&
        !userInfo.hasPermission(AppPermissions.devicesControl)) {
      closeSession(sessionId);
      return session;
    }

    // Request short-lived JWT session token from backend before connecting.
    String? relaySessionId;
    String? sessionToken;
    bool? autoAuthAllowed;
    if (preIssuedToken != null || getIt.isRegistered<DeviceRepository>()) {
      final tokenResult = preIssuedToken ??
          await getIt<DeviceRepository>()
              .requestSessionToken(cleanPeerId, mode: 'desktop');
      if (tokenResult['denied'] == true ||
          (tokenResult['session_token']?.toString() ?? '').isEmpty) {
        debugPrint(
          '[FloatingSessionManager] session-token denied for $cleanPeerId: ${tokenResult['message']}',
        );
        closeSession(sessionId);
        return session;
      }
      relaySessionId = tokenResult['session_id']?.toString();
      sessionToken = tokenResult['session_token']?.toString();
      autoAuthAllowed = tokenResult['auto_auth_allowed'] == true;
      if (!kIsWeb) {
        final endpoints = tokenResult['endpoints'];
        if (endpoints is Map && endpoints['lan_ws'] is String) {
          final lanWs = (endpoints['lan_ws'] as String).trim();
          if (lanWs.isNotEmpty) {
            final baseWs = lanWs.endsWith('/')
                ? lanWs.substring(0, lanWs.length - 1)
                : lanWs;
            rendezvousServer = baseWs.endsWith('/signal')
                ? baseWs
                : '$baseWs/signal';
            relayServer = baseWs.endsWith('/relay')
                ? baseWs
                : '$baseWs/relay';
          }
        }
      }
    } else {
      closeSession(sessionId);
      return session;
    }

    final autoEnablePrivacyMode = await autoPrivacyFuture;
    if (bloc.isClosed) return session;

    final actorUsername = userInfo?.effectiveUsername ?? '';
    final actorName = userInfo?.effectiveDisplayName ?? '';

    // Start connecting with complete configuration
    final config = ConnectionConfig(
      peerId: cleanPeerId,
      rendezvousServer: rendezvousServer,
      relayServer: relayServer,
      sessionId: relaySessionId,
      sessionToken: sessionToken,
      relayWsUrl: rendezvousServer,
      storedPassword: effectivePassword,
      myId: actorUsername.isEmpty ? 'admin-web' : '$actorUsername-web',
      myName: actorName.isEmpty ? 'Admin Portal' : actorName,
      autoEnablePrivacyMode: autoEnablePrivacyMode,
      autoAuthAllowed: autoAuthAllowed,
    );
    bloc.add(RemoteSessionConnect(config));

    notifyListeners();
    return session;
  }

  void closeSession(String sessionId) {
    final index = _sessions.indexWhere((s) => s.sessionId == sessionId);
    if (index != -1) {
      final session = _sessions.removeAt(index);
      _blocSubs[sessionId]?.cancel();
      _blocSubs.remove(sessionId);
      session.bloc.add(const RemoteSessionDisconnect());
      session.bloc.close();

      if (_activeFocusedSessionId == sessionId) {
        _activeFocusedSessionId =
            _sessions.isNotEmpty ? _sessions.last.sessionId : null;
      }
      notifyListeners();
    }
  }

  void closeAllSessions() {
    for (final session in _sessions) {
      _blocSubs[session.sessionId]?.cancel();
      session.bloc.add(const RemoteSessionDisconnect());
      session.bloc.close();
    }
    _blocSubs.clear();
    _sessions.clear();
    _activeFocusedSessionId = null;
    notifyListeners();
  }

  void minimizeSession(String sessionId) {
    final session = getSession(sessionId);
    if (session != null) {
      session.isMinimized = true;
      if (_activeFocusedSessionId == sessionId) {
        final visible = _sessions.where((s) => !s.isMinimized).toList();
        _activeFocusedSessionId =
            visible.isNotEmpty ? visible.last.sessionId : null;
      }
      notifyListeners();
    }
  }

  void restoreSession(String sessionId) {
    final session = getSession(sessionId);
    if (session != null) {
      session.isMinimized = false;
      bringToFront(sessionId);
    }
  }

  void minimizeAllSessions() {
    for (final session in _sessions) {
      session.isMinimized = true;
    }
    _activeFocusedSessionId = null;
    notifyListeners();
  }

  void toggleMaximizeSession(String sessionId) {
    final session = getSession(sessionId);
    if (session != null) {
      session.isMaximized = !session.isMaximized;
      if (session.isMaximized) {
        session.isMinimized = false;
      }
      bringToFront(sessionId);
    }
  }

  void updatePosition(String sessionId, Offset pos) {
    final session = getSession(sessionId);
    if (session != null) {
      session.position = pos;
      notifyListeners();
    }
  }

  void updateSize(String sessionId, Size size) {
    final session = getSession(sessionId);
    if (session != null) {
      session.size = size;
      notifyListeners();
    }
  }

  void bringToFront(String sessionId) {
    final session = getSession(sessionId);
    if (session != null) {
      session.isMinimized = false;
      session.zIndex = _nextZIndex++;
      _activeFocusedSessionId = sessionId;
      notifyListeners();
    }
  }

  FloatingSessionModel? getSession(String sessionId) {
    final index = _sessions.indexWhere((s) => s.sessionId == sessionId);
    if (index != -1) return _sessions[index];
    return null;
  }

  @override
  void dispose() {
    closeAllSessions();
    super.dispose();
  }
}
