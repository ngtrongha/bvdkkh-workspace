import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../../data/protocol/bvdkkh_remote_protocol.dart' show BvdkkhControlKey;
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';
import 'performance_hud_overlay.dart';
import 'web_input_helper.dart';
import 'whiteboard_layer.dart';

/// Geometry calculations for mapping local canvas coordinates to remote desktop coordinates.
class CanvasGeometry {
  final double scaleX;
  final double scaleY;
  final double offsetX;
  final double offsetY;
  final double renderedWidth;
  final double renderedHeight;
  final int displayWidth;
  final int displayHeight;
  final int displayX;
  final int displayY;

  const CanvasGeometry({
    required this.scaleX,
    required this.scaleY,
    required this.offsetX,
    required this.offsetY,
    required this.renderedWidth,
    required this.renderedHeight,
    required this.displayWidth,
    required this.displayHeight,
    required this.displayX,
    required this.displayY,
  });

  factory CanvasGeometry.calculate({
    required Size canvasSize,
    required int displayWidth,
    required int displayHeight,
    required int displayX,
    required int displayY,
    required String scaleMode,
  }) {
    final dw = displayWidth > 0 ? displayWidth : 1920;
    final dh = displayHeight > 0 ? displayHeight : 1080;
    final cw = canvasSize.width > 0 ? canvasSize.width : dw.toDouble();
    final ch = canvasSize.height > 0 ? canvasSize.height : dh.toDouble();

    double scaleX = 1.0;
    double scaleY = 1.0;
    double renderedW = dw.toDouble();
    double renderedH = dh.toDouble();
    double offsetX = 0.0;
    double offsetY = 0.0;

    if (scaleMode == 'stretch') {
      scaleX = cw / dw;
      scaleY = ch / dh;
      renderedW = cw;
      renderedH = ch;
      offsetX = 0.0;
      offsetY = 0.0;
    } else if (scaleMode == 'original') {
      scaleX = 1.0;
      scaleY = 1.0;
      renderedW = dw.toDouble();
      renderedH = dh.toDouble();
      offsetX = (cw - renderedW) / 2.0;
      offsetY = (ch - renderedH) / 2.0;
    } else {
      // 'fit' / 'contain' / adaptive view
      final s1 = cw / dw;
      final s2 = ch / dh;
      final scale = s1 < s2 ? s1 : s2;
      scaleX = scale;
      scaleY = scale;
      renderedW = dw * scale;
      renderedH = dh * scale;
      offsetX = (cw - renderedW) / 2.0;
      offsetY = (ch - renderedH) / 2.0;
    }

    return CanvasGeometry(
      scaleX: scaleX,
      scaleY: scaleY,
      offsetX: offsetX,
      offsetY: offsetY,
      renderedWidth: renderedW,
      renderedHeight: renderedH,
      displayWidth: dw,
      displayHeight: dh,
      displayX: displayX,
      displayY: displayY,
    );
  }

  Point<int>? toRemoteCoords(Offset localPosition, {bool isMouseDown = false}) {
    final relX = localPosition.dx - offsetX;
    final relY = localPosition.dy - offsetY;

    if (!isMouseDown) {
      // When not dragging, ignore hovering outside the rendered screen area
      if (relX < 0 ||
          relX > renderedWidth ||
          relY < 0 ||
          relY > renderedHeight) {
        return null;
      }
    }

    final clampedRelX = relX.clamp(0.0, renderedWidth);
    final clampedRelY = relY.clamp(0.0, renderedHeight);

    final normX = scaleX > 0
        ? (clampedRelX / scaleX).round().clamp(0, displayWidth - 1)
        : 0;
    final normY = scaleY > 0
        ? (clampedRelY / scaleY).round().clamp(0, displayHeight - 1)
        : 0;

    return Point<int>(normX + displayX, normY + displayY);
  }

  /// Maps remote desktop pixel coordinates back to local canvas coordinates.
  Offset toLocalCoords(int remoteX, int remoteY) {
    final clampedX = (remoteX - displayX).clamp(0, displayWidth);
    final clampedY = (remoteY - displayY).clamp(0, displayHeight);
    final localX = offsetX + (clampedX * scaleX);
    final localY = offsetY + (clampedY * scaleY);
    return Offset(localX, localY);
  }
}

class RemoteCanvas extends StatefulWidget {
  const RemoteCanvas({super.key});

  @override
  State<RemoteCanvas> createState() => _RemoteCanvasState();
}

class _RemoteCanvasState extends State<RemoteCanvas> {
  int _lastPressedButton = 1; // Default Left button (1)
  bool _isMouseDown = false;
  int _lastX = -1;
  int _lastY = -1;
  StreamSubscription? _contextMenuSubscription;
  StreamSubscription? _zoomPreventionSubscription;

