// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' as services;
import '../protocol/bvdkkh_remote_protocol.dart';
import '../../presentation/widgets/web_input_helper.dart';

class RemoteFileClipboardEvent {
  final String fullPath;
  final String filename;

  const RemoteFileClipboardEvent(
      {required this.fullPath, required this.filename});
}

class ClipboardService {
  static const _maxClipboardBytes = 8 * 1024 * 1024;
  static final _decoder = ZstdDecoder(maxWindowSize: _maxClipboardBytes);
  final StreamController<String> _textController =
      StreamController<String>.broadcast();
  final StreamController<RemoteFileClipboardEvent> _fileClipboardController =
      StreamController<RemoteFileClipboardEvent>.broadcast();

  String _lastReceivedText = '';
  String _lastSentText = '';

  Stream<String> get textStream => _textController.stream;
  Stream<RemoteFileClipboardEvent> get fileClipboardStream =>
      _fileClipboardController.stream;

  /// Handles an incoming Clipboard message from remote machine.
  Future<void> handleRemoteClipboard(BvdkkhClipboardMsg proto) async {
    try {
      if (proto.content.length > _maxClipboardBytes) return;
      final bytes = proto.compress
          ? _decoder.decodeBytes(proto.content,
              maxOutputSize: _maxClipboardBytes, throwOnError: true)
          : proto.content;
      final text = utf8.decode(bytes);
      if (text.isNotEmpty &&
          text != _lastReceivedText &&
          text != _lastSentText) {
        _lastReceivedText = text;
        _textController.add(text);

        // Check if text resembles a Windows or Unix remote file path
        if (_isPotentialFilePath(text)) {
          final filename = _extractFilename(text);
          if (filename.isNotEmpty) {
            _fileClipboardController.add(RemoteFileClipboardEvent(
              fullPath: text,
              filename: filename,
            ));
          }
        }

        if (kIsWeb) {
          if (!await writeWebClipboardText(text) && _lastReceivedText == text) {
            _lastReceivedText = '';
          }
        } else {
          await services.Clipboard.setData(services.ClipboardData(text: text));
        }
      }
    } catch (_) {}
  }

  bool _isPotentialFilePath(String text) {
    // e.g. C:\path\file.ext or D:\file.txt or /home/user/file.ext
    if (text.contains('\n') || text.length > 300) return false;
    final isWinPath = RegExp(r'^[a-zA-Z]:\\[^\0<>:"/\\|?*]+$').hasMatch(text);
    final isUnixPath =
        text.startsWith('/') && text.contains('.') && !text.contains('://');
    return isWinPath || isUnixPath;
  }

  String _extractFilename(String path) {
    final separator = path.contains('/') ? '/' : r'\';
    final parts = path.split(separator);
    return parts.isNotEmpty ? parts.last : '';
  }

  /// Creates a Clipboard message from local text to send to remote machine.
  BvdkkhClipboardMsg createClipboardMessage(String text) {
    _lastSentText = text;
    final bytes = Uint8List.fromList(utf8.encode(text));
    return BvdkkhClipboardMsg(
      content: bytes,
      compress: false,
      format: 0,
    );
  }

  void dispose() {
    _textController.close();
    _fileClipboardController.close();
  }
}
