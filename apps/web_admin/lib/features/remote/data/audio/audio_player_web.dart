import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Web Audio API backend playing interleaved little-endian PCM16 audio frames.
class PlatformAudioPlayer {
  web.AudioContext? _ctx;
  web.GainNode? _gainNode;
  double _gain = 1.0;
  double _nextPlayTime = 0.0;
  bool _disposed = false;

  void configure(int channels, int sampleRate) {
    // Context sample rate follows browser/hardware default; AudioBuffer carries frame sampleRate.
  }

  void _ensureContext() {
    if (_disposed || _ctx != null) return;
    try {
      final ctx = web.AudioContext();
      final gainNode = ctx.createGain();
      gainNode.gain.value = _gain;
      gainNode.connect(ctx.destination);
      _ctx = ctx;
      _gainNode = gainNode;
      _nextPlayTime = 0.0;
    } catch (e) {
      debugPrint('[AudioPlayerWeb] Failed to create AudioContext: $e');
    }
  }

  void setGain(double gain) {
    _gain = gain.clamp(0.0, 1.0);
    final node = _gainNode;
    if (node != null) {
      try {
        node.gain.value = _gain;
      } catch (_) {}
    }
  }

  void playPcm16(Uint8List pcmBytes, int channels, int sampleRate) {
    if (_disposed || _gain <= 0) return;
    if (channels < 1 || sampleRate < 8000) return;
    final bytesPerFrame = channels * 2;
    final frameCount = pcmBytes.length ~/ bytesPerFrame;
    if (frameCount <= 0) return;

    _ensureContext();
    final ctx = _ctx;
    final gainNode = _gainNode;
    if (ctx == null || gainNode == null) return;

    try {
      if (ctx.state == 'suspended') {
        ctx.resume();
      }
      final buffer = ctx.createBuffer(channels, frameCount, sampleRate);
      final bd = ByteData.sublistView(pcmBytes);

      for (var ch = 0; ch < channels; ch++) {
        final channelData = Float32List(frameCount);
        for (var i = 0; i < frameCount; i++) {
          final sampleOffset = (i * channels + ch) * 2;
          channelData[i] = bd.getInt16(sampleOffset, Endian.little) / 32768.0;
        }
        buffer.copyToChannel(channelData.toJS, ch);
      }

      final now = ctx.currentTime;
      // Keep a minimal 40ms jitter cushion and prevent unbounded drift past 250ms.
      if (_nextPlayTime < now + 0.01 || _nextPlayTime > now + 0.25) {
        _nextPlayTime = now + 0.04;
      }

      final source = ctx.createBufferSource();
      source.buffer = buffer;
      source.connect(gainNode);
      source.start(_nextPlayTime);
      _nextPlayTime += buffer.duration;
    } catch (e) {
      debugPrint('[AudioPlayerWeb] PCM16 playback error: $e');
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _gainNode?.disconnect();
    } catch (_) {}
    try {
      _ctx?.close();
    } catch (_) {}
    _gainNode = null;
    _ctx = null;
    _nextPlayTime = 0.0;
  }
}