  // --- Smart Mobile Touch Gestures & Trackpad Engine State ---
  final Map<int, Offset> _activePointers = {};
  Timer? _longPressTimer;
  Timer? _feedbackFadeTimer;
  Offset? _touchDownLocalPos;
  DateTime? _lastTapTime;
  Offset? _lastTapPos;
  bool _isTouchDragging = false;
  bool _isLongPressFired = false;
  bool _isTwoFingerScrolling = false;
  Offset? _lastTwoFingerCenter;
  double _twoFingerScrollAccumulatorY = 0.0;
  double _twoFingerScrollAccumulatorX = 0.0;

  // Trackpad Mode State
  Offset _virtualCursorRemotePos = const Offset(960, 540);
  Offset? _lastTrackpadTouchPos;

  // Canvas Viewport & Zoom Controller
  final TransformationController _transformationController =
      TransformationController();

  // Visual touch feedback ripple/pulse
  Offset? _feedbackPos;
  bool _feedbackIsRightClick = false;

  @override
  void initState() {
    super.initState();
    _contextMenuSubscription = preventContextMenu();
    _zoomPreventionSubscription = preventBrowserZoom();
    applyMobileTouchOptimizations();
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _feedbackFadeTimer?.cancel();
    _contextMenuSubscription?.cancel();
    _zoomPreventionSubscription?.cancel();
    _transformationController.dispose();
    super.dispose();
  }

  void _handleWheelZoom(
    Offset localPosition,
    double scrollDeltaY,
    Size viewportSize,
    String scaleMode,
  ) {
    if (scrollDeltaY == 0) return;

    final currentMatrix = _transformationController.value;
    final currentScale = currentMatrix.getMaxScaleOnAxis();

    // scrollDeltaY > 0: wheel down (zoom out), scrollDeltaY < 0: wheel up (zoom in)
    final scaleChange = math.exp(-scrollDeltaY / 200.0);
    final targetScale = (currentScale * scaleChange).clamp(1.0, 4.0);

    if ((targetScale - currentScale).abs() < 1e-4) return;

    if (targetScale <= 1.05) {
      _transformationController.value = Matrix4.identity();
      return;
    }

    final currentTx = currentMatrix.storage[12];
    final currentTy = currentMatrix.storage[13];

    // Scene coordinate under the pointer before zoom
    final sceneX = (localPosition.dx - currentTx) / currentScale;
    final sceneY = (localPosition.dy - currentTy) / currentScale;

    // Translation needed to keep scene coordinate invariant under pointer
    double newTx = localPosition.dx - (targetScale * sceneX);
    double newTy = localPosition.dy - (targetScale * sceneY);

    if (scaleMode != 'original' &&
        viewportSize.width > 0 &&
        viewportSize.height > 0) {
      final minTx = (1.0 - targetScale) * viewportSize.width;
      final minTy = (1.0 - targetScale) * viewportSize.height;
      newTx = newTx.clamp(minTx, 0.0);
      newTy = newTy.clamp(minTy, 0.0);
    }

    final matrix = Matrix4.identity();
    matrix.storage[0] = targetScale;
    matrix.storage[5] = targetScale;
    matrix.storage[12] = newTx;
    matrix.storage[13] = newTy;
    _transformationController.value = matrix;
  }

  void _zoomIn() {
    final current = _transformationController.value;
    final scale = current.getMaxScaleOnAxis();
    if (scale < 3.5) {
      final nextScale = (scale * 1.35).clamp(1.0, 4.0);
      _transformationController.value =
          Matrix4.diagonal3Values(nextScale, nextScale, 1.0);
    }
  }

  void _zoomOut() {
    final current = _transformationController.value;
    final scale = current.getMaxScaleOnAxis();
    if (scale > 1.0) {
      final nextScale = (scale / 1.35).clamp(1.0, 4.0);
      if (nextScale <= 1.05) {
        _transformationController.value = Matrix4.identity();
      } else {
        _transformationController.value =
            Matrix4.diagonal3Values(nextScale, nextScale, 1.0);
      }
    }
  }

  void _resetZoom() {
    _transformationController.value = Matrix4.identity();
  }

