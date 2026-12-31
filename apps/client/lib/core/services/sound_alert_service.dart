import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../features/settings/providers/settings_providers.dart';
import 'client_log_service.dart';
import 'desktop_system_service.dart';

/// Plays bundled hospital WAV sound effects and incoming call ringtones.
/// Uses Win32 `PlaySoundW` via [DesktopSystemService] on Windows desktop so
/// ringtones sound reliably even while the window is hidden in the system tray.
class SoundAlertService {
  SoundAlertService({DesktopSystemService? desktopSystem})
    : _desktopSystem = desktopSystem;

  final DesktopSystemService? _desktopSystem;
  AudioPlayer? _fxPlayer;
  AudioPlayer? _ringPlayer;
  bool _nativeRingtoneActive = false;
  Timer? _urgentRepeatTimer;
  int _urgentRepeatCount = 0;

  static bool isWithinQuietHours(AppSettings settings, [DateTime? now]) {
    if (!settings.quietHoursEnabled) return false;
    final hour = (now ?? DateTime.now()).hour;
    final start = settings.quietStartHour;
    final end = settings.quietEndHour;
    if (start == end) return false;
    if (start < end) {
      return hour >= start && hour < end;
    }
    return hour >= start || hour < end;
  }

  AudioPlayer? _ensureFxPlayer() {
    try {
      return _fxPlayer ??= AudioPlayer();
    } catch (_) {
      return null;
    }
  }

  Future<void> playMessageChime(AppSettings settings) async {
    if (!settings.messageSoundEnabled) return;
    if (isWithinQuietHours(settings)) return;
    await _playAssetOnce('sounds/message_chime.wav', volume: 0.7);
  }

  Future<void> playUrgentAlert(AppSettings settings) async {
    if (isWithinQuietHours(settings) && !settings.urgentBypassMute) return;
    stopUrgentRepeat();
    await _playAssetOnce('sounds/urgent_alert.wav', volume: 0.9);
    if (settings.urgentRepeatAlert) {
      _urgentRepeatCount = 0;
      _urgentRepeatTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
        _urgentRepeatCount++;
        if (_urgentRepeatCount > 4) {
          timer.cancel();
          _urgentRepeatTimer = null;
          return;
        }
        _playAssetOnce('sounds/urgent_alert.wav', volume: 0.85);
      });
    }
  }

  void stopUrgentRepeat() {
    _urgentRepeatTimer?.cancel();
    _urgentRepeatTimer = null;
    _urgentRepeatCount = 0;
  }

  Future<void> startCallRingtone(AppSettings settings) async {
    if (!settings.callRingtoneEnabled) return;
    await stopCallRingtone();

    final useNativeWindows =
        _desktopSystem != null &&
        !kIsWeb &&
        Platform.isWindows &&
        !Platform.environment.containsKey('FLUTTER_TEST');
    if (useNativeWindows) {
      try {
        final started = await _desktopSystem.startNativeRingtone();
        if (started) {
          _nativeRingtoneActive = true;
          return;
        }
      } catch (err) {
        ClientLogService.instance.warn(
          'sound',
          'Native ringtone start failed, falling back to audioplayers',
          error: err,
        );
      }
    }

    try {
      final player = AudioPlayer();
      _ringPlayer = player;
      await player.setReleaseMode(ReleaseMode.loop);
      await player.setVolume(0.85);
      await player.play(AssetSource('sounds/call_ringtone.wav'));
    } catch (err) {
      ClientLogService.instance.warn(
        'sound',
        'startCallRingtone failed',
        error: err,
      );
    }
  }

  Future<void> stopCallRingtone() async {
    if (_nativeRingtoneActive || _desktopSystem != null) {
      _nativeRingtoneActive = false;
      try {
        await _desktopSystem?.stopNativeRingtone();
      } catch (_) {}
    }
    final player = _ringPlayer;
    _ringPlayer = null;
    if (player == null) return;
    try {
      await player.stop().timeout(const Duration(milliseconds: 500));
    } catch (_) {}
    try {
      await player.release().timeout(const Duration(milliseconds: 500));
    } catch (_) {}
    try {
      await player.dispose().timeout(const Duration(milliseconds: 500));
    } catch (_) {}
  }

  /// Releases and recreates underlying Media Foundation audio players so
  /// Windows Core Audio never holds stale playback handles after a call.
  Future<void> resetPlayers() async {
    stopUrgentRepeat();
    await stopCallRingtone();
    final fx = _fxPlayer;
    _fxPlayer = null;
    if (fx != null) {
      try {
        await fx.stop();
      } catch (_) {}
      try {
        await fx.release();
      } catch (_) {}
      try {
        await fx.dispose();
      } catch (_) {}
    }
  }

  Future<void> _playAssetOnce(String assetPath, {double volume = 0.8}) async {
    try {
      final player = _ensureFxPlayer();
      if (player == null) return;
      await player.stop();
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setVolume(volume);
      await player.play(AssetSource(assetPath));
    } catch (err) {
      ClientLogService.instance.warn(
        'sound',
        'Failed playing asset $assetPath',
        error: err,
      );
    }
  }

  Future<void> dispose() async {
    stopUrgentRepeat();
    await stopCallRingtone();
    try {
      await _fxPlayer?.dispose();
    } catch (_) {}
  }
}

final soundAlertServiceProvider = Provider<SoundAlertService>((ref) {
  final service = SoundAlertService(
    desktopSystem: ref.watch(desktopSystemServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
