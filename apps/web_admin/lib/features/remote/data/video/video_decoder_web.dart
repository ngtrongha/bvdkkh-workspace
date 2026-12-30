import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import '../protocol/bvdkkh_remote_protocol.dart';
import 'video_decoder_service.dart';
import 'video_frame_data.dart';

const _codecProbeStrings = <String, List<String>>{
  'h264': ['avc1.42001f', 'avc1.4d001f'],
  'h265': ['hvc1.1.6.L120.90', 'hev1.1.6.L120.90'],
  'vp9': ['vp09.00.10.08'],
  'av1': ['av01.0.08M.08'],
};

String _preferredH265String = 'hvc1.1.6.L120.90';

Future<BrowserCodecCapabilities> probeBrowserVideoCodecsImpl() async {
  try {
    if (!globalContext.has('VideoDecoder')) {
      return const BrowserCodecCapabilities();
    }
    final supported = <String>[];
    final hardware = <String>[];
    for (final entry in _codecProbeStrings.entries) {
      bool codecSupported = false;
      bool codecHw = false;
      for (final candidate in entry.value) {
        try {
          final hwCfg = web.VideoDecoderConfig(
            codec: candidate,
            optimizeForLatency: true,
            hardwareAcceleration: 'prefer-hardware',
          );
          final hwRes = await web.VideoDecoder.isConfigSupported(hwCfg).toDart;
          if (hwRes.supported == true) {
            codecSupported = true;
            codecHw = true;
            if (entry.key == 'h265') _preferredH265String = candidate;
            break;
          }
          final swCfg = web.VideoDecoderConfig(
            codec: candidate,
            optimizeForLatency: true,
          );
          final swRes = await web.VideoDecoder.isConfigSupported(swCfg).toDart;
          if (swRes.supported == true) {
            codecSupported = true;
            if (entry.key == 'h265') _preferredH265String = candidate;
            break;
          }
        } catch (_) {}
      }
      if (codecSupported) {
        supported.add(entry.key);
        if (codecHw) hardware.add(entry.key);
      }
    }
    if (!supported.contains('h264')) {
      supported.insert(0, 'h264');
    }
    return BrowserCodecCapabilities(supported: supported, hardware: hardware);
  } catch (_) {
    return const BrowserCodecCapabilities();
  }
}

class PlatformVideoDecoder implements VideoDecoderService {
  final StreamController<VideoFrameData> _frameController =
      StreamController<VideoFrameData>.broadcast();

  String _currentCodec = 'vp09.00.10.08';
  web.VideoDecoder? _decoder;
  web.HTMLCanvasElement? _offscreenCanvas;
  web.CanvasRenderingContext2D? _canvasCtx;

  int _width = 1920;
  int _height = 1080;
  bool _isConfigured = false;
  bool _initAttempted = false;
  bool _isSupported = true;

  @override
  Stream<VideoFrameData> get frameStream => _frameController.stream;

  @override
  bool get isSupported => _isSupported;

  @override
  void init({required int initialWidth, required int initialHeight}) {
    if (_initAttempted && !_isSupported) return;
    _initAttempted = true;

    _width = initialWidth > 0 ? initialWidth : 1920;
    _height = initialHeight > 0 ? initialHeight : 1080;

    try {
      final isSecure = web.window.isSecureContext;
      final hasWebCodecs = globalContext.has('VideoDecoder');
      if (!hasWebCodecs) {
        _isSupported = false;
        debugPrint(
          '[VideoDecoder] WebCodecs API (VideoDecoder) is not available (isSecureContext: $isSecure).\n'
          'To use Web Remote Desktop, please access via HTTPS or enable the insecure origin flag:\n'
          'chrome://flags/#unsafely-treat-insecure-origin-as-secure',
        );
        return;
      }

      _offscreenCanvas =
          web.document.createElement('canvas') as web.HTMLCanvasElement;
      _offscreenCanvas!.width = _width;
      _offscreenCanvas!.height = _height;
      
      // Khởi tạo Canvas với context tối ưu cho realtime (desynchronized, không alpha)
      final ctxOptions = {
        'alpha': false,
        'desynchronized': true,
        'willReadFrequently': true,
      }.jsify();
      _canvasCtx = _offscreenCanvas!.getContext('2d', ctxOptions)
          as web.CanvasRenderingContext2D?;

      final init = web.VideoDecoderInit(
        output: ((web.VideoFrame frame) {
          _handleDecodedFrame(frame);
        }).toJS,
        error: ((web.DOMException error) {
          debugPrint('WebCodecs VideoDecoder error: ${error.message}');
        }).toJS,
      );

      _decoder = web.VideoDecoder(init);
      _configureDecoder(_currentCodec);
      _isSupported = true;
    } catch (e) {
      _isSupported = false;
      debugPrint('Failed to initialize WebCodecs VideoDecoder: $e');
    }
  }

