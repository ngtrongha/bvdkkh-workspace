import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../crypto/bvdkkh_session_crypto.dart';
import '../models/connection_models.dart';
import '../protocol/bvdkkh_remote_protocol.dart';
import '../transport/lan_webrtc_stub.dart'
    if (dart.library.js_interop) '../transport/lan_webrtc_web.dart';
import '../transport/websocket_transport.dart';
import '../video/video_decoder_service.dart';
import 'key_mapper.dart';

enum ConnectionStatus {
  idle,
  connectingRendezvous,
  connectingRelay,
  handshaking,
  authenticating,
  passwordRequired,
  connected,
  reconnecting,
  disconnected,
  error,
}

class RemoteEvent {
  final String type;
  final dynamic data;
  const RemoteEvent(this.type, [this.data]);
}

/// Clean-room BVDKKH-Remote Web/Desktop connection using `BvdkkhFrame` over
/// `/ws/bvdkkh/signal` + `/ws/bvdkkh/relay`, X25519 + ChaCha20-Poly1305 E2EE,
/// and optional LAN WebRTC P2P signaling.
class BvdkkhRemoteConnection {
  final ConnectionConfig config;
  final void Function(BvdkkhFrame frame)? _onFrameSent;

  WebSocketTransport? _wsSignal;
  WebSocketTransport? _wsRelay;
  LanWebrtcTransport? _lanRtc;
  Timer? _rtcFallbackTimer;
  bool _rtcConnected = false;
  bool _isDisposed = false;
  Timer? _heartbeatTimer;

  String? _activeSessionId;
  bool? _serverAutoAuthAllowed;
  BvdkkhEphemeralKeyPair? _ephemeralKeyPair;
  BvdkkhSessionCipher? _cipher;

  static const Duration kLanWebrtcFallbackCooldown = Duration(minutes: 10);
  static final Map<String, DateTime> _lanWebrtcFallbackUntil = {};

  static bool isLanWebrtcInCooldown(String peerId, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final until = _lanWebrtcFallbackUntil[peerId];
    if (until == null) return false;
    if (!current.isBefore(until)) {
      _lanWebrtcFallbackUntil.remove(peerId);
      return false;
    }
    return true;
  }

  static void markLanWebrtcFallback(
    String peerId, {
    DateTime? now,
    Duration cooldown = kLanWebrtcFallbackCooldown,
  }) {
    final current = now ?? DateTime.now();
    _lanWebrtcFallbackUntil.removeWhere((_, until) => !current.isBefore(until));
    _lanWebrtcFallbackUntil[peerId] = current.add(cooldown);
  }

  static void clearLanWebrtcFallback([String? peerId]) {
    if (peerId == null) {
      _lanWebrtcFallbackUntil.clear();
    } else {
      _lanWebrtcFallbackUntil.remove(peerId);
    }
  }

  ConnectionStatus _status = ConnectionStatus.idle;
  String? _errorMessage;
  PeerInfoModel? _peerInfo;
  int _lastPingRtt = 0;
  String? _authenticatedPassword;
  List<String> _viewerCodecs = const ['h264'];
  List<String> _viewerHwCodecs = const [];
  String? _activeCodec;
  bool _codecHardwareAccelerated = false;
  String? _autoPreset;

  final StreamController<ConnectionStatus> _statusController =
      StreamController<ConnectionStatus>.broadcast();
  final StreamController<BvdkkhVideoFrame> _videoFrameController =
      StreamController<BvdkkhVideoFrame>.broadcast();
  final StreamController<BvdkkhAudioFrame> _audioFrameController =
      StreamController<BvdkkhAudioFrame>.broadcast();
  final StreamController<BvdkkhFileResponse> _fileResponseController =
      StreamController<BvdkkhFileResponse>.broadcast();
  final StreamController<RemoteEvent> _eventController =
      StreamController<RemoteEvent>.broadcast();

  final Map<String, dynamic> _options = {
    'show-remote-cursor': true,
    'disable-audio': false,
    'disable-clipboard': false,
    'lock-after-session-end': false,
    'privacy-mode': false,
    'block-input': false,
  };

