// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:web/web.dart' as web;
import 'notification_permission.dart';

class NotificationPlatform {
  NotificationPlatform({NotificationPermission? permission})
      : permission = permission ??
            NotificationPermission(
              secureContext: web.window.isSecureContext,
              supported: globalContext.hasProperty('Notification'.toJS).toDart,
              topLevel: web.window.top == web.window,
              readPermission: () => web.Notification.permission,
              requestPermission: () => web.Notification.requestPermission()
                  .toDart
                  .then((value) => value.toDart),
            );

  final NotificationPermission permission;
  web.AudioContext? _audio;
  JSFunction? _visibility;
  bool enabled = false;
  bool get permitted => permission.state == NotificationPermissionState.granted;

  void refreshPermission() => permission.refresh();

  void watchVisibility(void Function() onVisible) {
    _visibility = ((web.Event event) {
      if (web.document.visibilityState == 'visible') onVisible();
    }).toJS;
    web.document.addEventListener('visibilitychange', _visibility);
  }

  Future<void> enable() async {
    // Keep the permission request in the user gesture; audio must not delay it.
    final requested = permission.request();
    Future<JSAny?>? resumed;
    try {
      _audio ??= web.AudioContext();
      resumed = _audio!.resume().toDart;
    } catch (_) {
      enabled = false;
    }
    try {
      await resumed?.timeout(const Duration(seconds: 2));
      enabled = _audio?.state == 'running';
    } catch (_) {
      enabled = false;
    }
    await requested;
  }

  Future<void> show(String title, String body, int id) async {
    final audio = _audio;
    if (enabled && audio != null && audio.state == 'running') {
      final oscillator = audio.createOscillator();
      final gain = audio.createGain();
      oscillator.frequency.value = 880;
      gain.gain.value = 0.12;
      oscillator.connect(gain);
      gain.connect(audio.destination);
      oscillator.start();
      oscillator.stop(audio.currentTime + 0.25);
    }
    refreshPermission();
    if (permitted) {
      web.Notification(
          title, web.NotificationOptions(body: body, tag: 'ticket-$id'));
    }
  }

  void dispose() {
    if (_visibility != null) {
      web.document.removeEventListener('visibilitychange', _visibility);
    }
    _audio?.close();
  }
}
