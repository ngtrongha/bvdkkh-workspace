import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/audio/audio_player_service.dart';
import '../../data/clipboard/clipboard_service.dart';
import '../../data/models/connection_models.dart';
import '../../data/protocol/bvdkkh_remote_protocol.dart';
import '../../data/services/key_mapper.dart';
import '../../data/services/remote_session_preferences.dart';
import '../../data/services/bvdkkh_remote_connection.dart';
import '../../data/video/video_decoder_service.dart';
import '../../data/video/video_frame_data.dart';
import 'remote_session_event.dart';
import 'remote_session_state.dart';

class RemoteSessionBloc extends Bloc<RemoteSessionEvent, RemoteSessionState> {
  BvdkkhRemoteConnection? _connection;
  late final VideoDecoderService _videoDecoder;
  late final ClipboardService _clipboardService;
  final AudioPlayerService _audioPlayer = AudioPlayerService();

  StreamSubscription? _statusSubscription;
  StreamSubscription? _videoFrameSubscription;
  StreamSubscription? _audioFrameSubscription;
  StreamSubscription? _decodedFrameSubscription;
  StreamSubscription? _eventSubscription;
  Timer? _pingTimer;
  Timer? _fpsTimer;
  Timer? _reconnectTimer;
  int _fpsCounter = 0;
  int _reconnectAttempts = 0;
  bool _isUserDisconnect = false;
  bool _autoPrivacyTriggered = false;
  ConnectionConfig? _lastConfig;

  BvdkkhRemoteConnection? get connection => _connection;

  RemoteSessionBloc() : super(const RemoteSessionState()) {
    _videoDecoder = VideoDecoderService();
    _clipboardService = ClipboardService();

    on<RemoteSessionConnect>(_onConnect);
    on<RemoteSessionSubmitPassword>(_onSubmitPassword);
    on<RemoteSessionDisconnect>(_onDisconnect);
    on<RemoteSessionSendKey>(_onSendKey);
    on<RemoteSessionSendMouse>(_onSendMouse);
    on<RemoteSessionSendMouseClick>(_onSendMouseClick);
    on<RemoteSessionSendMouseWheelDelta>(_onSendMouseWheelDelta);
    on<RemoteSessionCtrlAltDel>(_onCtrlAltDel);
    on<RemoteSessionLockScreen>(_onLockScreen);
    on<RemoteSessionSendShortcut>(_onSendShortcut);
    on<RemoteSessionSendChat>(_onSendChat);
    on<RemoteSessionSwitchDisplay>(_onSwitchDisplay);
    on<RemoteSessionSetQuality>(_onSetQuality);
    on<RemoteSessionToggleOption>(_onToggleOption);
    on<RemoteSessionRefresh>(_onRefresh);
    on<RemoteSessionFrameDecoded>(_onFrameDecoded);
    on<RemoteSessionStatusUpdated>(_onStatusUpdated);
    on<RemoteSessionEventDispatched>(_onEventDispatched);
    on<RemoteSessionRequestElevation>(_onRequestElevation);
    on<RemoteSessionToggleBlockInput>(_onToggleBlockInput);
    on<RemoteSessionTogglePrivacyMode>(_onTogglePrivacyMode);
    on<RemoteSessionRestartRemoteDevice>(_onRestartRemoteDevice);
    on<RemoteSessionChangeResolution>(_onChangeResolution);
    on<RemoteSessionSwitchWindowsSession>(_onSwitchWindowsSession);
    on<RemoteSessionSetCustomFps>(_onSetCustomFps);
    on<RemoteSessionSendPing>(_onSendPing);
    on<RemoteSessionFpsUpdated>(_onFpsUpdated);
    on<RemoteSessionSetScaleMode>(_onSetScaleMode);
    on<RemoteSessionSetInputMode>(_onSetInputMode);
    on<RemoteSessionToggleVirtualCursor>(_onToggleVirtualCursor);
    on<RemoteSessionToggleWhiteboard>(_onToggleWhiteboard);
    on<RemoteSessionTogglePerformanceHud>(_onTogglePerformanceHud);
    on<RemoteSessionToggleDataSaver>(_onToggleDataSaver);
    on<RemoteSessionRetryConnect>(_onRetryConnect);
    on<RemoteSessionCancelReconnect>(_onCancelReconnect);
    on<RemoteSessionSendClipboard>(_onSendClipboard);
    on<RemoteSessionPasteText>(_onPasteText);
    on<RemoteSessionSendControlKey>(_onSendControlKey);
    on<RemoteSessionSendChar>(_onSendChar);
    on<RemoteSessionShutdownRemoteDevice>(_onShutdownRemoteDevice);
    on<RemoteSessionClearErrorMessage>(_onClearErrorMessage);
    on<RemoteSessionClearNotification>(_onClearNotification);

    _decodedFrameSubscription =
        _videoDecoder.frameStream.listen((VideoFrameData frame) {
      if (!isClosed) {
        add(RemoteSessionFrameDecoded(frame));
      }
    });
  }