  BvdkkhRemoteConnection(
    this.config, {
    Map<String, dynamic>? initialOptions,
    void Function(BvdkkhFrame frame)? onFrameSent,
  }) : _onFrameSent = onFrameSent {
    if (initialOptions != null) {
      _options.addAll(initialOptions);
    }
  }

  ConnectionStatus get status => _status;
  String? get errorMessage => _errorMessage;
  PeerInfoModel? get peerInfo => _peerInfo;
  bool get isSecure => _status == ConnectionStatus.connected && _cipher != null;
  int get lastPingRtt => _lastPingRtt;
  String? get authenticatedPassword => _authenticatedPassword;
  String? get activeSessionId => _activeSessionId;
  bool get hasSessionCipher => _cipher != null;
  List<String> get viewerCodecs => List.unmodifiable(_viewerCodecs);
  String? get activeCodec => _activeCodec;
  bool get codecHardwareAccelerated => _codecHardwareAccelerated;
  String? get autoPreset => _autoPreset;
  Map<String, dynamic> get options => Map.unmodifiable(_options);

  Stream<ConnectionStatus> get statusStream => _statusController.stream;
  Stream<BvdkkhVideoFrame> get videoFrameStream => _videoFrameController.stream;
  Stream<BvdkkhAudioFrame> get audioFrameStream => _audioFrameController.stream;
  Stream<BvdkkhFileResponse> get fileResponseStream =>
      _fileResponseController.stream;
  Stream<RemoteEvent> get eventStream => _eventController.stream;

  @visibleForTesting
  void handleIncomingFrameForTest(BvdkkhFrame frame) => _handleFrame(frame);

