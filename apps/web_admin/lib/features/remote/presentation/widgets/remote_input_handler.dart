// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/services/key_mapper.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import 'web_input_helper.dart';

class RemoteInputHandler extends StatefulWidget {
  final Widget child;

  const RemoteInputHandler({super.key, required this.child});

  @override
  State<RemoteInputHandler> createState() => _RemoteInputHandlerState();
}

class _RemoteInputHandlerState extends State<RemoteInputHandler> {
  final FocusNode _focusNode = FocusNode();
  StreamSubscription? _windowKeyDownSub;
  StreamSubscription? _pasteSub;
  StreamSubscription? _fullscreenSub;
  StreamSubscription? _windowFocusSub;
  bool _isHovering = false;
  bool _isWindowFocused = true;

  // Local modifier state tracker to eliminate any web engine delay or missed modifier transitions
  bool _localAlt = false;
  bool _localCtrl = false;
  bool _localShift = false;
  bool _localMeta = false;
  bool _handlingPasteKey = false;

  void _resetModifiers() {
    _localCtrl = false;
    _localAlt = false;
    _localShift = false;
    _localMeta = false;
    _handlingPasteKey = false;
  }

  bool _isInputActive() {
    return _isWindowFocused && (_focusNode.hasFocus || _isHovering);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });

    _windowFocusSub = listenWindowFocusChange((hasWindowFocus) {
      if (mounted) {
        setState(() => _isWindowFocused = hasWindowFocus);
        if (hasWindowFocus) {
          requestKeyboardLock();
          if (!_focusNode.hasFocus) {
            _focusNode.requestFocus();
          }
        } else {
          _resetModifiers();
          releaseKeyboardLock();
        }
      }
    });

    _windowKeyDownSub = preventBrowserShortcuts(
      () => _isInputActive(),
      onSpecialShortcut: (shortcut) {
        if (mounted) {
          final bloc = context.read<RemoteSessionBloc>();
          if (bloc.connection != null) {
            bloc.connection!.sendShortcut(shortcut);
          } else {
            bloc.add(RemoteSessionSendShortcut(shortcut));
          }
        }
      },
    );
    _pasteSub = listenPasteEvent((text) {
      if (mounted && text.isNotEmpty) {
        final bloc = context.read<RemoteSessionBloc>();
        if (bloc.connection != null) {
          bloc.connection!.sendClipboard(text);
        } else {
          bloc.add(RemoteSessionSendClipboard(text));
        }
      }
    }, () => _isInputActive());

    _fullscreenSub = listenFullscreenChange((isFullscreen) {
      if (isFullscreen && _isWindowFocused) {
        requestKeyboardLock();
      }
    });

    // Proactively lock keyboard when canvas is focused
    requestKeyboardLock();

    _focusNode.addListener(() {
      if (_focusNode.hasFocus) {
        if (_isWindowFocused) {
          requestKeyboardLock();
        }
        readWebClipboardText().then((text) {
          if (text != null && text.isNotEmpty && mounted) {
            final bloc = context.read<RemoteSessionBloc>();
            if (bloc.connection != null) {
              bloc.connection!.sendClipboard(text);
            } else {
              bloc.add(RemoteSessionSendClipboard(text));
            }
          }
        });
      } else {
        _resetModifiers();
      }
    });
  }

  @override
  void dispose() {
    _resetModifiers();
    releaseKeyboardLock();
    _windowFocusSub?.cancel();
    _fullscreenSub?.cancel();
    _windowKeyDownSub?.cancel();
    _pasteSub?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // 1. Maintain local modifier tracking state for immediate chord awareness
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight) {
        _localCtrl = true;
      } else if (key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight) {
        _localAlt = true;
      } else if (key == LogicalKeyboardKey.shiftLeft ||
          key == LogicalKeyboardKey.shiftRight) {
        _localShift = true;
      } else if (key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight) {
        _localMeta = true;
      }
    } else if (event is KeyUpEvent) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight) {
        _localCtrl = false;
      } else if (key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight) {
        _localAlt = false;
      } else if (key == LogicalKeyboardKey.shiftLeft ||
          key == LogicalKeyboardKey.shiftRight) {
        _localShift = false;
      } else if (key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight) {
        _localMeta = false;
      }
    }

    final hw = HardwareKeyboard.instance;
    final isAlt = _localAlt || hw.isAltPressed;
    final isCtrl = _localCtrl || hw.isControlPressed;
    final isShift = _localShift || hw.isShiftPressed;
    final isMeta = _localMeta || hw.isMetaPressed;

    final bloc = context.read<RemoteSessionBloc>();
    final conn = bloc.connection;

    final isPasteKey = event.logicalKey == LogicalKeyboardKey.keyV;
    if (isPasteKey && _handlingPasteKey) {
      if (event is KeyUpEvent) _handlingPasteKey = false;
      return KeyEventResult.handled;
    }
    if (kIsWeb &&
        event is KeyDownEvent &&
        isPasteKey &&
        (isCtrl || isMeta) &&
        !isAlt &&
        !isShift &&
        conn != null &&
        bloc.state.options['disable-clipboard'] != true) {
      _handlingPasteKey = true;
      unawaited(readWebClipboardText().then((text) async {
        if (!mounted ||
            !_isInputActive() ||
            !identical(bloc.connection, conn)) {
          return;
        }
        if (text != null && text.isNotEmpty) {
          await conn.sendPasteText(text);
        } else {
          await conn.sendShortcut('ctrl_v');
        }
      }));
      return KeyEventResult.handled;
    }

    final pbKey = KeyMapper.mapFlutterKeyEvent(
      event,
      alt: isAlt,
      ctrl: isCtrl,
      shift: isShift,
      meta: isMeta,
    );

    if (pbKey != null) {
      if (conn != null) {
        // Direct zero-latency dispatch over WebSocket transport, matching RemoteCanvas
        conn.sendKeyEvent(pbKey);
      } else {
        bloc.add(RemoteSessionSendKey(
          event,
          alt: isAlt,
          ctrl: isCtrl,
          shift: isShift,
          meta: isMeta,
        ));
      }
    }

    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        canRequestFocus: true,
        onKeyEvent: _handleKeyEvent,
        child: MouseRegion(
          onEnter: (_) {
            if (!_isHovering) setState(() => _isHovering = true);
            if (!_focusNode.hasFocus) {
              _focusNode.requestFocus();
            }
          },
          onHover: (_) {
            if (!_isHovering) setState(() => _isHovering = true);
            if (!_focusNode.hasFocus) {
              _focusNode.requestFocus();
            }
          },
          onExit: (_) {
            if (_isHovering) setState(() => _isHovering = false);
          },
          child: Listener(
            onPointerDown: (_) {
              if (!_focusNode.hasFocus) {
                _focusNode.requestFocus();
              }
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
