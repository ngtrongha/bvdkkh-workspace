import 'package:equatable/equatable.dart';
import '../../data/models/connection_models.dart';
import '../../data/services/bvdkkh_remote_connection.dart';
import '../../data/video/video_frame_data.dart';

class ChatMessageItem extends Equatable {
  final String sender;
  final String text;
  final DateTime timestamp;
  final bool isSelf;

  const ChatMessageItem({
    required this.sender,
    required this.text,
    required this.timestamp,
    this.isSelf = false,
  });

  @override
  List<Object?> get props => [sender, text, timestamp, isSelf];
}

class RemoteSessionState extends Equatable {
  final ConnectionStatus status;
  final String? peerId;
  final PeerInfoModel? peerInfo;
  final VideoFrameData? currentFrame;
  final bool isSecure;
  final String? errorMessage;
  final Map<String, dynamic> options;
  final List<ChatMessageItem> chatMessages;
  final int pingRtt;
  final int currentFps;
  final String scaleMode;
  final String inputMode; // 'direct' | 'trackpad'
  final bool showVirtualCursor;
  final bool isWhiteboardActive;
  final bool isPerformanceHudActive;
  final bool isElevated;
  final bool isUacPromptActive;
  final bool isDecoderSupported;
  final bool isDataSaver;
  final int reconnectAttempt;
  final String? notificationMessage;
  final String notificationType; // 'info', 'success', 'warning', 'error'
  final String? activeCodec;
  final bool codecHardwareAccelerated;
  final List<String> viewerCodecs;

  const RemoteSessionState({
    this.status = ConnectionStatus.idle,
    this.peerId,
    this.peerInfo,
    this.currentFrame,
    this.isSecure = false,
    this.errorMessage,
    this.options = const {
      'show-remote-cursor': true,
      'disable-audio': false,
      'disable-clipboard': false,
      'image-quality': 'balanced',
      'custom-image-quality': 50,
      'block-input': false,
      'privacy-mode': false,
      'custom-fps': 30,
      'video-codec': 'auto',
    },
    this.chatMessages = const [],
    this.pingRtt = 0,
    this.currentFps = 0,
    this.scaleMode = 'fit',
    this.inputMode = 'direct',
    this.showVirtualCursor = false,
    this.isWhiteboardActive = false,
    this.isPerformanceHudActive = false,
    this.isElevated = false,
    this.isUacPromptActive = false,
    this.isDecoderSupported = true,
    this.isDataSaver = false,
    this.reconnectAttempt = 0,
    this.notificationMessage,
    this.notificationType = 'info',
    this.activeCodec,
    this.codecHardwareAccelerated = false,
    this.viewerCodecs = const ['h264'],
  });

  bool get isConnected => status == ConnectionStatus.connected;
  bool get isReconnecting => status == ConnectionStatus.reconnecting;
  bool get isConnecting =>
      status == ConnectionStatus.connectingRendezvous ||
      status == ConnectionStatus.connectingRelay ||
      status == ConnectionStatus.handshaking ||
      status == ConnectionStatus.authenticating;
  bool get isPasswordRequired => status == ConnectionStatus.passwordRequired;
  bool get isBlockInputActive => options['block-input'] == true;
  bool get isPrivacyModeActive => options['privacy-mode'] == true;
  bool get isTrackpadMode => inputMode == 'trackpad';

  RemoteSessionState copyWith({
    ConnectionStatus? status,
    String? peerId,
    PeerInfoModel? peerInfo,
    VideoFrameData? currentFrame,
    bool? isSecure,
    String? errorMessage,
    Map<String, dynamic>? options,
    List<ChatMessageItem>? chatMessages,
    int? pingRtt,
    int? currentFps,
    String? scaleMode,
    String? inputMode,
    bool? showVirtualCursor,
    bool? isWhiteboardActive,
    bool? isPerformanceHudActive,
    bool? isElevated,
    bool? isUacPromptActive,
    bool? isDecoderSupported,
    bool? isDataSaver,
    int? reconnectAttempt,
    String? notificationMessage,
    String? notificationType,
    String? activeCodec,
    bool? codecHardwareAccelerated,
    List<String>? viewerCodecs,
    bool clearError = false,
    bool clearNotification = false,
  }) {
    return RemoteSessionState(
      status: status ?? this.status,
      peerId: peerId ?? this.peerId,
      peerInfo: peerInfo ?? this.peerInfo,
      currentFrame: currentFrame ?? this.currentFrame,
      isSecure: isSecure ?? this.isSecure,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      options: options != null ? Map<String, dynamic>.from(options) : this.options,
      chatMessages: chatMessages ?? this.chatMessages,
      pingRtt: pingRtt ?? this.pingRtt,
      currentFps: currentFps ?? this.currentFps,
      scaleMode: scaleMode ?? this.scaleMode,
      inputMode: inputMode ?? this.inputMode,
      showVirtualCursor: showVirtualCursor ?? this.showVirtualCursor,
      isWhiteboardActive: isWhiteboardActive ?? this.isWhiteboardActive,
      isPerformanceHudActive:
          isPerformanceHudActive ?? this.isPerformanceHudActive,
      isElevated: isElevated ?? this.isElevated,
      isUacPromptActive: isUacPromptActive ?? this.isUacPromptActive,
      isDecoderSupported: isDecoderSupported ?? this.isDecoderSupported,
      isDataSaver: isDataSaver ?? this.isDataSaver,
      reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
      notificationMessage:
          clearNotification ? null : (notificationMessage ?? this.notificationMessage),
      notificationType: notificationType ?? this.notificationType,
      activeCodec: activeCodec ?? this.activeCodec,
      codecHardwareAccelerated:
          codecHardwareAccelerated ?? this.codecHardwareAccelerated,
      viewerCodecs: viewerCodecs ?? this.viewerCodecs,
    );
  }

  @override
  List<Object?> get props => [
        status,
        peerId,
        peerInfo,
        currentFrame?.frameId,
        isSecure,
        errorMessage,
        options,
        chatMessages,
        pingRtt,
        currentFps,
        scaleMode,
        inputMode,
        showVirtualCursor,
        isWhiteboardActive,
        isPerformanceHudActive,
        isElevated,
        isUacPromptActive,
        isDecoderSupported,
        isDataSaver,
        reconnectAttempt,
        notificationMessage,
        notificationType,
        activeCodec,
        codecHardwareAccelerated,
        viewerCodecs,
      ];
}
