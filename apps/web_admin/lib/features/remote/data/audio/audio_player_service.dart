import 'dart:typed_data';
import '../protocol/bvdkkh_remote_protocol.dart';
import 'audio_player_stub.dart'
    if (dart.library.js_interop) 'audio_player_web.dart';

class AudioPlayerService {
  final PlatformAudioPlayer _backend = PlatformAudioPlayer();
  int _channels = 2;
  int _sampleRate = 48000;
  bool _isMuted = false;
  double _volume = 1.0;
  int _packetCount = 0;
  int _totalBytes = 0;

  bool get isMuted => _isMuted;
  double get volume => _volume;
  int get channels => _channels;
  int get sampleRate => _sampleRate;
  int get packetCount => _packetCount;
  int get totalBytes => _totalBytes;

  void init(int channels, int sampleRate) {
    _channels = channels > 0 ? channels : 2;
    _sampleRate = sampleRate > 0 ? sampleRate : 48000;
    _backend.configure(_channels, _sampleRate);
  }

  void setMuted(bool muted) {
    _isMuted = muted;
    _backend.setGain(_isMuted ? 0.0 : _volume);
  }

  void setVolume(double volume) {
    _volume = volume.clamp(0.0, 1.0);
    _backend.setGain(_isMuted ? 0.0 : _volume);
  }

  void feed(Uint8List packet) {
    if (_isMuted || _volume <= 0) return;
    _packetCount++;
    _totalBytes += packet.length;
  }

  void feedAudioFrame(BvdkkhAudioFrame frame) {
    if (frame.channels > 0 && frame.sampleRate > 0) {
      init(frame.channels, frame.sampleRate);
    }
    if (_isMuted || _volume <= 0) return;
    _packetCount++;
    _totalBytes += frame.data.length;
    if (frame.codec == BvdkkhAudioCodec.pcm16) {
      _backend.playPcm16(frame.data, _channels, _sampleRate);
    }
  }

  void dispose() {
    _backend.dispose();
    _packetCount = 0;
    _totalBytes = 0;
  }
}