  void _triggerVisualFeedback(Offset pos, {required bool isRightClick}) {
    if (!mounted) return;
    setState(() {
      _feedbackPos = pos;
      _feedbackIsRightClick = isRightClick;
    });
    _feedbackFadeTimer?.cancel();
    _feedbackFadeTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _feedbackPos != null) {
        setState(() => _feedbackPos = null);
      }
    });
  }

  List<BvdkkhControlKey> _getKeyboardModifiers() {
    final hw = HardwareKeyboard.instance;
    final modifiers = <BvdkkhControlKey>[];
    if (hw.isAltPressed) modifiers.add(BvdkkhControlKey.alt);
    if (hw.isControlPressed) modifiers.add(BvdkkhControlKey.control);
    if (hw.isShiftPressed) modifiers.add(BvdkkhControlKey.shift);
    if (hw.isMetaPressed) modifiers.add(BvdkkhControlKey.meta);
    return modifiers;
  }

  void _sendPointerEventAtRemoteCoords(
    BuildContext context,
    int finalX,
    int finalY, {
    required int mask,
    bool force = false,
  }) {
    final evtType = mask & 0x7;
    // Deduplicate consecutive move events to avoid WebSocket bandwidth waste
    if (!force && evtType == 0 && finalX == _lastX && finalY == _lastY) {
      return;
    }
    _lastX = finalX;
    _lastY = finalY;

    final bloc = context.read<RemoteSessionBloc>();
    final modifiers = _getKeyboardModifiers();

    if (bloc.connection != null) {
      bloc.connection!.sendMouseEvent(
        mask: mask,
        x: finalX,
        y: finalY,
        modifiers: modifiers,
      );
    } else {
      bloc.add(RemoteSessionSendMouse(
        mask: mask,
        x: finalX,
        y: finalY,
        modifiers: modifiers,
      ));
    }
  }

  void _sendPointerEvent(
    BuildContext context,
    Offset localPosition,
    CanvasGeometry geometry, {
    required int mask,
    bool force = false,
  }) {
    final scenePos = _transformationController.toScene(localPosition);
    final coords = geometry.toRemoteCoords(scenePos,
        isMouseDown: _isMouseDown || _isTouchDragging);
    if (coords == null) return;

    final finalX = coords.x;
    final finalY = coords.y;

    _sendPointerEventAtRemoteCoords(
      context,
      finalX,
      finalY,
      mask: mask,
      force: force,
    );
  }

  int _extractButton(int buttons) {
    if (buttons & kSecondaryMouseButton != 0) {
      return 2; // Right (MOUSE_BUTTON_RIGHT)
    } else if (buttons & kMiddleMouseButton != 0) {
      return 4; // Middle / Wheel (MOUSE_BUTTON_WHEEL)
    } else if (buttons & kBackMouseButton != 0) {
      return 8; // Back
    } else if (buttons & kForwardMouseButton != 0) {
      return 16; // Forward
    }
    return 1; // Left (MOUSE_BUTTON_LEFT)
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
      builder: (context, state) {
        final frame = state.currentFrame;
        final display = state.peerInfo?.activeDisplay;
        final remoteW = display?.width ?? frame?.width ?? 1920;
        final remoteH = display?.height ?? frame?.height ?? 1080;
        final displayX = display?.x ?? 0;
        final displayY = display?.y ?? 0;
        final scaleMode = state.scaleMode;
        final currentImage = frame?.image;

        Widget canvasWidget = LayoutBuilder(
          builder: (context, constraints) {
            final canvasSize =
                Size(constraints.maxWidth, constraints.maxHeight);

            // Compute exact pixel geometry matching paint and input
            final geometry = CanvasGeometry.calculate(
              canvasSize: canvasSize,
              displayWidth: currentImage != null ? currentImage.width : remoteW,
              displayHeight:
                  currentImage != null ? currentImage.height : remoteH,
              displayX: displayX,
              displayY: displayY,
              scaleMode: scaleMode,
            );

            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerHover: (PointerHoverEvent event) {
                if (event.kind == PointerDeviceKind.mouse) {
                  _sendPointerEvent(context, event.localPosition, geometry,
                      mask: 0);
                }
              },
              onPointerDown: (PointerDownEvent event) {
                if (event.kind == PointerDeviceKind.mouse) {
                  // --- Desktop Physical Mouse Handling ---
                  final button = _extractButton(event.buttons);
                  _lastPressedButton = button;
                  _isMouseDown = true;

                  _sendPointerEvent(
                    context,
                    event.localPosition,
                    geometry,
                    mask: 0, // MOUSE_TYPE_MOVE
                    force: true,
                  );

                  final mask = (button << 3) | 1; // MOUSE_TYPE_DOWN
                  _sendPointerEvent(
                    context,
                    event.localPosition,
                    geometry,
                    mask: mask,
                    force: true,
                  );
                } else {
                  // --- Mobile Touch Gestures & Trackpad Engine ---
                  _activePointers[event.pointer] = event.localPosition;

                  if (state.isTrackpadMode) {
                    // --- Trackpad Mode Input Handling ---
                    if (_activePointers.length == 1) {
                      _touchDownLocalPos = event.localPosition;
                      _lastTrackpadTouchPos = event.localPosition;
                      _isTouchDragging = false;
                      _isLongPressFired = false;
                      _isTwoFingerScrolling = false;

                      // Long press (450ms) fires Right Click at virtual cursor position
                      _longPressTimer?.cancel();
                      _longPressTimer =
                          Timer(const Duration(milliseconds: 450), () {
                        if (!mounted ||
                            _activePointers.length != 1 ||
                            _touchDownLocalPos == null) {
                          return;
                        }
                        _isLongPressFired = true;
                        HapticFeedback.mediumImpact();
                        final localPos = geometry.toLocalCoords(
                          _virtualCursorRemotePos.dx.toInt(),
                          _virtualCursorRemotePos.dy.toInt(),
                        );
                        _triggerVisualFeedback(localPos, isRightClick: true);

                        final bloc = context.read<RemoteSessionBloc>();
                        final mods = _getKeyboardModifiers();
                        final rx = _virtualCursorRemotePos.dx.toInt();
                        final ry = _virtualCursorRemotePos.dy.toInt();

                        if (bloc.connection != null) {
                          bloc.connection!.sendMouseClick(
                            button: 2, // Right Click
                            x: rx,
                            y: ry,
                            modifiers: mods,
                          );
                        } else {
                          bloc.add(RemoteSessionSendMouseClick(
                            button: 2,
                            x: rx,
                            y: ry,
                            modifiers: mods,
                          ));
                        }
                      });
                    } else if (_activePointers.length >= 2) {
                      _longPressTimer?.cancel();
                      _isTwoFingerScrolling = true;
                      final pts = _activePointers.values.take(2).toList();
                      _lastTwoFingerCenter = Offset(
                        (pts[0].dx + pts[1].dx) / 2.0,
                        (pts[0].dy + pts[1].dy) / 2.0,
                      );
                      _twoFingerScrollAccumulatorY = 0.0;
                      _twoFingerScrollAccumulatorX = 0.0;
                    }
                  } else {
                    // --- Direct Touch Mode Handling ---
                    if (_activePointers.length == 1) {
                      _touchDownLocalPos = event.localPosition;
                      _isTouchDragging = false;
                      _isLongPressFired = false;
                      _isTwoFingerScrolling = false;
                      _twoFingerScrollAccumulatorY = 0.0;
                      _twoFingerScrollAccumulatorX = 0.0;

                      // Move remote cursor immediately to touch point
                      _sendPointerEvent(
                        context,
                        event.localPosition,
                        geometry,
                        mask: 0,
                        force: true,
                      );

                      // Start 450ms Long Press timer for Right-Click
                      _longPressTimer?.cancel();
                      _longPressTimer =
                          Timer(const Duration(milliseconds: 450), () {
                        if (!mounted ||
                            _activePointers.length != 1 ||
                            _isTouchDragging ||
                            _touchDownLocalPos == null) {
                          return;
                        }
                        _isLongPressFired = true;
                        HapticFeedback.mediumImpact();
                        _triggerVisualFeedback(_touchDownLocalPos!,
                            isRightClick: true);

                        final scenePos = _transformationController
                            .toScene(_touchDownLocalPos!);
                        final coords = geometry.toRemoteCoords(
                          scenePos,
                          isMouseDown: true,
                        );
                        if (coords != null) {
                          final bloc = context.read<RemoteSessionBloc>();
                          final mods = _getKeyboardModifiers();
                          if (bloc.connection != null) {
                            bloc.connection!.sendMouseClick(
                              button: 2, // Right Click
                              x: coords.x,
                              y: coords.y,
                              modifiers: mods,
                            );
                          } else {
                            bloc.add(RemoteSessionSendMouseClick(
                              button: 2,
                              x: coords.x,
                              y: coords.y,
                              modifiers: mods,
                            ));
                          }
                        }
                      });
                    } else if (_activePointers.length >= 2) {
                      // 2-finger detected: Cancel long press & any 1-finger drag
                      _longPressTimer?.cancel();
                      if (_isTouchDragging) {
                        _sendPointerEvent(
                          context,
                          event.localPosition,
                          geometry,
                          mask: (1 << 3) | 2, // Left UP
                          force: true,
                        );
                        _isTouchDragging = false;
                      }

                      _isTwoFingerScrolling = true;
                      final pts = _activePointers.values.take(2).toList();
                      _lastTwoFingerCenter = Offset(
                        (pts[0].dx + pts[1].dx) / 2.0,
                        (pts[0].dy + pts[1].dy) / 2.0,
                      );
                      _twoFingerScrollAccumulatorY = 0.0;
                      _twoFingerScrollAccumulatorX = 0.0;
                    }
                  }
                }
              },
              onPointerMove: (PointerMoveEvent event) {
                if (event.kind == PointerDeviceKind.mouse) {
                  _sendPointerEvent(context, event.localPosition, geometry,
                      mask: 0);
                } else {
                  _activePointers[event.pointer] = event.localPosition;

                  if (state.isTrackpadMode) {
                    // --- Trackpad Relative Cursor Movement ---
                    if (_activePointers.length == 1) {
                      if (_lastTrackpadTouchPos != null) {
                        final delta =
                            event.localPosition - _lastTrackpadTouchPos!;
                        _lastTrackpadTouchPos = event.localPosition;

                        if (_touchDownLocalPos != null &&
                            (event.localPosition - _touchDownLocalPos!)
                                    .distance >
                                10.0) {
                          _longPressTimer?.cancel();
                        }

                        final maxW =
                            (currentImage?.width ?? remoteW).toDouble();
                        final maxH =
                            (currentImage?.height ?? remoteH).toDouble();
                        final nextX =
                            (_virtualCursorRemotePos.dx + delta.dx * 1.5)
                                .clamp(0.0, maxW - 1);
                        final nextY =
                            (_virtualCursorRemotePos.dy + delta.dy * 1.5)
                                .clamp(0.0, maxH - 1);
                        _virtualCursorRemotePos = Offset(nextX, nextY);

                        _sendPointerEventAtRemoteCoords(
                          context,
                          nextX.toInt(),
                          nextY.toInt(),
                          mask: _isMouseDown ? ((1 << 3) | 1) : 0,
                        );
                        setState(() {});
                      }
                    } else if (_activePointers.length >= 2 &&
                        _isTwoFingerScrolling) {
                      final pts = _activePointers.values.take(2).toList();
                      final currentCenter = Offset(
                        (pts[0].dx + pts[1].dx) / 2.0,
                        (pts[0].dy + pts[1].dy) / 2.0,
                      );

                      if (_lastTwoFingerCenter != null) {
                        final deltaY =
                            currentCenter.dy - _lastTwoFingerCenter!.dy;
                        final deltaX =
                            currentCenter.dx - _lastTwoFingerCenter!.dx;

                        _twoFingerScrollAccumulatorY += deltaY;
                        _twoFingerScrollAccumulatorX += deltaX;

                        const threshold = 18.0;
                        int scrollY = 0;
                        int scrollX = 0;

                        while (
                            _twoFingerScrollAccumulatorY.abs() >= threshold) {
                          if (_twoFingerScrollAccumulatorY > 0) {
                            scrollY += 1;
                            _twoFingerScrollAccumulatorY -= threshold;
                          } else {
                            scrollY -= 1;
                            _twoFingerScrollAccumulatorY += threshold;
                          }
                        }

                        while (
                            _twoFingerScrollAccumulatorX.abs() >= threshold) {
                          if (_twoFingerScrollAccumulatorX > 0) {
                            scrollX += 1;
                            _twoFingerScrollAccumulatorX -= threshold;
                          } else {
                            scrollX -= 1;
                            _twoFingerScrollAccumulatorX += threshold;
                          }
                        }

                        if (scrollX != 0 || scrollY != 0) {
                          final bloc = context.read<RemoteSessionBloc>();
                          final mods = _getKeyboardModifiers();
                          if (bloc.connection != null) {
                            bloc.connection!.sendMouseWheel(
                              scrollX: scrollX,
                              scrollY: scrollY,
                              modifiers: mods,
                            );
                          } else {
                            bloc.add(RemoteSessionSendMouseWheelDelta(
                              deltaX: scrollX,
                              deltaY: scrollY,
                              modifiers: mods,
                            ));
                          }
                        }
                      }
                      _lastTwoFingerCenter = currentCenter;
                    }
                  } else {
                    // --- Direct Touch Mode Movement ---
                    if (_activePointers.length == 1) {
                      if (_isLongPressFired) return;

                      if (_touchDownLocalPos != null) {
                        final dist = (event.localPosition - _touchDownLocalPos!)
                            .distance;
                        if (dist > 14.0) {
                          // Movement exceeded threshold -> Cancel long press
                          _longPressTimer?.cancel();

                          if (!_isTouchDragging) {
                            _isTouchDragging = true;
                            // Send Left Mouse DOWN to start drag selection / moving
                            _sendPointerEvent(
                              context,
                              _touchDownLocalPos!,
                              geometry,
                              mask: (1 << 3) | 1,
                              force: true,
                            );
                          }
                          // Send move event
                          _sendPointerEvent(
                            context,
                            event.localPosition,
                            geometry,
                            mask: 0,
                          );
                        }
                      }
                    } else if (_activePointers.length >= 2 &&
                        _isTwoFingerScrolling) {
                      // Two-Finger Scroll Wheel Emulation
                      final pts = _activePointers.values.take(2).toList();
                      final currentCenter = Offset(
                        (pts[0].dx + pts[1].dx) / 2.0,
                        (pts[0].dy + pts[1].dy) / 2.0,
                      );

                      if (_lastTwoFingerCenter != null) {
                        final deltaY =
                            currentCenter.dy - _lastTwoFingerCenter!.dy;
                        final deltaX =
                            currentCenter.dx - _lastTwoFingerCenter!.dx;

                        _twoFingerScrollAccumulatorY += deltaY;
                        _twoFingerScrollAccumulatorX += deltaX;

                        const threshold = 20.0;
                        int scrollY = 0;
                        int scrollX = 0;

                        while (
                            _twoFingerScrollAccumulatorY.abs() >= threshold) {
                          if (_twoFingerScrollAccumulatorY > 0) {
                            scrollY += 1; // Drag down -> scroll up
                            _twoFingerScrollAccumulatorY -= threshold;
                          } else {
                            scrollY -= 1; // Drag up -> scroll down
                            _twoFingerScrollAccumulatorY += threshold;
                          }
                        }

                        while (
                            _twoFingerScrollAccumulatorX.abs() >= threshold) {
                          if (_twoFingerScrollAccumulatorX > 0) {
                            scrollX += 1; // Drag right -> scroll left
                            _twoFingerScrollAccumulatorX -= threshold;
                          } else {
                            scrollX -= 1; // Drag left -> scroll right
                            _twoFingerScrollAccumulatorX += threshold;
                          }
                        }

                        if (scrollX != 0 || scrollY != 0) {
                          final bloc = context.read<RemoteSessionBloc>();
                          final mods = _getKeyboardModifiers();
                          if (bloc.connection != null) {
                            bloc.connection!.sendMouseWheel(
                              scrollX: scrollX,
                              scrollY: scrollY,
                              modifiers: mods,
                            );
                          } else {
                            bloc.add(RemoteSessionSendMouseWheelDelta(
                              deltaX: scrollX,
                              deltaY: scrollY,
                              modifiers: mods,
                            ));
                          }
                        }
                      }
                      _lastTwoFingerCenter = currentCenter;
                    }
                  }
                }
              },
              onPointerUp: (PointerUpEvent event) {
                if (event.kind == PointerDeviceKind.mouse) {
                  final button = _lastPressedButton;
                  _isMouseDown = false;
                  final mask = (button << 3) | 2; // MOUSE_TYPE_UP
                  _sendPointerEvent(
                    context,
                    event.localPosition,
                    geometry,
                    mask: mask,
                    force: true,
                  );
                } else {
                  _activePointers.remove(event.pointer);

                  if (_activePointers.isEmpty) {
                    _longPressTimer?.cancel();

                    if (_isTwoFingerScrolling) {
                      _isTwoFingerScrolling = false;
                      _lastTwoFingerCenter = null;
                      return;
                    }

                    if (_isLongPressFired) {
                      _isLongPressFired = false;
                      return;
                    }

                    if (state.isTrackpadMode) {
                      // --- Trackpad Tap (Single Tap or Double Tap) ---
                      final dist = _touchDownLocalPos != null
                          ? (event.localPosition - _touchDownLocalPos!).distance
                          : 0.0;
                      if (dist < 10.0) {
                        final now = DateTime.now();
                        final isDoubleTap = _lastTapTime != null &&
                            now.difference(_lastTapTime!).inMilliseconds < 350;
                        _lastTapTime = now;

                        final localPos = geometry.toLocalCoords(
                          _virtualCursorRemotePos.dx.toInt(),
                          _virtualCursorRemotePos.dy.toInt(),
                        );
                        _triggerVisualFeedback(localPos, isRightClick: false);

                        final bloc = context.read<RemoteSessionBloc>();
                        final mods = _getKeyboardModifiers();
                        final rx = _virtualCursorRemotePos.dx.toInt();
                        final ry = _virtualCursorRemotePos.dy.toInt();

                        if (isDoubleTap) {
                          if (bloc.connection != null) {
                            bloc.connection!.sendMouseClick(
                              button: 1,
                              x: rx,
                              y: ry,
                              modifiers: mods,
                            );
                            Future.delayed(const Duration(milliseconds: 50),
                                () {
                              bloc.connection?.sendMouseClick(
                                button: 1,
                                x: rx,
                                y: ry,
                                modifiers: mods,
                              );
                            });
                          } else {
                            bloc.add(RemoteSessionSendMouseClick(
                              button: 1,
                              x: rx,
                              y: ry,
                              modifiers: mods,
                            ));
                            Future.delayed(const Duration(milliseconds: 50),
                                () {
                              bloc.add(RemoteSessionSendMouseClick(
                                button: 1,
                                x: rx,
                                y: ry,
                                modifiers: mods,
                              ));
                            });
                          }
                          _lastTapTime = null;
                        } else {
                          if (bloc.connection != null) {
                            bloc.connection!.sendMouseClick(
                              button: 1,
                              x: rx,
                              y: ry,
                              modifiers: mods,
                            );
                          } else {
                            bloc.add(RemoteSessionSendMouseClick(
                              button: 1,
                              x: rx,
                              y: ry,
                              modifiers: mods,
                            ));
                          }
                        }
                      }
                      return;
                    }

                    if (_isTouchDragging) {
                      // End Left Drag & Drop
                      _sendPointerEvent(
                        context,
                        event.localPosition,
                        geometry,
                        mask: (1 << 3) | 2, // Left UP
                        force: true,
                      );
                      _isTouchDragging = false;
                      return;
                    }

                    // --- Direct Mode Clean Tap (Single Tap or Double Tap) ---
                    final now = DateTime.now();
                    final isDoubleTap = _lastTapTime != null &&
                        _lastTapPos != null &&
                        now.difference(_lastTapTime!).inMilliseconds < 350 &&
                        (event.localPosition - _lastTapPos!).distance < 25.0;

                    _lastTapTime = now;
                    _lastTapPos = event.localPosition;

                    _triggerVisualFeedback(event.localPosition,
                        isRightClick: false);

                    final scenePos =
                        _transformationController.toScene(event.localPosition);
                    final coords = geometry.toRemoteCoords(
                      scenePos,
                      isMouseDown: true,
                    );
                    if (coords != null) {
                      final bloc = context.read<RemoteSessionBloc>();
                      final mods = _getKeyboardModifiers();

                      if (isDoubleTap) {
                        // Double Click Sequence
                        if (bloc.connection != null) {
                          bloc.connection!.sendMouseClick(
                            button: 1,
                            x: coords.x,
                            y: coords.y,
                            modifiers: mods,
                          );
                          Future.delayed(const Duration(milliseconds: 50), () {
                            bloc.connection?.sendMouseClick(
                              button: 1,
                              x: coords.x,
                              y: coords.y,
                              modifiers: mods,
                            );
                          });
                        } else {
                          bloc.add(RemoteSessionSendMouseClick(
                            button: 1,
                            x: coords.x,
                            y: coords.y,
                            modifiers: mods,
                          ));
                          Future.delayed(const Duration(milliseconds: 50), () {
                            bloc.add(RemoteSessionSendMouseClick(
                              button: 1,
                              x: coords.x,
                              y: coords.y,
                              modifiers: mods,
                            ));
                          });
                        }
                        _lastTapTime = null;
                      } else {
                        // Single Left Click
                        if (bloc.connection != null) {
                          bloc.connection!.sendMouseClick(
                            button: 1,
                            x: coords.x,
                            y: coords.y,
                            modifiers: mods,
                          );
                        } else {
                          bloc.add(RemoteSessionSendMouseClick(
                            button: 1,
                            x: coords.x,
                            y: coords.y,
                            modifiers: mods,
                          ));
                        }
                      }
                    }
                  }
                }
              },
              onPointerCancel: (PointerCancelEvent event) {
                _activePointers.remove(event.pointer);
                _longPressTimer?.cancel();
                if (_isTouchDragging) {
                  _sendPointerEvent(
                    context,
                    event.localPosition,
                    geometry,
                    mask: (1 << 3) | 2,
                    force: true,
                  );
                  _isTouchDragging = false;
                }
                if (_activePointers.isEmpty) {
                  _isTwoFingerScrolling = false;
                  _lastTwoFingerCenter = null;
                  _isLongPressFired = false;
                }
              },
              onPointerSignal: (PointerSignalEvent event) {
                if (event is PointerScrollEvent) {
                  // Only zoom when holding Ctrl (or Meta on macOS)
                  final isZoomModifier =
                      HardwareKeyboard.instance.isControlPressed ||
                          HardwareKeyboard.instance.isMetaPressed;

                  if (isZoomModifier) {
                    _handleWheelZoom(
                      event.localPosition,
                      event.scrollDelta.dy,
                      canvasSize,
                      scaleMode,
                    );
                    return;
                  }

                  int scrollY = 0;
                  if (event.scrollDelta.dy > 0) {
                    scrollY = -1;
                  } else if (event.scrollDelta.dy < 0) {
                    scrollY = 1;
                  }

                  int scrollX = 0;
                  if (event.scrollDelta.dx > 0) {
                    scrollX = -1;
                  } else if (event.scrollDelta.dx < 0) {
                    scrollX = 1;
                  }

                  if (scrollX != 0 || scrollY != 0) {
                    final bloc = context.read<RemoteSessionBloc>();
                    final mods = _getKeyboardModifiers();
                    if (bloc.connection != null) {
                      bloc.connection!.sendMouseWheel(
                        scrollX: scrollX,
                        scrollY: scrollY,
                        modifiers: mods,
                      );
                    } else {
                      bloc.add(RemoteSessionSendMouseWheelDelta(
                        deltaX: scrollX,
                        deltaY: scrollY,
                        modifiers: mods,
                      ));
                    }
                  }
                }
              },
              child: Container(
                width: double.infinity,
                height: double.infinity,
                color: Colors.black,
                child: currentImage != null
                    ? CustomPaint(
                        painter: _VideoFramePainter(
                          image: currentImage,
                          geometry: geometry,
                          isMobile: ResponsiveUtils.isMobile(context),
                        ),
                      )
                    : (!state.isDecoderSupported
                        ? Center(
                            child: Container(
                              padding: const EdgeInsets.all(24),
                              margin: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(16),
                                border:
                                    Border.all(color: const Color(0xFFE11D48)),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.videocam_off_outlined,
                                      color: Color(0xFFE11D48), size: 48),
                                  const SizedBox(height: 16),
                                  const Text(
                                    'Trình duyệt chưa hỗ trợ giải mã WebCodecs H264 qua HTTP',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Vui lòng truy cập qua HTTPS hoặc bật cờ cho phép WebCodecs trên HTTP:',
                                    style: TextStyle(
                                        color: Colors.white70, fontSize: 13),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  SelectableText(
                                    'chrome://flags/#unsafely-treat-insecure-origin-as-secure',
                                    style: TextStyle(
                                      color: const Color(0xFF38BDF8),
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          Clipboard.setData(const ClipboardData(
                                              text:
                                                  'chrome://flags/#unsafely-treat-insecure-origin-as-secure'));
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                  'Đã sao chép đường dẫn cấu hình Chrome Flag.'),
                                              duration: Duration(seconds: 2),
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.copy_rounded,
                                            size: 16),
                                        label: const Text('Copy link'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          )
                        : const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(
                                    color: Colors.white70),
                                SizedBox(height: 16),
                                Text(
                                  'Đang tải luồng hình ảnh từ máy trạm',
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 14),
                                ),
                              ],
                            ),
                          )),
              ),
            );
          },
        );

        // Wrap with InteractiveViewer for panning and programmatic zoom
        canvasWidget = InteractiveViewer(
          transformationController: _transformationController,
          constrained: scaleMode != 'original',
          scaleEnabled: false,
          panEnabled: true,
          minScale: 1.0,
          maxScale: 4.0,
          child: SizedBox(
            width: scaleMode == 'original' ? remoteW.toDouble() : null,
            height: scaleMode == 'original' ? remoteH.toDouble() : null,
            child: canvasWidget,
          ),
        );

        if (state.isWhiteboardActive) {
          canvasWidget = WhiteboardLayer(child: canvasWidget);
        }

        final isMobile = ResponsiveUtils.isMobile(context);

        return SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              canvasWidget,
              const PerformanceHudOverlay(),

              // Virtual Mouse Cursor (for Trackpad Mode & toggled cursor)
              if (state.showVirtualCursor || state.isTrackpadMode)
                _buildVirtualCursor(
                  CanvasGeometry.calculate(
                    canvasSize: MediaQuery.sizeOf(context),
                    displayWidth: frame?.width ?? remoteW,
                    displayHeight: frame?.height ?? remoteH,
                    displayX: displayX,
                    displayY: displayY,
                    scaleMode: scaleMode,
                  ),
                ),

              // Floating Zoom Controls Pill on Mobile
              if (isMobile)
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceDark.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: AppColors.border.withValues(alpha: 0.8)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.3),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_rounded, size: 18),
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                          tooltip: 'Thu nhỏ',
                          onPressed: _zoomOut,
                        ),
                        InkWell(
                          onTap: _resetZoom,
                          borderRadius: BorderRadius.circular(10),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 6, vertical: 4),
                            child: Text(
                              'Fit',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_rounded, size: 18),
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                          tooltip: 'Phóng to',
                          onPressed: _zoomIn,
                        ),
                      ],
                    ),
                  ),
                ),

              // Touch Ripple / Haptic Feedback Indicator
              if (_feedbackPos != null)
                Positioned(
                  left: _feedbackPos!.dx - 24,
                  top: _feedbackPos!.dy - 24,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _feedbackIsRightClick
                            ? const Color(0xFFF59E0B).withValues(alpha: 0.25)
                            : const Color(0xFF0284C7).withValues(alpha: 0.25),
                        border: Border.all(
                          color: _feedbackIsRightClick
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF38BDF8),
                          width: 2,
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          _feedbackIsRightClick
                              ? Icons.mouse_rounded
                              : Icons.touch_app_rounded,
                          size: 20,
                          color: _feedbackIsRightClick
                              ? const Color(0xFFF59E0B)
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildVirtualCursor(CanvasGeometry geometry) {
    final local = geometry.toLocalCoords(
      _virtualCursorRemotePos.dx.toInt(),
      _virtualCursorRemotePos.dy.toInt(),
    );

    return Positioned(
      left: local.dx,
      top: local.dy,
      child: IgnorePointer(
        child: Transform.translate(
          offset: const Offset(-2, -2),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Stack(
              children: [
                Positioned(
                  left: 1,
                  top: 1,
                  child: Icon(
                    Icons.navigation_rounded,
                    size: 20,
                    color: Colors.black.withValues(alpha: 0.6),
                  ),
                ),
                const Icon(
                  Icons.navigation_rounded,
                  size: 20,
                  color: Colors.white,
                ),
                Positioned(
                  left: 3,
                  top: 3,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(
                      color: Color(0xFF0284C7),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoFramePainter extends CustomPainter {
  final ui.Image image;
  final CanvasGeometry geometry;
  final bool isMobile;

  _VideoFramePainter({
    required this.image,
    required this.geometry,
    this.isMobile = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final srcRect =
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dstRect = Rect.fromLTWH(
      geometry.offsetX,
      geometry.offsetY,
      geometry.renderedWidth,
      geometry.renderedHeight,
    );

    final paint = Paint()
      ..filterQuality = isMobile ? FilterQuality.medium : FilterQuality.high
      ..isAntiAlias = !isMobile;

    canvas.drawImageRect(image, srcRect, dstRect, paint);
  }

  @override
  bool shouldRepaint(covariant _VideoFramePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.geometry.renderedWidth != geometry.renderedWidth ||
        oldDelegate.geometry.renderedHeight != geometry.renderedHeight ||
        oldDelegate.geometry.offsetX != geometry.offsetX ||
        oldDelegate.geometry.offsetY != geometry.offsetY ||
        oldDelegate.isMobile != isMobile;
  }
}
