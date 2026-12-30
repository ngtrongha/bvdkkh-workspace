import 'package:equatable/equatable.dart';
import 'package:flutter/services.dart' as services;
import '../../data/models/connection_models.dart';
import '../../data/protocol/bvdkkh_remote_protocol.dart';

abstract class RemoteSessionEvent extends Equatable {
  const RemoteSessionEvent();

  @override
  List<Object?> get props => [];
}

class RemoteSessionConnect extends RemoteSessionEvent {
  final ConnectionConfig config;
  const RemoteSessionConnect(this.config);

  @override
  List<Object?> get props => [config.peerId];
}

class RemoteSessionSubmitPassword extends RemoteSessionEvent {
  final String password;
  const RemoteSessionSubmitPassword(this.password);

  @override
  List<Object?> get props => [password];
}

class RemoteSessionDisconnect extends RemoteSessionEvent {
  const RemoteSessionDisconnect();
}

class RemoteSessionSendKey extends RemoteSessionEvent {
  final services.KeyEvent keyEvent;
  final bool alt;
  final bool ctrl;
  final bool shift;
  final bool meta;

  const RemoteSessionSendKey(
    this.keyEvent, {
    this.alt = false,
    this.ctrl = false,
    this.shift = false,
    this.meta = false,
  });
}

class RemoteSessionSendMouse extends RemoteSessionEvent {
  final int mask;
  final int x;
  final int y;
  final List<BvdkkhControlKey>? modifiers;

  const RemoteSessionSendMouse({
    required this.mask,
    required this.x,
    required this.y,
    this.modifiers,
  });

  @override
  List<Object?> get props => [mask, x, y];
}

class RemoteSessionSendMouseClick extends RemoteSessionEvent {
  final int button; // 1: Left, 2: Right, 4: Middle
  final int? x;
  final int? y;
  final List<BvdkkhControlKey>? modifiers;

  const RemoteSessionSendMouseClick({
    required this.button,
    this.x,
    this.y,
    this.modifiers,
  });

  @override
  List<Object?> get props => [button, x, y];
}

class RemoteSessionSendMouseWheelDelta extends RemoteSessionEvent {
  final int deltaX;
  final int deltaY;
  final List<BvdkkhControlKey>? modifiers;

  const RemoteSessionSendMouseWheelDelta({
    this.deltaX = 0,
    this.deltaY = 0,
    this.modifiers,
  });

  @override
  List<Object?> get props => [deltaX, deltaY];
}

class RemoteSessionCtrlAltDel extends RemoteSessionEvent {
  const RemoteSessionCtrlAltDel();
}

class RemoteSessionLockScreen extends RemoteSessionEvent {
  const RemoteSessionLockScreen();
}

class RemoteSessionSendShortcut extends RemoteSessionEvent {
  final String shortcut;
  const RemoteSessionSendShortcut(this.shortcut);

  @override
  List<Object?> get props => [shortcut];
}

class RemoteSessionSendChat extends RemoteSessionEvent {
  final String text;
  const RemoteSessionSendChat(this.text);

  @override
  List<Object?> get props => [text];
}

class RemoteSessionSwitchDisplay extends RemoteSessionEvent {
  final int displayIndex;
  const RemoteSessionSwitchDisplay(this.displayIndex);

  @override
  List<Object?> get props => [displayIndex];
}

class RemoteSessionSetQuality extends RemoteSessionEvent {
  final String quality;
  final int? customQuality;
  final int? fps;
  final bool? adaptiveBitrate;
  final int? maxWidth;
  final String? codec;
  const RemoteSessionSetQuality(
    this.quality, {
    this.customQuality,
    this.fps,
    this.adaptiveBitrate,
    this.maxWidth,
    this.codec,
  });

  @override
  List<Object?> get props =>
      [quality, customQuality, fps, adaptiveBitrate, maxWidth, codec];
}

class RemoteSessionToggleOption extends RemoteSessionEvent {
  final String name;
  final bool value;
  const RemoteSessionToggleOption(this.name, this.value);

  @override
  List<Object?> get props => [name, value];
}

class RemoteSessionRefresh extends RemoteSessionEvent {
  const RemoteSessionRefresh();
}

class RemoteSessionFrameDecoded extends RemoteSessionEvent {
  final dynamic frame;
  const RemoteSessionFrameDecoded(this.frame);

  @override
  List<Object?> get props => [frame];
}

class RemoteSessionStatusUpdated extends RemoteSessionEvent {
  final dynamic status;
  final String? errorMessage;
  final dynamic peerInfo;
  final bool isSecure;
  final Map<String, dynamic> options;

  const RemoteSessionStatusUpdated({
    required this.status,
    this.errorMessage,
    this.peerInfo,
    required this.isSecure,
    required this.options,
  });

  @override
  List<Object?> get props =>
      [status, errorMessage, peerInfo, isSecure, options];
}

class RemoteSessionEventDispatched extends RemoteSessionEvent {
  final dynamic event;
  const RemoteSessionEventDispatched(this.event);

