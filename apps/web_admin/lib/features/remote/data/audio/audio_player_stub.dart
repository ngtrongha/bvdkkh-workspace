import 'dart:typed_data';

/// Stub platform audio backend for non-web targets and VM tests.
class PlatformAudioPlayer {
  void configure(int channels, int sampleRate) {}

  void setGain(double gain) {}

  void playPcm16(Uint8List pcmBytes, int channels, int sampleRate) {}

  void dispose() {}
}
