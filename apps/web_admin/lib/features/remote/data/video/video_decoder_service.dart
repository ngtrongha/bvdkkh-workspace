import 'dart:async';
import '../protocol/bvdkkh_remote_protocol.dart';
import 'video_frame_data.dart';

import 'video_decoder_stub.dart'
    if (dart.library.js_interop) 'video_decoder_web.dart' as decoder_impl;

class BrowserCodecCapabilities {
  final List<String> supported;
  final List<String> hardware;

  const BrowserCodecCapabilities({
    this.supported = const ['h264'],
    this.hardware = const [],
  });
}

Future<BrowserCodecCapabilities> probeBrowserVideoCodecs() =>
    decoder_impl.probeBrowserVideoCodecsImpl();

abstract class VideoDecoderService {
  factory VideoDecoderService() = decoder_impl.PlatformVideoDecoder;

  Stream<VideoFrameData> get frameStream;

  bool get isSupported;

  void init({required int initialWidth, required int initialHeight});

  void processVideoFrame(BvdkkhVideoFrame videoFrame,
      {void Function()? onFrameProcessed});

  void close();
}
