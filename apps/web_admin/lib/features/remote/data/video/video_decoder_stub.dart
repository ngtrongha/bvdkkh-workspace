import 'dart:async';
import '../protocol/bvdkkh_remote_protocol.dart';
import 'video_decoder_service.dart';
import 'video_frame_data.dart';

Future<BrowserCodecCapabilities> probeBrowserVideoCodecsImpl() async =>
    const BrowserCodecCapabilities();

class PlatformVideoDecoder implements VideoDecoderService {
  final StreamController<VideoFrameData> _frameController =
      StreamController<VideoFrameData>.broadcast();

  @override
  Stream<VideoFrameData> get frameStream => _frameController.stream;

  @override
  bool get isSupported => true;

  @override
  void init({required int initialWidth, required int initialHeight}) {}

  @override
  void processVideoFrame(BvdkkhVideoFrame videoFrame,
      {void Function()? onFrameProcessed}) {
    onFrameProcessed?.call();
  }

  @override
  void close() {
    _frameController.close();
  }
}
