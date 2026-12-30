// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

class LanWebrtcTransport {
  final _pc = web.RTCPeerConnection(web.RTCConfiguration());
  late final web.RTCDataChannel _channel;
  final _opened = Completer<void>();
  final _queued = <Uint8List>[];
  final _parts = BytesBuilder(copy: false);
  int _queuedBytes = 0;
  int _messageBytes = 0;
  bool _active = false;
  bool _closed = false;
  void Function(Uint8List)? onData;
  void Function()? onClose;
  void Function(String state)? onConnectionStateChange;

  LanWebrtcTransport() {
    _channel = _pc.createDataChannel('data');
    _channel.binaryType = 'arraybuffer';
    void handleState(String state) {
      if (_closed || state.isEmpty) return;
      onConnectionStateChange?.call(state);
      if (state == 'failed' || state == 'closed') {
        close();
      }
    }
    _pc.oniceconnectionstatechange = ((web.Event _) {
      handleState(_pc.iceConnectionState);
    }).toJS;
    _pc.onconnectionstatechange = ((web.Event _) {
      handleState(_pc.connectionState);
    }).toJS;
    _channel.onopen = ((web.Event _) {
      if (!_opened.isCompleted) _opened.complete();
    }).toJS;
    _channel.onclose = ((web.Event _) {
      if (!_closed) onClose?.call();
    }).toJS;
    _channel.onmessage = ((web.MessageEvent event) {
      final value = event.data;
      if (value == null || !value.isA<JSArrayBuffer>()) {
        close();
        return;
      }
      final bytes = (value as JSArrayBuffer).toDart.asUint8List();
      if (bytes.isEmpty ||
          bytes.length > 60001 ||
          bytes[0] > 1 ||
          (bytes[0] == 1 && bytes.length == 1)) {
        close();
        return;
      }
      _messageBytes += bytes.length - 1;
      if (_messageBytes > 16 * 1024 * 1024) {
        close();
        return;
      }
      _parts.add(bytes.sublist(1));
      if (bytes[0] == 0) {
        final message = _parts.takeBytes();
        _messageBytes = 0;
        if (_active) {
          onData?.call(message);
        } else {
          _queuedBytes += message.length;
          if (_queuedBytes > 16 * 1024 * 1024 || _queued.length >= 256) {
            close();
            return;
          }
          _queued.add(message);
        }
      }
    }).toJS;
  }

  Future<String> offer() async {
    final offer = await _pc.createOffer().toDart;
    if (offer == null) throw StateError('WebRTC offer unavailable');
    await _pc
        .setLocalDescription(web.RTCLocalSessionDescriptionInit(
            type: offer.type, sdp: offer.sdp))
        .toDart;
    final end = DateTime.now().add(const Duration(seconds: 2));
    while (
        _pc.iceGatheringState != 'complete' && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final sdp = _pc.localDescription?.sdp;
    if (_closed || sdp == null) {
      throw StateError('WebRTC offer unavailable');
    }
    final filtered = sdp.split('\r\n').where((line) {
      if (!line.startsWith('a=candidate:')) return true;
      final parts = line.trim().split(RegExp(r'\s+'));
      return parts.length > 7 &&
          parts[2].toLowerCase() == 'udp' &&
          parts[7] == 'host';
    }).join('\r\n');
    if (!filtered.contains('a=candidate:')) {
      throw StateError('No LAN UDP candidate');
    }
    final endpoint = 'webrtc://${base64.encode(utf8.encode(jsonEncode({
          'type': 'offer',
          'sdp': filtered,
          'ice_policy': 'all'
        })))}';
    if (endpoint.length > 32768) throw StateError('WebRTC offer too large');
    return endpoint;
  }

  Future<void> answer(String endpoint) async {
    if (endpoint.length > 32768 || !endpoint.startsWith('webrtc://')) {
      throw FormatException('Invalid WebRTC answer');
    }
    final json = jsonDecode(utf8.decode(base64.decode(endpoint.substring(9))))
        as Map<String, dynamic>;
    if (json['type'] != 'answer' || json['sdp'] is! String) {
      throw FormatException('Invalid WebRTC answer');
    }
    final lines = (json['sdp'] as String).split('\r\n');
    final candidates =
        lines.where((line) => line.startsWith('a=candidate:')).toList();
    if (candidates.isEmpty ||
        candidates.any((line) {
          final parts = line.trim().split(RegExp(r'\s+'));
          return parts.length < 8 ||
              parts[2].toLowerCase() != 'udp' ||
              parts[7] != 'host';
        })) {
      throw FormatException('Non-LAN WebRTC candidate');
    }
    await _pc
        .setRemoteDescription(web.RTCSessionDescriptionInit(
            type: 'answer', sdp: json['sdp'] as String))
        .toDart;
    await _opened.future.timeout(const Duration(seconds: 5));
  }

  void activate() {
    if (_closed) throw StateError('WebRTC closed');
    _active = true;
    for (final data in _queued) {
      onData?.call(data);
    }
    _queued.clear();
    _queuedBytes = 0;
  }

  void send(Uint8List data) {
    if (_closed || _channel.readyState != 'open') {
      throw StateError('WebRTC closed');
    }
    for (var offset = 0; offset < data.length || offset == 0; offset += 60000) {
      final end = (offset + 60000).clamp(0, data.length);
      final frame = Uint8List(1 + end - offset);
      frame[0] = end == data.length ? 0 : 1;
      frame.setRange(1, frame.length, data, offset);
      try {
        if (_channel.bufferedAmount > 16 * 1024 * 1024) {
          throw StateError('WebRTC send buffer full');
        }
        _channel.send(frame.toJS);
      } catch (_) {
        close();
        rethrow;
      }
      if (end == data.length) break;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    onConnectionStateChange = null;
    _channel.close();
    _pc.close();
    onClose?.call();
  }
}
