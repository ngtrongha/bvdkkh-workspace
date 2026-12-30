// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'package:flutter/services.dart';
import 'notification_permission.dart';

class NotificationPlatform {
  NotificationPlatform({NotificationPermission? permission})
      : permission = permission ??
            NotificationPermission(
              secureContext: true,
              supported: false,
              topLevel: true,
              readPermission: () => 'default',
              requestPermission: () async => 'default',
            );
  final NotificationPermission permission;
  bool enabled = false;
  bool get permitted => permission.state == NotificationPermissionState.granted;
  void refreshPermission() => permission.refresh();
  void watchVisibility(void Function() onVisible) {}
  Future<void> enable() async {
    enabled = true;
    await permission.request();
  }

  Future<void> show(String title, String body, int id) async {
    if (enabled) await SystemSound.play(SystemSoundType.alert);
  }

  void dispose() {}
}
