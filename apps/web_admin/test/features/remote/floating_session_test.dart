// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/connection_models.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/floating_session_model.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/bloc/remote_session_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/bloc/remote_session_event.dart';

class _FakeDeviceRepository extends DeviceRepository {
  bool denyToken = false;
  int requestTokenCalls = 0;

  _FakeDeviceRepository(super.client);

  @override
  Future<bool> shouldAutoEnablePrivacyMode(String deviceCode) async => false;

  @override
  Future<Map<String, dynamic>> requestSessionToken(
    String deviceCode, {
    String mode = 'desktop',
  }) async {
    requestTokenCalls++;
    if (denyToken) {
      return {
        'denied': true,
        'status_code': 403,
        'message': 'Forbidden',
        'session_token': null,
      };
    }
    return {
      'denied': false,
      'session_id': 'sess-$deviceCode',
      'session_token': 'jwt-$deviceCode',
      'expires_at': 9999999999,
      'target_device_code': deviceCode,
      'is_vip': false,
      'auto_auth_allowed': true,
      'endpoints': {
        'lan_ws': 'ws://172.16.3.28:21114/ws/bvdkkh',
      },
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeDeviceRepository fakeRepo;

  setUp(() async {
    await getIt.reset();
    configureDependencies(baseUrl: 'http://localhost:8080');
    fakeRepo = _FakeDeviceRepository(getIt<DioClient>());
    await getIt.unregister<DeviceRepository>();
    getIt.registerSingleton<DeviceRepository>(fakeRepo);
  });

  tearDown(() async {
    if (getIt.isRegistered<FloatingSessionManager>()) {
      getIt<FloatingSessionManager>().closeAllSessions();
    }
    await getIt.reset();
  });

  group('FloatingSessionModel Tests', () {
    test('Initializes with expected properties', () {
      final bloc = RemoteSessionBloc();
      final session = FloatingSessionModel(
        sessionId: 'test_123',
        peerId: '100200300',
        hostname: 'PC-KETOAN-01',
        position: const Offset(100, 120),
        size: const Size(900, 600),
        bloc: bloc,
      );

      expect(session.sessionId, 'test_123');
      expect(session.peerId, '100200300');
      expect(session.displayName, 'PC-KETOAN-01');
      expect(session.isMinimized, false);
      expect(session.isMaximized, false);
      expect(session.position, const Offset(100, 120));
      expect(session.size, const Size(900, 600));

      bloc.close();
    });

    test('displayName fallbacks to peerId when hostname is empty', () {
      final bloc = RemoteSessionBloc();
      final session = FloatingSessionModel(
        sessionId: 'test_456',
        peerId: '999888777',
        hostname: '',
        position: const Offset(0, 0),
        size: const Size(800, 600),
        bloc: bloc,
      );

      expect(session.displayName, 'Thiết bị (999888777)');
      bloc.close();
    });

    test(
        'displayName dynamically updates to live hostname when peerInfo is received',
        () async {
      final manager = getIt<FloatingSessionManager>();
      final session = await manager.openSession(
        peerId: '528558873',
        hostname: 'mat-tb2',
      );
      final bloc = session.bloc;

      expect(session.displayName, 'mat-tb2');

      const peerInfo = PeerInfoModel(
        username: 'KHOATMCT',
        hostname: 'tmct-gb',
        platform: 'Windows',
        version: '1.5.8',
        currentDisplay: 0,
        displays: [],
      );

      bloc.add(const RemoteSessionEventDispatched(
        RemoteEvent('peer_info', peerInfo),
      ));

      await Future.delayed(const Duration(milliseconds: 50));

      expect(session.liveHostname, 'tmct-gb');
      expect(session.displayName, 'tmct-gb');

      bloc.close();
    });
  });

  group('FloatingSessionManager Tests', () {
    test('Opens session and updates activeSessionCount', () async {
      final manager = getIt<FloatingSessionManager>();

      final session1 = await manager.openSession(
        peerId: '111222333',
        hostname: 'MAY-CHU-01',
      );

      expect(manager.activeSessionCount, 1);
      expect(session1.peerId, '111222333');
      expect(session1.hostname, 'MAY-CHU-01');

      // Opening same peerId should focus/restore existing session instead of duplicating
      final session2 = await manager.openSession(
        peerId: '111222333',
        hostname: 'MAY-CHU-01',
      );

      expect(manager.activeSessionCount, 1);
      expect(session2.sessionId, session1.sessionId);
    });

    test('Multiple sessions can be opened concurrently with cascading offsets',
        () async {
      final manager = getIt<FloatingSessionManager>();

      final session1 = await manager.openSession(
        peerId: '111111111',
        hostname: 'PC-1',
      );

      final session2 = await manager.openSession(
        peerId: '222222222',
        hostname: 'PC-2',
      );

      expect(manager.activeSessionCount, 2);
      expect(session2.position.dx, greaterThan(session1.position.dx));
      expect(session2.zIndex, greaterThan(session1.zIndex));
    });

    test(
        'Minimize, restore, maximize, updatePosition, and updateSize work correctly',
        () async {
      final manager = getIt<FloatingSessionManager>();

      final session = await manager.openSession(
        peerId: '333444555',
        hostname: 'PC-TEST',
      );

      manager.minimizeSession(session.sessionId);
      expect(session.isMinimized, true);

      manager.restoreSession(session.sessionId);
      expect(session.isMinimized, false);

      manager.toggleMaximizeSession(session.sessionId);
      expect(session.isMaximized, true);

      manager.toggleMaximizeSession(session.sessionId);
      expect(session.isMaximized, false);

      manager.updatePosition(session.sessionId, const Offset(250, 300));
      expect(session.position, const Offset(250, 300));

      manager.updateSize(session.sessionId, const Size(1200, 800));
      expect(session.size, const Size(1200, 800));
    });

    test('Close session and closeAllSessions clean up resources', () async {
      final manager = getIt<FloatingSessionManager>();

      final session1 = await manager.openSession(peerId: '101');
      final session2 = await manager.openSession(peerId: '102');

      expect(manager.activeSessionCount, 2);
      expect(session2.sessionId, isNotEmpty);

      manager.closeSession(session1.sessionId);
      expect(manager.activeSessionCount, 1);
      expect(manager.getSession(session1.sessionId), isNull);

      manager.closeAllSessions();
      expect(manager.activeSessionCount, 0);
    });

    test(
        'FloatingSessionManager automatically updates session.hostname when peerInfo arrives',
        () async {
      final manager = getIt<FloatingSessionManager>();

      final session = await manager.openSession(
        peerId: '528558873',
        hostname: 'mat-tb2',
      );

      expect(session.hostname, 'mat-tb2');
      expect(session.displayName, 'mat-tb2');

      var hostnameNotifications = 0;
      void onSessionChanged() => hostnameNotifications++;
      manager.addListener(onSessionChanged);
      addTearDown(() => manager.removeListener(onSessionChanged));

      const peerInfo = PeerInfoModel(
        username: 'KHOATMCT',
        hostname: 'tmct-gb',
        platform: 'Windows',
        version: '1.5.8',
        currentDisplay: 0,
        displays: [],
      );

      session.bloc.add(const RemoteSessionEventDispatched(
        RemoteEvent('peer_info', peerInfo),
      ));

      await Future.delayed(const Duration(milliseconds: 50));

      expect(session.hostname, 'tmct-gb');
      expect(session.displayName, 'tmct-gb');
      expect(hostnameNotifications, 1);

      final fpsUpdate = session.bloc.stream.firstWhere(
        (state) => state.currentFps == 30,
      );
      session.bloc.add(const RemoteSessionFpsUpdated(30));
      await fpsUpdate;
      expect(hostnameNotifications, 1);
    });

    test('closes session when requestSessionToken is denied', () async {
      fakeRepo.denyToken = true;
      final manager = getIt<FloatingSessionManager>();
      await manager.openSession(peerId: '999000111', hostname: 'PC-DENY');
      expect(manager.activeSessionCount, 0);
    });

    test('reuses preIssuedToken without calling requestSessionToken again',
        () async {
      final manager = getIt<FloatingSessionManager>();
      fakeRepo.requestTokenCalls = 0;

      final session = await manager.openSession(
        peerId: '555666777',
        hostname: 'PC-PREISSUED',
        preIssuedToken: {
          'denied': false,
          'session_id': 'pre-sess-1',
          'session_token': 'pre-jwt-1',
          'auto_auth_allowed': true,
          'endpoints': {'lan_ws': 'wss://172.16.3.28/ws/bvdkkh'},
        },
      );

      expect(fakeRepo.requestTokenCalls, 0);
      expect(manager.activeSessionCount, 1);
      expect(session.peerId, '555666777');
    });

    test('closes session when preIssuedToken is denied without extra API call',
        () async {
      final manager = getIt<FloatingSessionManager>();
      fakeRepo.requestTokenCalls = 0;

      await manager.openSession(
        peerId: '555666778',
        hostname: 'PC-PRE-DENY',
        preIssuedToken: {
          'denied': true,
          'status_code': 403,
          'message': 'Forbidden',
          'session_token': null,
        },
      );

      expect(fakeRepo.requestTokenCalls, 0);
      expect(manager.activeSessionCount, 0);
    });
  });
}