  void _configureDecoder(String codec) {
    if (_decoder == null) return;
    try {
      _currentCodec = codec;
      final config = web.VideoDecoderConfig(
        codec: codec,
        codedWidth: _width,
        codedHeight: _height,
        optimizeForLatency: true,
        hardwareAcceleration: 'prefer-hardware',
      );
      _decoder!.configure(config);
      _isConfigured = true;
    } catch (e) {
      debugPrint('WebCodecs configure error ($codec): $e');
    }
  }

  void _ensureCodec(String codec) {
    if (_decoder == null) {
      init(initialWidth: _width, initialHeight: _height);
    }
    if (_currentCodec != codec || !_isConfigured) {
      _configureDecoder(codec);
    }
  }

  void _handleDecodedFrame(web.VideoFrame frame) {
    try {
      final w = frame.displayWidth;
      final h = frame.displayHeight;

      if (_offscreenCanvas == null || _canvasCtx == null) {
        frame.close();
        return;
      }

      if (_offscreenCanvas!.width != w || _offscreenCanvas!.height != h) {
        _offscreenCanvas!.width = w;
        _offscreenCanvas!.height = h;
      }

      _canvasCtx!.drawImage(frame as web.CanvasImageSource, 0, 0);
      final imgData = _canvasCtx!.getImageData(0, 0, w, h);
      final jsData = imgData.data;
      final clamped = jsData.toDart;
      final bytes = Uint8List.view(
          clamped.buffer, clamped.offsetInBytes, clamped.lengthInBytes);

      // Immediately close VideoFrame to return GPU buffer to WebCodecs pipeline
      frame.close();

      ui.decodeImageFromPixels(
        bytes,
        w,
        h,
        ui.PixelFormat.rgba8888,
        (ui.Image uiImage) {
          _frameController.add(VideoFrameData(
            width: w,
            height: h,
            rgbaPixels: bytes,
            image: uiImage,
            timestamp: DateTime.now().microsecondsSinceEpoch,
          ));
        },
      );
    } catch (e) {
      debugPrint('Error converting decoded VideoFrame: $e');
      frame.close();
    }
  }

  @override
  void processVideoFrame(BvdkkhVideoFrame videoFrame,
      {void Function()? onFrameProcessed}) {
    switch (videoFrame.codec) {
      case BvdkkhVideoCodec.h264:
        _ensureCodec('avc1.42001f');
        break;
      case BvdkkhVideoCodec.h265:
        _ensureCodec(_preferredH265String);
        break;
      case BvdkkhVideoCodec.vp9:
        _ensureCodec('vp09.00.10.08');
        break;
      case BvdkkhVideoCodec.vp8:
        _ensureCodec('vp8');
        break;
      case BvdkkhVideoCodec.av1:
        _ensureCodec('av01.0.08M.08');
        break;
    }
    _decodeChunk(videoFrame.data, videoFrame.isKey, videoFrame.timestampUs);
    onFrameProcessed?.call();
  }

  void _decodeChunk(List<int> data, bool isKey, int pts) {
    if (!_isSupported || _decoder == null || !_isConfigured) return;

    try {
      final uint8Data = Uint8List.fromList(data);
      final chunkInit = web.EncodedVideoChunkInit(
        type: isKey ? 'key' : 'delta',
        timestamp: pts,
        data: uint8Data.toJS,
      );

      final chunk = web.EncodedVideoChunk(chunkInit);
      _decoder?.decode(chunk);
    } catch (e) {
      debugPrint('WebCodecs decode chunk error: $e');
    }
  }

  @override
  void close() {
    try {
      _decoder?.close();
    } catch (_) {}
    _decoder = null;
    _isConfigured = false;
    _frameController.close();
  }
}