  void _onFrameDecoded(
      RemoteSessionFrameDecoded event, Emitter<RemoteSessionState> emit) {
    _fpsCounter++;
    emit(state.copyWith(currentFrame: event.frame as VideoFrameData));
  }

  void _onFpsUpdated(
      RemoteSessionFpsUpdated event, Emitter<RemoteSessionState> emit) {
    emit(state.copyWith(currentFps: event.fps));
  }

  void _onStatusUpdated(
      RemoteSessionStatusUpdated event, Emitter<RemoteSessionState> emit) {
    final status = event.status as ConnectionStatus;
    if (status == ConnectionStatus.connected) {
      _reconnectAttempts = 0;
      _reconnectTimer?.cancel();
      _pingTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
        add(const RemoteSessionSendPing());
      });
      if (_fpsTimer == null) {
        _fpsCounter = 0;
        _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          final fps = _fpsCounter;
          _fpsCounter = 0;
          add(RemoteSessionFpsUpdated(fps));
        });
      }
      if (!_autoPrivacyTriggered && (_lastConfig?.autoEnablePrivacyMode ?? false)) {
        _autoPrivacyTriggered = true;
        add(const RemoteSessionTogglePrivacyMode(true));
      }
    } else if (status != ConnectionStatus.connected) {
      _pingTimer?.cancel();
      _pingTimer = null;
      _fpsTimer?.cancel();
      _fpsTimer = null;
    }

    // Check if error is non-recoverable (fatal identity/auth/offline error)
    final isFatalError = event.errorMessage != null && (
        event.errorMessage!.contains('không tồn tại') ||
        event.errorMessage!.contains('ngoại tuyến') ||
        event.errorMessage!.contains('không khớp') ||
        event.errorMessage!.contains('quá giới hạn') ||
        event.errorMessage!.contains('quá cũ')
    );

    // Auto-reconnect with exponential backoff on unexpected network drop
    final isUnexpectedDrop = (status == ConnectionStatus.disconnected ||
            status == ConnectionStatus.error) &&
        !_isUserDisconnect &&
        !isFatalError &&
        _lastConfig != null;

    if (isUnexpectedDrop && _reconnectAttempts < 5) {
      _reconnectAttempts++;
      const backoffDelays = [1500, 3000, 6000, 10000, 15000];
      final delayMs = backoffDelays[_reconnectAttempts - 1];

      emit(state.copyWith(
        status: ConnectionStatus.reconnecting,
        reconnectAttempt: _reconnectAttempts,
        errorMessage: 'Mất kết nối. Đang thử kết nối lại (lần $_reconnectAttempts/5)...',
        peerInfo: event.peerInfo as PeerInfoModel?,
        isSecure: event.isSecure,
        options: event.options,
        isDecoderSupported: _videoDecoder.isSupported,
      ));

      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
        if (!_isUserDisconnect && _lastConfig != null) {
          add(RemoteSessionConnect(_lastConfig!));
        }
      });
      return;
    }

    emit(state.copyWith(
      status: status,
      reconnectAttempt: status == ConnectionStatus.connected ? 0 : state.reconnectAttempt,
      errorMessage: event.errorMessage,
      peerInfo: event.peerInfo as PeerInfoModel?,
      isSecure: event.isSecure,
      options: event.options,
      isDecoderSupported: _videoDecoder.isSupported,
    ));
  }

  void _onEventDispatched(
      RemoteSessionEventDispatched event, Emitter<RemoteSessionState> emit) {
    final remoteEvent = event.event as RemoteEvent;
    if (remoteEvent.type == 'chat') {
      final text = remoteEvent.data as String;
      final list = List<ChatMessageItem>.from(state.chatMessages);
      list.add(ChatMessageItem(
        sender: state.peerInfo?.hostname ?? 'Máy điều khiển',
        text: text,
        timestamp: DateTime.now(),
        isSelf: false,
      ));
      emit(state.copyWith(chatMessages: list));
    } else if (remoteEvent.type == 'clipboard') {
      final cb = remoteEvent.data as BvdkkhClipboardMsg;
      _clipboardService.handleRemoteClipboard(cb);
    } else if (remoteEvent.type == 'peer_info') {
      final info = remoteEvent.data as PeerInfoModel;
      _videoDecoder.init(
        initialWidth: info.activeDisplay?.width ?? 1920,
        initialHeight: info.activeDisplay?.height ?? 1080,
      );
      emit(state.copyWith(
        peerInfo: info,
        activeCodec: info.activeCodec ?? state.activeCodec,
        isDecoderSupported: _videoDecoder.isSupported,
      ));
    } else if (remoteEvent.type == 'viewer_codecs') {
      final list = (remoteEvent.data as List<dynamic>)
          .map((e) => e.toString())
          .toList();
      emit(state.copyWith(viewerCodecs: list));
    } else if (remoteEvent.type == 'codec_status') {
      final map = remoteEvent.data as Map<String, dynamic>;
      emit(state.copyWith(
        activeCodec: map['active_codec']?.toString(),
        codecHardwareAccelerated: map['hardware_accelerated'] == true,
      ));
    } else if (remoteEvent.type == 'ping_rtt') {
      emit(state.copyWith(pingRtt: remoteEvent.data as int));
    } else if (remoteEvent.type == 'elevation_response') {
      final resp = remoteEvent.data as String;
      if (resp == 'No need to elevate') {
        emit(state.copyWith(
          notificationMessage: 'Tài khoản hiện tại đã có quyền Quản trị tối cao',
          notificationType: 'info',
        ));
      } else if (resp == 'Ok') {
        emit(state.copyWith(
          notificationMessage:
              'Đã gửi yêu cầu UAC, vui lòng xác nhận trên máy trạm',
          notificationType: 'success',
        ));
      } else if (resp == 'No permission') {
        emit(state.copyWith(
          notificationMessage:
              'Từ chối: Máy trạm chưa cấp quyền bàn phím / nâng quyền',
          notificationType: 'warning',
        ));
      } else {
        emit(state.copyWith(
          notificationMessage: 'Kết quả nâng quyền: $resp',
          notificationType: 'warning',
        ));
      }
    } else if (remoteEvent.type == 'back_notification') {
      final bn = remoteEvent.data as Map<String, dynamic>;
      final blockState = bn['block_input_state'] as String?;
      final privacyState = bn['privacy_mode_state'] as String?;
      final details = bn['details'] as String? ?? '';
      final isBenignSuccess = details.contains('os error 0') ||
          details.toLowerCase().contains('operation completed successfully');
      if (blockState == 'blk_on_succeeded') {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Đã khóa bàn phím/chuột thiết bị từ xa',
          notificationType: 'success',
        ));
      } else if (blockState == 'blk_off_succeeded' && state.isBlockInputActive) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Đã mở khóa bàn phím/chuột thiết bị từ xa',
          notificationType: 'info',
        ));
      } else if (blockState == 'blk_on_failed' && !isBenignSuccess) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage:
              'Không thể khóa bàn phím/chuột (${details.isNotEmpty ? details : "Chưa cấp quyền"})',
          notificationType: 'warning',
        ));
      } else if (blockState == 'blk_off_failed' &&
          !isBenignSuccess &&
          state.isBlockInputActive) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Không thể mở khóa bàn phím/chuột ($details)',
          notificationType: 'warning',
        ));
      }
      if (privacyState == 'prv_on_succeeded') {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Đã bật màn hình bảo mật (Privacy Mode)',
          notificationType: 'success',
        ));
      } else if (privacyState == 'prv_off_succeeded' &&
          state.isPrivacyModeActive) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Đã tắt màn hình bảo mật',
          notificationType: 'info',
        ));
      } else if (privacyState == 'prv_not_supported') {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage:
              'Máy trạm không hỗ trợ màn hình riêng tư (${details.isNotEmpty ? details : "cần 1 màn hình/driver ảo"})',
          notificationType: 'warning',
        ));
      } else if (privacyState == 'prv_on_failed_denied') {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Từ chối: Máy trạm chưa cấp quyền Privacy Mode',
          notificationType: 'warning',
        ));
      } else if (privacyState == 'prv_on_failed' && !isBenignSuccess) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage:
              'Lỗi bật Privacy Mode: ${details.isNotEmpty ? details : "Không thành công"}',
          notificationType: 'error',
        ));
      } else if (privacyState == 'prv_off_failed' &&
          !isBenignSuccess &&
          state.isPrivacyModeActive) {
        emit(state.copyWith(
          options: _connection?.options,
          notificationMessage: 'Lỗi tắt Privacy Mode: $details',
          notificationType: 'error',
        ));
      }
    } else if (remoteEvent.type == 'uac') {
      final isUac = remoteEvent.data == true;
      emit(state.copyWith(
        isUacPromptActive: isUac,
        notificationMessage: isUac
            ? 'Cửa sổ xác nhận UAC đang hiển thị trên máy trạm'
            : null,
        notificationType: 'info',
      ));
    } else if (remoteEvent.type == 'foreground_window_elevated') {
      emit(state.copyWith(isElevated: remoteEvent.data == true));
    }
  }

  Future<void> _onConnect(
      RemoteSessionConnect event, Emitter<RemoteSessionState> emit) async {
    await _cleanup();

    final config = event.config;
    _lastConfig = config;
    _isUserDisconnect = false;
    _autoPrivacyTriggered = false;

    emit(state.copyWith(
      status: ConnectionStatus.connectingRendezvous,
      peerId: config.peerId,
      errorMessage: null,
    ));

    Map<String, dynamic> saved = {};
    try {
      saved = await RemoteSessionPreferences.load();
    } catch (_) {
      emit(state.copyWith(
        notificationMessage:
            'Không đọc được tùy chỉnh đã lưu. Đang dùng mặc định.',
        notificationType: 'warning',
      ));
    }
    if (isClosed || _isUserDisconnect) return;
    final conn = BvdkkhRemoteConnection(config, initialOptions: {
      for (final key in RemoteSessionPreferences.optionKeys)
        if (saved.containsKey(key)) key: saved[key],
    });
    _connection = conn;
    emit(state.copyWith(
      options: conn.options,
      scaleMode: saved['scale-mode'] as String? ?? 'fit',
      inputMode: saved['input-mode'] as String? ?? 'direct',
      showVirtualCursor: saved['virtual-cursor'] as bool? ?? false,
      isWhiteboardActive: saved['whiteboard'] as bool? ?? false,
      isPerformanceHudActive: saved['performance-hud'] as bool? ?? false,
      isDataSaver: saved['data-saver'] as bool? ?? false,
    ));

    _statusSubscription = conn.statusStream.listen((status) {
      if (!isClosed) {
        add(RemoteSessionStatusUpdated(
          status: status,
          errorMessage: conn.errorMessage,
          peerInfo: conn.peerInfo,
          isSecure: conn.isSecure,
          options: conn.options,
        ));
      }
    });

    _videoFrameSubscription = conn.videoFrameStream.listen((BvdkkhVideoFrame vf) {
      // Send immediate Video ACK to allow remote host to stream subsequent frames concurrently
      conn.sendVideoAck(vf.timestampUs);
      _videoDecoder.processVideoFrame(vf);
    });

    _audioFrameSubscription?.cancel();
    _audioFrameSubscription =
        conn.audioFrameStream.listen(_audioPlayer.feedAudioFrame);

    _eventSubscription = conn.eventStream.listen((RemoteEvent event) {
      if (!isClosed) {
        add(RemoteSessionEventDispatched(event));
      }
    });

    await conn.start();
  }

  void _onSubmitPassword(
      RemoteSessionSubmitPassword event, Emitter<RemoteSessionState> emit) {
    _connection?.submitPassword(event.password);
  }

  Future<void> _onDisconnect(
      RemoteSessionDisconnect event, Emitter<RemoteSessionState> emit) async {
    _isUserDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    await _cleanup();
    await RemoteSessionPreferences.flush();
    emit(state.copyWith(
      status: ConnectionStatus.disconnected,
      currentFrame: null,
      peerInfo: null,
    ));
  }

  void _onSendKey(
      RemoteSessionSendKey event, Emitter<RemoteSessionState> emit) {
    final pbKey = KeyMapper.mapFlutterKeyEvent(
      event.keyEvent,
      alt: event.alt,
      ctrl: event.ctrl,
      shift: event.shift,
      meta: event.meta,
    );
    if (pbKey != null) {
      _connection?.sendKeyEvent(pbKey);
    }
  }

  void _onSendMouse(
      RemoteSessionSendMouse event, Emitter<RemoteSessionState> emit) {
    _connection?.sendMouseEvent(
      mask: event.mask,
      x: event.x,
      y: event.y,
      modifiers: event.modifiers,
    );
  }

  void _onSendMouseClick(
      RemoteSessionSendMouseClick event, Emitter<RemoteSessionState> emit) {
    _connection?.sendMouseClick(
      button: event.button,
      x: event.x,
      y: event.y,
      modifiers: event.modifiers,
    );
  }

  void _onSendMouseWheelDelta(
      RemoteSessionSendMouseWheelDelta event, Emitter<RemoteSessionState> emit) {
    _connection?.sendMouseWheel(
      scrollX: event.deltaX,
      scrollY: event.deltaY,
      modifiers: event.modifiers,
    );
  }

  void _onCtrlAltDel(
      RemoteSessionCtrlAltDel event, Emitter<RemoteSessionState> emit) {
    _connection?.sendCtrlAltDel();
  }

  void _onLockScreen(
      RemoteSessionLockScreen event, Emitter<RemoteSessionState> emit) {
    _connection?.sendLockScreen();
  }

  void _onSendShortcut(
      RemoteSessionSendShortcut event, Emitter<RemoteSessionState> emit) {
    _connection?.sendShortcut(event.shortcut);
  }

  void _onSendClipboard(
      RemoteSessionSendClipboard event, Emitter<RemoteSessionState> emit) {
    if (event.text.isNotEmpty) {
      _connection?.sendClipboard(event.text);
    }
  }

  void _onPasteText(
      RemoteSessionPasteText event, Emitter<RemoteSessionState> emit) {
    if (event.text.isNotEmpty) {
      _connection?.sendPasteText(event.text);
    }
  }

  void _onSendControlKey(
      RemoteSessionSendControlKey event, Emitter<RemoteSessionState> emit) {
    if (event.singlePress) {
      _connection?.sendSingleControlKey(event.key, modifiers: event.modifiers);
    } else {
      _connection?.sendControlKey(event.key,
          down: event.down, modifiers: event.modifiers);
    }
  }

  void _onSendChar(
      RemoteSessionSendChar event, Emitter<RemoteSessionState> emit) {
    _connection?.sendChar(event.charCode, modifiers: event.modifiers);
  }

  void _onSendChat(
      RemoteSessionSendChat event, Emitter<RemoteSessionState> emit) {
    if (event.text.trim().isEmpty) return;
    _connection?.sendChatMessage(event.text);
    final list = List<ChatMessageItem>.from(state.chatMessages);
    list.add(ChatMessageItem(
      sender: 'Admin',
      text: event.text,
      timestamp: DateTime.now(),
      isSelf: true,
    ));
    emit(state.copyWith(chatMessages: list));
  }

  void _onSwitchDisplay(
      RemoteSessionSwitchDisplay event, Emitter<RemoteSessionState> emit) {
    _connection?.switchDisplay(event.displayIndex);
  }

  Future<void> _onSetQuality(
      RemoteSessionSetQuality event, Emitter<RemoteSessionState> emit) async {
    _connection?.setImageQuality(
      event.quality,
      customQuality: event.customQuality,
      fps: event.fps,
      adaptiveBitrate: event.adaptiveBitrate,
      maxWidth: event.maxWidth,
      codec: event.codec,
    );
    final isSaver = event.quality == 'saver';
    emit(state.copyWith(options: _connection?.options, isDataSaver: isSaver));
    await _savePreferences({
      'image-quality': event.quality,
      if (event.customQuality != null)
        'custom-image-quality': event.customQuality,
      if (event.fps != null) 'custom-fps': event.fps,
      if (event.adaptiveBitrate != null)
        'adaptive-bitrate': event.adaptiveBitrate,
      if (event.maxWidth != null) 'max-width': event.maxWidth,
      if (event.codec != null) 'video-codec': event.codec,
      'data-saver': isSaver,
    }, emit);
  }

  Future<void> _onToggleOption(
      RemoteSessionToggleOption event, Emitter<RemoteSessionState> emit) async {
    _connection?.toggleOption(event.name, event.value);
    emit(state.copyWith(options: _connection?.options));
    if (RemoteSessionPreferences.optionKeys.contains(event.name)) {
      await _savePreferences({event.name: event.value}, emit);
    }
  }

  void _onRefresh(
      RemoteSessionRefresh event, Emitter<RemoteSessionState> emit) {
    _connection?.sendVideoAck();
    _connection?.refreshVideo();
  }

  Future<void> _onToggleDataSaver(RemoteSessionToggleDataSaver event,
      Emitter<RemoteSessionState> emit) async {
    final next = event.enable ?? !state.isDataSaver;
    if (next) {
      _connection?.setImageQuality(
        'saver',
        fps: 15,
        adaptiveBitrate: true,
        maxWidth: 960,
      );
    } else {
      _connection?.setImageQuality(
        'balanced',
        fps: 30,
        adaptiveBitrate: true,
        maxWidth: 0,
      );
    }
    emit(state.copyWith(
      isDataSaver: next,
      options: _connection?.options,
      notificationMessage: next
          ? 'Đã bật Tiết kiệm mạng ngoài (15 FPS, tối đa 960px, ABR)'
          : 'Đã tắt Tiết kiệm mạng ngoài (30 FPS, cân bằng, ABR)',
      notificationType: 'info',
    ));
    await _savePreferences({
      'image-quality': next ? 'saver' : 'balanced',
      'custom-fps': next ? 15 : 30,
      'adaptive-bitrate': true,
      'max-width': next ? 960 : 0,
      'data-saver': next,
    }, emit);
  }

  void _onRetryConnect(
      RemoteSessionRetryConnect event, Emitter<RemoteSessionState> emit) {
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    if (_lastConfig != null) {
      add(RemoteSessionConnect(_lastConfig!));
    }
  }

  void _onCancelReconnect(
      RemoteSessionCancelReconnect event, Emitter<RemoteSessionState> emit) {
    _isUserDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    emit(state.copyWith(
      status: ConnectionStatus.disconnected,
      errorMessage: 'Đã hủy thử kết nối lại.',
    ));
  }

  void _onRequestElevation(
      RemoteSessionRequestElevation event, Emitter<RemoteSessionState> emit) {
    _connection?.requestElevation(
      direct: event.direct,
      username: event.username,
      password: event.password,
    );
    emit(state.copyWith(
      notificationMessage: event.direct
          ? 'Đang gửi yêu cầu nâng quyền UAC tới máy trạm...'
          : 'Đang gửi yêu cầu xác thực tài khoản Quản trị viên...',
      notificationType: 'info',
    ));
  }

  void _onToggleBlockInput(
      RemoteSessionToggleBlockInput event, Emitter<RemoteSessionState> emit) {
    _connection?.toggleBlockInput(event.enable);
    emit(state.copyWith(
      options: _connection?.options,
      notificationMessage: event.enable
          ? 'Đang yêu cầu khóa bàn phím/chuột remote...'
          : 'Đang yêu cầu mở khóa bàn phím/chuột remote...',
      notificationType: 'info',
    ));
  }

  void _onTogglePrivacyMode(
      RemoteSessionTogglePrivacyMode event, Emitter<RemoteSessionState> emit) {
    _connection?.togglePrivacyMode(event.enable);
    emit(state.copyWith(
      options: _connection?.options,
      notificationMessage: event.enable
          ? 'Đang yêu cầu bật màn hình bảo mật...'
          : 'Đang yêu cầu tắt màn hình bảo mật...',
      notificationType: 'info',
    ));
  }

  void _onRestartRemoteDevice(RemoteSessionRestartRemoteDevice event,
      Emitter<RemoteSessionState> emit) {
    _connection?.restartRemoteDevice();
    emit(state.copyWith(
      notificationMessage:
          'Đã gửi lệnh khởi động lại máy tính từ xa (Reboot)...',
      notificationType: 'warning',
    ));
  }

  void _onShutdownRemoteDevice(RemoteSessionShutdownRemoteDevice event,
      Emitter<RemoteSessionState> emit) {
    _connection?.shutdownRemoteDevice();
    emit(state.copyWith(
      notificationMessage:
          'Đã gửi lệnh tắt máy tính từ xa (Shutdown)...',
      notificationType: 'warning',
    ));
  }

  void _onClearErrorMessage(RemoteSessionClearErrorMessage event,
      Emitter<RemoteSessionState> emit) {
    emit(state.copyWith(clearError: true));
  }

  void _onClearNotification(RemoteSessionClearNotification event,
      Emitter<RemoteSessionState> emit) {
    emit(state.copyWith(clearNotification: true));
  }

  void _onChangeResolution(
      RemoteSessionChangeResolution event, Emitter<RemoteSessionState> emit) {
    _connection?.changeResolution(
        event.width, event.height, event.displayIndex);
  }

  void _onSwitchWindowsSession(RemoteSessionSwitchWindowsSession event,
      Emitter<RemoteSessionState> emit) {
    _connection?.switchWindowsSession(event.sid);
  }

  Future<void> _onSetCustomFps(
      RemoteSessionSetCustomFps event, Emitter<RemoteSessionState> emit) async {
    _connection?.setCustomFps(event.fps);
    emit(state.copyWith(options: _connection?.options, isDataSaver: false));
    await _savePreferences(
        {'custom-fps': event.fps, 'data-saver': false}, emit);
  }

  void _onSendPing(
      RemoteSessionSendPing event, Emitter<RemoteSessionState> emit) {
    _connection?.sendPing();
  }

  Future<void> _onSetScaleMode(
      RemoteSessionSetScaleMode event, Emitter<RemoteSessionState> emit) async {
    emit(state.copyWith(scaleMode: event.scaleMode));
    await _savePreferences({'scale-mode': event.scaleMode}, emit);
  }

  Future<void> _onToggleWhiteboard(RemoteSessionToggleWhiteboard event,
      Emitter<RemoteSessionState> emit) async {
    final next = event.enable ?? !state.isWhiteboardActive;
    emit(state.copyWith(isWhiteboardActive: next));
    await _savePreferences({'whiteboard': next}, emit);
  }

  Future<void> _onTogglePerformanceHud(RemoteSessionTogglePerformanceHud event,
      Emitter<RemoteSessionState> emit) async {
    final next = event.enable ?? !state.isPerformanceHudActive;
    emit(state.copyWith(isPerformanceHudActive: next));
    await _savePreferences({'performance-hud': next}, emit);
  }

  Future<void> _onSetInputMode(
      RemoteSessionSetInputMode event, Emitter<RemoteSessionState> emit) async {
    emit(state.copyWith(inputMode: event.mode));
    await _savePreferences({'input-mode': event.mode}, emit);
  }

  Future<void> _onToggleVirtualCursor(RemoteSessionToggleVirtualCursor event,
      Emitter<RemoteSessionState> emit) async {
    final next = event.show ?? !state.showVirtualCursor;
    emit(state.copyWith(showVirtualCursor: next));
    await _savePreferences({'virtual-cursor': next}, emit);
  }

  Future<void> _savePreferences(
      Map<String, dynamic> changes, Emitter<RemoteSessionState> emit) async {
    try {
      await RemoteSessionPreferences.save(changes);
    } catch (_) {
      if (!emit.isDone) {
        emit(state.copyWith(
          notificationMessage:
              'Tùy chỉnh đã áp dụng cho phiên này nhưng chưa lưu được. Hãy kiểm tra bộ nhớ trình duyệt.',
          notificationType: 'warning',
        ));
      }
    }
  }

  Future<void> _cleanup() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    _fpsTimer?.cancel();
    _fpsTimer = null;
    _fpsCounter = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _statusSubscription?.cancel();
    await _videoFrameSubscription?.cancel();
    await _eventSubscription?.cancel();
    _statusSubscription = null;
    _videoFrameSubscription = null;
    _eventSubscription = null;
    _connection?.dispose();
    _connection = null;
  }

  @override
  Future<void> close() async {
    await _cleanup();
    await _audioFrameSubscription?.cancel();
    await _decodedFrameSubscription?.cancel();
    _audioPlayer.dispose();
    _videoDecoder.close();
    _clipboardService.dispose();
    return super.close();
  }
}