  void _setStatus(ConnectionStatus next, [String? error]) {
    if (_isDisposed) return;
    _status = next;
    _errorMessage = error;
    if (next == ConnectionStatus.connected) {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        sendPing();
      });
    } else if (next == ConnectionStatus.disconnected ||
        next == ConnectionStatus.error ||
        next == ConnectionStatus.passwordRequired) {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
    }
    if (!_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  void _resetCryptoState() {
    _cipher = null;
    _ephemeralKeyPair = null;
  }

  void _closeLanRtc() {
    _rtcFallbackTimer?.cancel();
    _rtcFallbackTimer = null;
    _rtcConnected = false;
    _lanRtc?.close();
    _lanRtc = null;
  }

  Future<void> start() async {
    if (_isDisposed) return;
    _resetCryptoState();
    _closeLanRtc();
    _serverAutoAuthAllowed = null;
    _setStatus(ConnectionStatus.connectingRendezvous);

    // Probe browser WebCodecs support before relay_bound arrives so
    // submitPassword() stays synchronous while advertising H.265/VP9/AV1.
    unawaited(probeBrowserVideoCodecs().then((caps) {
      if (!_isDisposed) {
        _viewerCodecs = caps.supported;
        _viewerHwCodecs = caps.hardware;
        _eventController.add(RemoteEvent('viewer_codecs', caps.supported));
      }
    }));

    try {
      final signalUri = resolveSignalWsUrl();
      _wsSignal = WebSocketTransport(signalUri, isRendezvous: true);
      _wsSignal!.frameStream.listen(_handleFrame);
      await _wsSignal!.open();

      _activeSessionId =
          (config.sessionId != null && config.sessionId!.isNotEmpty)
              ? config.sessionId!
              : '${config.peerId}-${DateTime.now().millisecondsSinceEpoch}';

      _setStatus(ConnectionStatus.handshaking);
      final openFrame = BvdkkhFrame.json(BvdkkhChannel.signaling, {
        'type': 'session_open',
        'session_id': _activeSessionId,
        'target_device_code': config.peerId,
        'session_token': config.sessionToken ?? config.token ?? '',
        'mode': config.isFileTransfer ? 'file_transfer' : 'desktop',
      });
      _onFrameSent?.call(openFrame);
      _wsSignal!.sendFrame(openFrame);
    } catch (e) {
      _setStatus(ConnectionStatus.error, e.toString());
    }
  }

  String resolveSignalWsUrl() {
    String? candidate;
    if (config.relayWsUrl != null && config.relayWsUrl!.isNotEmpty) {
      candidate = config.relayWsUrl!.trim();
    } else {
      final host = config.rendezvousServer.trim();
      if (host.startsWith('ws://') || host.startsWith('wss://')) {
        candidate = host;
      } else {
        final hasPort = host.contains(':') && !host.startsWith('[');
        final hostWithPort = hasPort ? host : '$host:21114';
        return 'ws://$hostWithPort/ws/bvdkkh/signal';
      }
    }
    if (candidate.endsWith('/ws/bvdkkh/relay')) {
      return candidate.replaceFirst('/ws/bvdkkh/relay', '/ws/bvdkkh/signal');
    }
    if (candidate.endsWith('/ws/bvdkkh')) {
      return '$candidate/signal';
    }
    if (candidate.endsWith('/ws/bvdkkh/')) {
      return '${candidate}signal';
    }
    return candidate;
  }

  String resolveRelayWsUrl() {
    final relay = config.relayServer?.trim() ?? '';
    if ((relay.startsWith('ws://') || relay.startsWith('wss://')) &&
        relay.contains('/ws/bvdkkh/relay')) {
      return relay;
    }
    return resolveSignalWsUrl()
        .replaceFirst('/ws/bvdkkh/signal', '/ws/bvdkkh/relay');
  }

  @visibleForTesting
  static bool shouldRejectUnencryptedFrame({
    required bool hasCipher,
    required bool isEncrypted,
    required BvdkkhChannel channel,
  }) =>
      hasCipher && !isEncrypted && channel != BvdkkhChannel.signaling;

  @visibleForTesting
  static bool shouldDropPreCipherFrame({
    required bool hasCipher,
    required bool isEncrypted,
    required BvdkkhChannel channel,
  }) =>
      !hasCipher &&
      !isEncrypted &&
      channel != BvdkkhChannel.signaling &&
      channel != BvdkkhChannel.control;

  void _handleFrame(BvdkkhFrame frame) {
    if (_isDisposed) return;

    Uint8List payload = frame.payload;
    final isEncrypted =
        (frame.flags & BvdkkhProtocolConstants.flagEncrypted) != 0;
    if (shouldRejectUnencryptedFrame(
        hasCipher: _cipher != null,
        isEncrypted: isEncrypted,
        channel: frame.channel)) {
      _resetCryptoState();
      _closeLanRtc();
      _wsRelay?.close();
      _wsSignal?.close();
      _setStatus(ConnectionStatus.error,
          'Phiên bị ngắt: nhận dữ liệu chưa mã hóa sau khi thiết lập E2EE');
      return;
    }
    if (shouldDropPreCipherFrame(
        hasCipher: _cipher != null,
        isEncrypted: isEncrypted,
        channel: frame.channel)) {
      return;
    }
    if (isEncrypted) {
      final cipher = _cipher;
      if (cipher == null) {
        _setStatus(ConnectionStatus.error,
            'Received encrypted frame before E2EE handshake');
        return;
      }
      try {
        payload =
            cipher.decrypt(payload, Uint8List.fromList([frame.channel.code]));
      } catch (e) {
        _setStatus(ConnectionStatus.error, 'E2EE decrypt failed: $e');
        return;
      }
    }

    final plainFrame = isEncrypted
        ? BvdkkhFrame(
            channel: frame.channel,
            flags: frame.flags,
            payload: payload,
          )
        : frame;

    switch (plainFrame.channel) {
      case BvdkkhChannel.signaling:
        _handleSignaling(plainFrame.parseJson());
        break;
      case BvdkkhChannel.video:
        if (!_videoFrameController.isClosed) {
          try {
            _videoFrameController
                .add(BvdkkhVideoFrame.decodePayload(plainFrame.payload));
          } catch (_) {}
        }
        break;
      case BvdkkhChannel.audio:
        if (!_audioFrameController.isClosed) {
          try {
            _audioFrameController
                .add(BvdkkhAudioFrame.decodePayload(plainFrame.payload));
          } catch (_) {}
        }
        break;
      case BvdkkhChannel.control:
        _handleControl(plainFrame.parseJson());
        break;
      case BvdkkhChannel.clipboard:
        _eventController.add(RemoteEvent(
            'clipboard', BvdkkhClipboardMsg.fromJson(plainFrame.parseJson())));
        break;
      case BvdkkhChannel.chat:
        final j = plainFrame.parseJson();
        _eventController.add(RemoteEvent('chat', j['text'] as String? ?? ''));
        break;
      case BvdkkhChannel.whiteboard:
        _eventController.add(RemoteEvent('whiteboard_stroke',
            BvdkkhWhiteboardStroke.fromJson(plainFrame.parseJson())));
        break;
      case BvdkkhChannel.fileTransfer:
        _handleFileFrame(plainFrame);
        break;
      case BvdkkhChannel.ping:
        _handlePing(plainFrame.payload);
        break;
      case BvdkkhChannel.input:
        break;
    }
  }

  void _handlePing(Uint8List payload) {
    try {
      final ping = BvdkkhPingPayload.decode(payload);
      if (!ping.isPong) {
        _sendActiveFrame(BvdkkhFrame(
          channel: BvdkkhChannel.ping,
          payload: BvdkkhPingPayload(
            timestampMs: ping.timestampMs,
            isPong: true,
          ).encode(),
        ));
      } else {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rtt = (nowMs - ping.timestampMs).clamp(0, 60000);
        _lastPingRtt = rtt;
        _eventController.add(RemoteEvent('ping_rtt', rtt));
      }
    } catch (_) {}
  }

  void _handleSignaling(Map<String, dynamic> msg) {
    final type = msg['type'] as String? ?? '';
    if (type == 'session_ready') {
      _activeSessionId = msg['session_id']?.toString() ?? _activeSessionId;
      if (msg['auto_auth_allowed'] is bool) {
        _serverAutoAuthAllowed = msg['auto_auth_allowed'] as bool;
      }

      final hostLanIps = msg['host_lan_ips'];
      if (hostLanIps is List &&
          hostLanIps.isNotEmpty &&
          !isLanWebrtcInCooldown(config.peerId)) {
        // Optional LAN WebRTC signaling — fire-and-forget so relay connects immediately.
        unawaited(_tryLanWebrtcOffer());
      }

      _setStatus(ConnectionStatus.connectingRelay);
      final relayUri = resolveRelayWsUrl();
      _wsRelay = WebSocketTransport(relayUri, isRendezvous: false);
      _wsRelay!.frameStream.listen(_handleFrame);
      _wsRelay!.open().then((_) {
        _setStatus(ConnectionStatus.authenticating);
        final bindFrame = BvdkkhFrame.json(BvdkkhChannel.signaling, {
          'type': 'relay_bind',
          'session_id': _activeSessionId ?? '',
          'relay_token': msg['relay_token'] ?? '',
          'role': 'viewer',
        });
        _onFrameSent?.call(bindFrame);
        _wsRelay!.sendFrame(bindFrame);
      }).catchError((Object err) {
        _setStatus(ConnectionStatus.error, err.toString());
      });
    } else if (type == 'relay_bound') {
      final hasStored =
          config.storedPassword != null && config.storedPassword!.isNotEmpty;
      final allowAuto =
          (_serverAutoAuthAllowed ?? config.autoAuthAllowed ?? false) &&
              !hasStored;
      if (hasStored) {
        submitPassword(config.storedPassword!, autoAuth: false);
      } else if (allowAuto) {
        submitPassword('', autoAuth: true);
      } else {
        _setStatus(ConnectionStatus.passwordRequired);
      }
    } else if (type == 'session_reject') {
      final code = msg['code'] as String? ?? '';
      if (code == 'webrtc_unsupported') {
        markLanWebrtcFallback(config.peerId);
        _closeLanRtc();
        return;
      }
      _resetCryptoState();
      _closeLanRtc();
      final reason = msg['message'] as String? ??
          (code.isNotEmpty ? code : 'Session rejected');
      _setStatus(ConnectionStatus.error, reason);
    } else if (type == 'session_close') {
      _resetCryptoState();
      _closeLanRtc();
      _setStatus(ConnectionStatus.disconnected, msg['reason'] as String?);
    } else if (type == 'webrtc_answer') {
      final sdp = msg['sdp'] as String?;
      if (sdp != null && sdp.isNotEmpty && _lanRtc != null) {
        final endpoint = 'webrtc://${base64Encode(utf8.encode(jsonEncode({
              'type': 'answer',
              'sdp': sdp,
            })))}';
        _lanRtc!.answer(endpoint).then((_) {
          _rtcFallbackTimer?.cancel();
          _rtcFallbackTimer = null;
          _rtcConnected = true;
        }).catchError((Object _) {
          markLanWebrtcFallback(config.peerId);
          _closeLanRtc();
        });
      }
    } else if (type == 'webrtc_ice_candidate') {
      // Trickle ICE hook: LanWebrtcTransport uses gathered host candidates in SDP.
    } else if (type == 'error') {
      _setStatus(ConnectionStatus.error,
          msg['message'] as String? ?? 'Signaling error');
    }
  }

  Future<void> _tryLanWebrtcOffer() async {
    if (_isDisposed || _wsSignal?.isOpen != true || _activeSessionId == null) {
      return;
    }
    try {
      final rtc = LanWebrtcTransport();
      rtc.onConnectionStateChange = (state) {
        if (state == 'failed' || state == 'closed') {
          markLanWebrtcFallback(config.peerId);
          _closeLanRtc();
        }
      };
      _lanRtc = rtc;
      final endpoint = await rtc.offer();
      if (_isDisposed || !endpoint.startsWith('webrtc://')) {
        _closeLanRtc();
        return;
      }
      final offerJson =
          jsonDecode(utf8.decode(base64Decode(endpoint.substring(9))))
              as Map<String, dynamic>;
      final sdp = offerJson['sdp'] as String?;
      if (sdp == null || sdp.isEmpty || _wsSignal?.isOpen != true) {
        _closeLanRtc();
        return;
      }
      final offerFrame = BvdkkhFrame.json(BvdkkhChannel.signaling, {
        'type': 'webrtc_offer',
        'session_id': _activeSessionId,
        'sdp': sdp,
      });
      _onFrameSent?.call(offerFrame);
      _wsSignal!.sendFrame(offerFrame);

      _rtcFallbackTimer?.cancel();
      _rtcFallbackTimer = Timer(const Duration(seconds: 5), () {
        if (!_rtcConnected && !_isDisposed) {
          markLanWebrtcFallback(config.peerId);
          _closeLanRtc();
        }
      });
    } catch (_) {
      markLanWebrtcFallback(config.peerId);
      _closeLanRtc();
    }
  }

  void _handleControl(Map<String, dynamic> msg) {
    final type = msg['type'] as String? ?? '';
    if (type == 'auth_result') {
      final success = msg['success'] as bool? ?? false;
      if (success) {
        final rawHostKey = msg['ephemeral_public_key'];
        if (rawHostKey is! List ||
            rawHostKey.length != 32 ||
            _ephemeralKeyPair == null) {
          _resetCryptoState();
          _setStatus(ConnectionStatus.error,
              'Handshake failed: missing host ephemeral public key');
          return;
        }
        try {
          final hostPub = Uint8List.fromList(
            rawHostKey.map((e) => (e as num).toInt()).toList(),
          );
          _cipher = _ephemeralKeyPair!.deriveSessionCipher(
            hostPub,
            isInitiator: true,
          );
          _ephemeralKeyPair = null;
        } catch (e) {
          _resetCryptoState();
          _setStatus(ConnectionStatus.error, 'E2EE key derivation failed: $e');
          return;
        }

        if (msg['peer_info'] is Map<String, dynamic>) {
          _peerInfo =
              PeerInfoModel.fromJson(msg['peer_info'] as Map<String, dynamic>);
          _activeCodec = _peerInfo?.activeCodec ?? _activeCodec;
          _autoPreset = _peerInfo?.recommendedPreset ?? _autoPreset;
          _eventController.add(RemoteEvent('peer_info', _peerInfo));
        }
        _setStatus(ConnectionStatus.connected);
      } else {
        _cipher = null;
        _setStatus(ConnectionStatus.passwordRequired,
            msg['error'] as String? ?? 'Authentication failed');
      }
    } else if (type == 'back_notification') {
      final normalized = <String, dynamic>{};
      final rawBlock = msg['block_input_state'];
      if (rawBlock is bool) {
        _options['block-input'] = rawBlock;
        normalized['block_input_state'] =
            rawBlock ? 'blk_on_succeeded' : 'blk_off_succeeded';
      } else if (rawBlock is String) {
        normalized['block_input_state'] = rawBlock;
      }
      final rawPrivacy = msg['privacy_mode_state'];
      if (rawPrivacy is bool) {
        _options['privacy-mode'] = rawPrivacy;
        normalized['privacy_mode_state'] =
            rawPrivacy ? 'prv_on_succeeded' : 'prv_off_succeeded';
      } else if (rawPrivacy is String) {
        normalized['privacy_mode_state'] = rawPrivacy;
      }
      if (msg['details'] != null) {
        normalized['details'] = msg['details'].toString();
      }
      if (normalized.isNotEmpty) {
        _eventController.add(RemoteEvent('back_notification', normalized));
      }
      if (msg['uac_active'] != null) {
        _eventController.add(RemoteEvent('uac', msg['uac_active'] == true));
      }
      if (msg['foreground_elevated'] != null) {
        _eventController.add(RemoteEvent(
            'foreground_window_elevated', msg['foreground_elevated'] == true));
      }
    } else if (type == 'codec_status') {
      _activeCodec = msg['active_codec']?.toString();
      _codecHardwareAccelerated = msg['hardware_accelerated'] == true;
      _autoPreset = msg['auto_preset']?.toString() ?? _autoPreset;
      _eventController.add(RemoteEvent('codec_status', {
        'active_codec': _activeCodec ?? 'h264',
        'hardware_accelerated': _codecHardwareAccelerated,
        'auto_preset': _autoPreset ?? 'balanced',
      }));
    } else if (type == 'elevation_response') {
      _eventController.add(
          RemoteEvent('elevation_response', msg['status']?.toString() ?? ''));
    } else if (type == 'chat_message') {
      _eventController.add(RemoteEvent('chat', msg['text'] as String? ?? ''));
    } else if (type == 'clipboard_sync') {
      _eventController
          .add(RemoteEvent('clipboard', BvdkkhClipboardMsg.fromJson(msg)));
    } else if (type == 'whiteboard_stroke') {
      _eventController.add(RemoteEvent(
          'whiteboard_stroke', BvdkkhWhiteboardStroke.fromJson(msg)));
    }
  }

  void _handleFileFrame(BvdkkhFrame frame) {
    final payload = frame.payload;
    if (payload.isEmpty) return;

    if (payload[0] == 0x7B) {
      // UTF-8 JSON FileControlMsg
      final json = frame.parseJson();
      final kind = json['type'] as String? ?? '';
      if (kind == 'dir_list') {
        _fileResponseController.add(BvdkkhFileResponse(
          dir: BvdkkhFileDirectory.fromJson(json),
        ));
      } else if (kind == 'action_ok') {
        final reqId = ((json['request_id'] ?? json['id']) as num?)?.toInt() ?? 0;
        _fileResponseController.add(BvdkkhFileResponse(
          actionOkRequestId: reqId,
        ));
      } else if (kind == 'transfer_done' || kind == 'done') {
        final transferId =
            ((json['transfer_id'] ?? json['id']) as num?)?.toInt() ?? 0;
        _fileResponseController.add(BvdkkhFileResponse(
          done: BvdkkhFileDone(id: transferId),
        ));
      } else if (kind == 'error') {
        final id = ((json['transfer_id'] ?? json['request_id'] ?? json['id'])
                    as num?)
                ?.toInt() ??
            0;
        _fileResponseController.add(BvdkkhFileResponse(
          error: BvdkkhFileError(
            id: id,
            error: (json['message'] ?? json['error']) as String? ??
                'File transfer error',
          ),
        ));
      }
    } else {
      try {
        final chunk = BvdkkhFileChunk.decodePayload(payload);
        _fileResponseController.add(BvdkkhFileResponse(
          block: BvdkkhFileBlock(id: chunk.transferId, data: chunk.data),
        ));
      } catch (_) {}
    }
  }

  void _sendActiveFrame(BvdkkhFrame frame) {
    BvdkkhFrame wireFrame = frame;
    final cipher = _cipher;
    if (cipher != null && frame.channel.isEncryptable) {
      final sealed = cipher.encrypt(
        frame.payload,
        Uint8List.fromList([frame.channel.code]),
      );
      wireFrame = BvdkkhFrame(
        channel: frame.channel,
        flags: frame.flags | BvdkkhProtocolConstants.flagEncrypted,
        payload: sealed,
      );
    }
    _onFrameSent?.call(wireFrame);
    (_wsRelay?.isOpen == true ? _wsRelay : _wsSignal)?.sendFrame(wireFrame);
  }

  void submitPassword(String password, {bool? autoAuth}) {
    _cipher = null;
    _ephemeralKeyPair = BvdkkhEphemeralKeyPair.generate();
    if (password.isNotEmpty) {
      _authenticatedPassword = password;
    }
    final useAutoAuth = autoAuth ??
        ((config.autoAuthAllowed ?? false) &&
            (config.storedPassword == null || config.storedPassword!.isEmpty) &&
            password.isEmpty);
    final frame = BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'auth_request',
      'password': password.isEmpty ? null : password,
      'auto_auth': useAutoAuth,
      'ephemeral_public_key': _ephemeralKeyPair!.publicKey.toList(),
      'viewer_codecs': _viewerCodecs,
      'viewer_hw_codecs': _viewerHwCodecs,
    });
    _onFrameSent?.call(frame);
    (_wsRelay?.isOpen == true ? _wsRelay : _wsSignal)?.sendFrame(frame);
  }

  Future<bool> sendKeyEvent(BvdkkhKeyEvent evt) async {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.input, evt.toJson()));
    return true;
  }

  Future<void> sendMouseEvent({
    required int mask,
    required int x,
    required int y,
    List<BvdkkhControlKey>? modifiers,
  }) async {
    _sendActiveFrame(BvdkkhFrame.json(
      BvdkkhChannel.input,
      BvdkkhMouseEvent(
        mask: mask,
        x: x,
        y: y,
        modifiers: modifiers ?? const [],
      ).toJson(),
    ));
  }

  Future<void> sendMouseClick({
    required int button,
    int? x,
    int? y,
    bool down = true,
    bool? press,
    List<BvdkkhControlKey>? modifiers,
  }) async {
    await sendMouseEvent(
      mask: (button << 3) | (down ? 1 : 2),
      x: x ?? 0,
      y: y ?? 0,
      modifiers: modifiers,
    );
  }

  Future<void> sendMouseWheel({
    required int scrollX,
    required int scrollY,
    int x = 0,
    int y = 0,
    List<BvdkkhControlKey>? modifiers,
  }) async {
    await sendMouseEvent(
      mask: 3,
      x: scrollX,
      y: scrollY,
      modifiers: modifiers,
    );
  }

  void sendControlKey(
    BvdkkhControlKey key, {
    bool down = true,
    List<BvdkkhControlKey>? modifiers,
  }) {
    sendKeyEvent(BvdkkhKeyEvent(
      down: down,
      controlKey: key,
      modifiers: modifiers ?? const [],
    ));
  }

  void sendSingleControlKey(
    BvdkkhControlKey key, {
    List<BvdkkhControlKey>? modifiers,
  }) {
    sendControlKey(key, down: true, modifiers: modifiers);
    sendControlKey(key, down: false, modifiers: modifiers);
  }

  void sendChar(
    int chr, {
    bool down = true,
    List<BvdkkhControlKey>? modifiers,
  }) {
    sendKeyEvent(BvdkkhKeyEvent(
      down: down,
      chr: chr,
      modifiers: modifiers ?? const [],
    ));
  }

  void sendCtrlAltDel() {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': 'ctrl_alt_del',
    }));
  }

  void sendLockScreen() {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': 'lock_screen',
    }));
  }

  Future<bool> sendShortcut(String shortcutKey) async {
    for (final evt in KeyMapper.createShortcutEvents(shortcutKey)) {
      await sendKeyEvent(evt);
    }
    return true;
  }

  void sendChatMessage(String text) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.chat, {
      'type': 'chat_message',
      'sender': config.myName ?? config.myId ?? 'Admin',
      'text': text,
      'timestamp_ms': DateTime.now().millisecondsSinceEpoch,
    }));
  }

  void sendClipboard(String text) {
    final msg = BvdkkhClipboardMsg(
      content: Uint8List.fromList(utf8.encode(text)),
    );
    _sendActiveFrame(
        BvdkkhFrame.json(BvdkkhChannel.clipboard, msg.toSyncJson()));
  }

  Future<bool> sendPasteText(String text) async {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.input, {
      'kind': 'paste_text',
      'text': text,
    }));
    return true;
  }

  void switchDisplay(int displayIndex) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'switch_display',
      'display_index': displayIndex,
    }));
  }

  void setImageQuality(
    String quality, {
    int? customQuality,
    int? fps,
    bool? adaptiveBitrate,
    int? maxWidth,
    String? codec,
  }) {
    _options['image-quality'] = quality;
    if (customQuality != null) _options['custom-image-quality'] = customQuality;
    if (fps != null) _options['custom-fps'] = fps;
    if (adaptiveBitrate != null) _options['adaptive-bitrate'] = adaptiveBitrate;
    if (maxWidth != null) _options['max-width'] = maxWidth;
    if (codec != null) _options['video-codec'] = codec;
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'set_quality',
      'quality': quality,
      if (customQuality != null) 'custom_quality': customQuality,
      if (fps != null) 'fps': fps,
      if (adaptiveBitrate != null) 'adaptive_bitrate': adaptiveBitrate,
      if (maxWidth != null) 'max_width': maxWidth,
      if (codec != null) 'codec': codec,
    }));
  }

  void setCustomFps(int fps) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'set_quality',
      'quality': 'custom',
      'fps': fps,
    }));
  }

  void toggleOption(String name, bool value) {
    _options[name] = value;
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'toggle_option',
      'name': name,
      'value': value,
    }));
  }

  void refreshVideo([int? displayIndex]) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'refresh_video',
      if (displayIndex != null) 'display_index': displayIndex,
    }));
  }

  void requestElevation({
    String? username,
    String? password,
    bool direct = false,
  }) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': direct || username == null
          ? 'elevate_direct'
          : 'elevate_credentials',
      if (username != null) 'username': username,
      if (password != null) 'password': password,
    }));
  }

  void toggleBlockInput(bool block) => toggleOption('block-input', block);

  void togglePrivacyMode(bool enable) => toggleOption('privacy-mode', enable);

  void restartRemoteDevice() {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': 'restart_device',
    }));
  }

  void shutdownRemoteDevice() {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': 'shutdown_device',
    }));
  }

  void changeResolution(int width, int height, [int? displayIndex]) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'change_resolution',
      'display_index': displayIndex ?? 0,
      'width': width,
      'height': height,
    }));
  }

  void switchWindowsSession(int sid) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'system_action',
      'action': 'switch_windows_session',
      'windows_sid': sid,
    }));
  }

  void sendPing() {
    if (_status != ConnectionStatus.connected) return;
    _sendActiveFrame(BvdkkhFrame(
      channel: BvdkkhChannel.ping,
      payload: BvdkkhPingPayload(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isPong: false,
      ).encode(),
    ));
  }

  void sendVideoAck([int timestampUs = 0]) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.control, {
      'type': 'video_ack',
      'timestamp_us': timestampUs,
    }));
  }

  void sendWhiteboardStroke(BvdkkhWhiteboardStroke stroke) {
    _sendActiveFrame(
        BvdkkhFrame.json(BvdkkhChannel.whiteboard, stroke.toControlJson()));
  }

  void sendFileAction(Map<String, dynamic> action) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.fileTransfer, action));
  }

  void sendFileChunk(BvdkkhFileChunk chunk) {
    _sendActiveFrame(BvdkkhFrame(
      channel: BvdkkhChannel.fileTransfer,
      payload: chunk.encodePayload(),
    ));
  }

  void sendFileResponse(Map<String, dynamic> response) {
    _sendActiveFrame(BvdkkhFrame.json(BvdkkhChannel.fileTransfer, response));
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _heartbeatTimer?.cancel();
    _resetCryptoState();
    _closeLanRtc();
    _wsSignal?.close();
    _wsRelay?.close();
    _statusController.close();
    _videoFrameController.close();
    _audioFrameController.close();
    _fileResponseController.close();
    _eventController.close();
  }
}
