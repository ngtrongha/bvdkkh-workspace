import 'dart:typed_data';
import 'dart:ui' as ui;

class VideoFrameData {
  static int _globalFrameCounter = 0;

  final int frameId;
  final int width;
  final int height;
  final Uint8List? rgbaPixels;
  final ui.Image? image;
  final int timestamp;

  VideoFrameData({
    required this.width,
    required this.height,
    this.rgbaPixels,
    this.image,
    required this.timestamp,
    int? frameId,
  }) : frameId = frameId ?? ++_globalFrameCounter;
}