  @override
  List<Object?> get props => [event];
}

class RemoteSessionRequestElevation extends RemoteSessionEvent {
  final bool direct;
  final String? username;
  final String? password;

  const RemoteSessionRequestElevation(
      {this.direct = true, this.username, this.password});

  @override
  List<Object?> get props => [direct, username, password];
}

class RemoteSessionToggleBlockInput extends RemoteSessionEvent {
  final bool enable;
  const RemoteSessionToggleBlockInput(this.enable);

  @override
  List<Object?> get props => [enable];
}

class RemoteSessionTogglePrivacyMode extends RemoteSessionEvent {
  final bool enable;
  const RemoteSessionTogglePrivacyMode(this.enable);

  @override
  List<Object?> get props => [enable];
}

class RemoteSessionRestartRemoteDevice extends RemoteSessionEvent {
  const RemoteSessionRestartRemoteDevice();
}

class RemoteSessionShutdownRemoteDevice extends RemoteSessionEvent {
  const RemoteSessionShutdownRemoteDevice();
}

class RemoteSessionClearErrorMessage extends RemoteSessionEvent {
  const RemoteSessionClearErrorMessage();
}

class RemoteSessionClearNotification extends RemoteSessionEvent {
  const RemoteSessionClearNotification();
}

class RemoteSessionChangeResolution extends RemoteSessionEvent {
  final int width;
  final int height;
  final int? displayIndex;

  const RemoteSessionChangeResolution(
      {required this.width, required this.height, this.displayIndex});

  @override
  List<Object?> get props => [width, height, displayIndex];
}

class RemoteSessionSwitchWindowsSession extends RemoteSessionEvent {
  final int sid;
  const RemoteSessionSwitchWindowsSession(this.sid);

  @override
  List<Object?> get props => [sid];
}

class RemoteSessionSetCustomFps extends RemoteSessionEvent {
  final int fps;
  const RemoteSessionSetCustomFps(this.fps);

  @override
  List<Object?> get props => [fps];
}

class RemoteSessionSendPing extends RemoteSessionEvent {
  const RemoteSessionSendPing();
}

class RemoteSessionFpsUpdated extends RemoteSessionEvent {
  final int fps;
  const RemoteSessionFpsUpdated(this.fps);

  @override
  List<Object?> get props => [fps];
}

class RemoteSessionSetScaleMode extends RemoteSessionEvent {
  final String scaleMode; // 'fit', 'original', 'stretch'
  const RemoteSessionSetScaleMode(this.scaleMode);

  @override
  List<Object?> get props => [scaleMode];
}

class RemoteSessionToggleWhiteboard extends RemoteSessionEvent {
  final bool? enable;
  const RemoteSessionToggleWhiteboard([this.enable]);

  @override
  List<Object?> get props => [enable];
}

class RemoteSessionTogglePerformanceHud extends RemoteSessionEvent {
  final bool? enable;
  const RemoteSessionTogglePerformanceHud([this.enable]);

  @override
  List<Object?> get props => [enable];
}

class RemoteSessionSendClipboard extends RemoteSessionEvent {
  final String text;
  const RemoteSessionSendClipboard(this.text);

  @override
  List<Object?> get props => [text];
}

class RemoteSessionPasteText extends RemoteSessionEvent {
  final String text;
  const RemoteSessionPasteText(this.text);

  @override
  List<Object?> get props => [text];
}

class RemoteSessionSendControlKey extends RemoteSessionEvent {
  final BvdkkhControlKey key;
  final bool down;
  final bool singlePress;
  final List<BvdkkhControlKey>? modifiers;

  const RemoteSessionSendControlKey(
    this.key, {
    this.down = true,
    this.singlePress = true,
    this.modifiers,
  });

  @override
  List<Object?> get props => [key, down, singlePress, modifiers];
}

class RemoteSessionSendChar extends RemoteSessionEvent {
  final int charCode;
  final List<BvdkkhControlKey>? modifiers;

  const RemoteSessionSendChar(this.charCode, {this.modifiers});

  @override
  List<Object?> get props => [charCode, modifiers];
}

class RemoteSessionSetInputMode extends RemoteSessionEvent {
  final String mode; // 'direct' | 'trackpad'
  const RemoteSessionSetInputMode(this.mode);

  @override
  List<Object?> get props => [mode];
}

class RemoteSessionToggleVirtualCursor extends RemoteSessionEvent {
  final bool? show;
  const RemoteSessionToggleVirtualCursor([this.show]);

  @override
  List<Object?> get props => [show];
}

class RemoteSessionToggleDataSaver extends RemoteSessionEvent {
  final bool? enable;
  const RemoteSessionToggleDataSaver([this.enable]);

  @override
  List<Object?> get props => [enable];
}

class RemoteSessionRetryConnect extends RemoteSessionEvent {
  const RemoteSessionRetryConnect();
}

class RemoteSessionCancelReconnect extends RemoteSessionEvent {
  const RemoteSessionCancelReconnect();
}
