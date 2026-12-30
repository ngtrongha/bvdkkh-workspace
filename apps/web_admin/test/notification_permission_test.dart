// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/notification_platform.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/notification_permission.dart';

void main() {
  test('web platform reads existing browser permission without requesting it',
      () {
    final platform = NotificationPlatform();
    addTearDown(platform.dispose);
    expect(platform.permission.secureContext, isTrue);
    expect(platform.permission.supported, isTrue);
    expect(
        platform.permission.state,
        isIn([
          NotificationPermissionState.prompt,
          NotificationPermissionState.granted,
          NotificationPermissionState.denied,
          NotificationPermissionState.embedded,
        ]));
    final before = platform.permission.state;
    platform.refreshPermission();
    expect(platform.permission.state, before);
  }, testOn: 'browser');

  test('insecure, unsupported and embedded pages never request permission',
      () async {
    for (final flags in [
      (false, true, true),
      (true, false, true),
      (true, true, false)
    ]) {
      var calls = 0;
      final permission = NotificationPermission(
        secureContext: flags.$1,
        supported: flags.$2,
        topLevel: flags.$3,
        readPermission: () => 'default',
        requestPermission: () async {
          calls++;
          return 'granted';
        },
      );
      expect(permission.needsGuidance, isTrue);
      await permission.request();
      expect(calls, 0);
      expect(permission.guidance, isNotEmpty);
    }
  });

  test('saved granted permission is restored without another prompt', () async {
    var calls = 0;
    final permission = NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => 'granted',
      requestPermission: () async {
        calls++;
        return 'granted';
      },
    );
    expect(permission.state, NotificationPermissionState.granted);
    await permission.request();
    expect(calls, 0);
  });

  test('denied permission guides user and refreshes after site settings change',
      () async {
    var current = 'denied';
    var calls = 0;
    final permission = NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => current,
      requestPermission: () async {
        calls++;
        return 'granted';
      },
    );
    await permission.request();
    expect(calls, 0);
    expect(permission.state, NotificationPermissionState.denied);
    expect(permission.guidance, contains('Cài đặt trang web'));
    current = 'granted';
    permission.refresh();
    expect(permission.state, NotificationPermissionState.granted);
    current = 'denied';
    permission.refresh();
    expect(permission.state, NotificationPermissionState.denied);
  });

  test('requests inside click immediately and prevents duplicate requests',
      () async {
    var calls = 0;
    final result = Completer<String>();
    final permission = NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => 'default',
      requestPermission: () {
        calls++;
        return result.future;
      },
    );
    final pending = permission.request();
    expect(calls, 1,
        reason: 'No asynchronous work may precede the browser request');
    await permission.request();
    expect(calls, 1);
    result.complete('granted');
    await pending;
    expect(permission.state, NotificationPermissionState.granted);
  });

  test('dismissed prompt is distinct from denied and can be retried', () async {
    var current = 'default';
    var answer = 'default';
    final permission = NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => current,
      requestPermission: () async {
        current = answer;
        return answer;
      },
    );
    await permission.request();
    expect(permission.state, NotificationPermissionState.dismissed);
    permission.refresh();
    expect(permission.state, NotificationPermissionState.dismissed);
    answer = 'granted';
    await permission.request();
    expect(permission.state, NotificationPermissionState.granted);
  });

  test('request errors remain actionable and allow a later retry', () async {
    var fail = true;
    final permission = NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => 'default',
      requestPermission: () async {
        if (fail) throw StateError('browser restriction');
        return 'granted';
      },
    );
    await permission.request();
    expect(permission.state, NotificationPermissionState.failed);
    expect(permission.needsGuidance, isTrue);
    fail = false;
    await permission.request();
    expect(permission.state, NotificationPermissionState.granted);
  });
}
