import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/encrypted_storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/floating_session_model.dart';
import '../../data/services/file_transfer_service.dart';
import '../../data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';
import 'chat_panel.dart';
import 'password_dialog.dart';
import 'remote_canvas.dart';
import 'remote_input_handler.dart';
import 'remote_toolbar.dart';
import 'web_input_helper.dart';

/// Complete draggable, resizable floating remote desktop window widget.
class FloatingRemoteWindow extends StatefulWidget {
  final FloatingSessionModel session;

  const FloatingRemoteWindow({
    super.key,
    required this.session,
  });

  @override
  State<FloatingRemoteWindow> createState() => _FloatingRemoteWindowState();
}

class _FloatingRemoteWindowState extends State<FloatingRemoteWindow> {
  bool _isChatOpen = false;
  bool _isDraggingFile = false;
  bool _hasSavedPassword = false;

  List<StreamSubscription> _dragSubs = [];
  StreamSubscription<FileTransferProgress>? _uploadProgressSub;
  FileTransferProgress? _currentUploadProgress;

  @override
  void initState() {
    super.initState();
    _checkSavedPassword();

    if (kIsWeb) {
      _dragSubs = listenDragAndDrop(
        onDragStateChanged: (isDragging) {
          if (mounted && _isDraggingFile != isDragging) {
            setState(() => _isDraggingFile = isDragging);
          }
        },
        onFileDropped: (filename, bytes) {
          _handleDroppedFile(filename, bytes);
        },
      );
    }
  }

  @override
  void dispose() {
    for (final s in _dragSubs) {
      s.cancel();
    }
    _uploadProgressSub?.cancel();
    super.dispose();
  }

  void _checkSavedPassword() async {
    final cleanId = widget.session.peerId;
    final storage = getIt<EncryptedStorageService>();
    try {
      final pwd = await storage.getString('remote_pwd_$cleanId');
      if (pwd != null && pwd.isNotEmpty && mounted) {
        setState(() => _hasSavedPassword = true);
      }
    } catch (_) {}
  }

  void _handleDroppedFile(String filename, Uint8List bytes) async {
    final bloc = widget.session.bloc;
    if (bloc.connection == null || !bloc.state.isConnected) {
      if (mounted) {
        AppToast.warning(context,
            title: 'Chưa kết nối',
            description: 'Vui lòng kết nối máy trạm trước khi kéo thả tệp');
      }
      return;
    }

    widget.session.fileTransferService ??=
        FileTransferService(bloc.connection!);
    _uploadProgressSub?.cancel();
    _uploadProgressSub =
        widget.session.fileTransferService!.progressStream.listen((prog) {
      if (mounted) {
        setState(() => _currentUploadProgress = prog);
        if (prog.isCompleted || prog.error != null) {
          Future.delayed(const Duration(seconds: 3), () {
            if (mounted) setState(() => _currentUploadProgress = null);
          });
        }
      }
    });

    const targetPath = 'C:\\Users\\Public\\Desktop';
    if (mounted) {
      AppToast.info(context,
          title: 'Đang tải tệp lên...',
          description: 'Đang gửi $filename sang máy từ xa');
    }
    try {
      await widget.session.fileTransferService!
          .uploadFile(targetPath, filename, bytes);
      if (mounted) {
        AppToast.success(context,
            title: 'Tải tệp thành công',
            description: 'Đã gửi $filename vào $targetPath');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi tải tệp', description: '$e');
      }
    }
  }

  void _handlePasswordSubmit(
      String peerId, String password, bool remember) async {
    final cleanId = peerId.replaceAll(' ', '').trim();
    final storage = getIt<EncryptedStorageService>();

    if (remember) {
      await storage.setString('remote_pwd_$cleanId', password);
      if (mounted) {
        setState(() => _hasSavedPassword = true);
      }
    } else {
      await storage.remove('remote_pwd_$cleanId');
      if (mounted) {
        setState(() => _hasSavedPassword = false);
      }
    }

    widget.session.bloc.add(RemoteSessionSubmitPassword(password));
  }

  void _handleForgetSavedPassword(String peerId) async {
    final cleanId = peerId.replaceAll(' ', '').trim();
    final storage = getIt<EncryptedStorageService>();

    await storage.remove('remote_pwd_$cleanId');

    if (mounted) {
      setState(() => _hasSavedPassword = false);
      AppToast.info(
        context,
        title: 'Đã xóa mật khẩu',
        description: 'Đã xóa mật khẩu đã lưu cho thiết bị $cleanId',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.session.isMinimized) {
      return const SizedBox.shrink();
    }

    final colors = AppColors.of(context);
    final manager = getIt<FloatingSessionManager>();

    Widget windowContent = BlocProvider.value(
      value: widget.session.bloc,
      child: BlocConsumer<RemoteSessionBloc, RemoteSessionState>(
        listener: (context, state) {
          if (state.errorMessage != null && state.errorMessage!.isNotEmpty) {
            AppToast.error(context,
                title: 'Lỗi kết nối (${widget.session.peerId})',
                description: state.errorMessage!);
            widget.session.bloc.add(const RemoteSessionClearErrorMessage());
          }
          if (state.notificationMessage != null &&
              state.notificationMessage!.isNotEmpty) {
            final msg = state.notificationMessage!;
            switch (state.notificationType) {
              case 'warning':
                AppToast.warning(context, title: 'Cảnh báo', description: msg);
                break;
              case 'error':
                AppToast.error(context, title: 'Lỗi', description: msg);
                break;
              case 'info':
              default:
                AppToast.info(context, title: 'Hệ thống', description: msg);
                break;
            }
            widget.session.bloc.add(const RemoteSessionClearNotification());
          }
        },
        builder: (context, state) {
          final isConnected = state.isConnected;

          return Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: widget.session.isMaximized
                  ? BorderRadius.zero
                  : BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(
                color: colors.border,
                width: 1,
              ),
              boxShadow: widget.session.isMaximized
                  ? null
                  : AppDesignTokens.floatingShadow(colors.isDark),
            ),
            child: ClipRRect(
              borderRadius: widget.session.isMaximized
                  ? BorderRadius.zero
                  : BorderRadius.circular(AppDesignTokens.radiusCard - 1),
              child: Stack(
                children: [
                  Column(
                    children: [
                      // Window Title Bar (Draggable)
                      _buildTitleBar(context, state, colors, manager),

                      // Remote Toolbar
                      RemoteToolbar(
                        onEndSession: () =>
                            manager.closeSession(widget.session.sessionId),
                        onToggleChat: () =>
                            setState(() => _isChatOpen = !_isChatOpen),
                        isChatOpen: _isChatOpen,
                      ),

                      // Main Canvas Area
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(
                              child: isConnected
                                  ? const RemoteInputHandler(
                                      child: RemoteCanvas())
                                  : _buildConnectingOrDisconnectedView(
                                      context, state, colors),
                            ),
                            if (_isChatOpen && isConnected)
                              ChatPanel(
                                onClose: () =>
                                    setState(() => _isChatOpen = false),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Password Dialog Overlay
                  if (state.isPasswordRequired)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black54,
                        child: Center(
                          child: PasswordDialog(
                            peerId: state.peerId ?? widget.session.peerId,
                            errorMessage: state.errorMessage,
                            hasSavedPassword: _hasSavedPassword,
                            onSubmitted: (password, remember) =>
                                _handlePasswordSubmit(
                              state.peerId ?? widget.session.peerId,
                              password,
                              remember,
                            ),
                            onForgetSavedPassword: () =>
                                _handleForgetSavedPassword(
                              state.peerId ?? widget.session.peerId,
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Drag and Drop Overlay
                  if (_isDraggingFile && isConnected)
                    Positioned.fill(
                      child: Container(
                        color: colors.primary.withValues(alpha: 0.15),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 20),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(
                                  AppDesignTokens.radiusCard),
                              border:
                                  Border.all(color: colors.primary, width: 1.5),
                              boxShadow:
                                  AppDesignTokens.floatingShadow(colors.isDark),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.cloud_upload_rounded,
                                    color: colors.primary, size: 44),
                                const SizedBox(height: 12),
                                Text(
                                  'Thả tập tin vào đây',
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Tệp sẽ được truyền sang Desktop máy từ xa',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Upload Progress Indicator
                  if (_currentUploadProgress != null)
                    Positioned(
                      bottom: 16,
                      right: 16,
                      child: Container(
                        width: 280,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colors.border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.2),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _currentUploadProgress!.isCompleted
                                      ? Icons.check_circle_rounded
                                      : _currentUploadProgress!.error != null
                                          ? Icons.error_rounded
                                          : Icons.upload_file_rounded,
                                  color: _currentUploadProgress!.isCompleted
                                      ? colors.success
                                      : _currentUploadProgress!.error != null
                                          ? AppColors.danger
                                          : colors.primary,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _currentUploadProgress!.filename,
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            LinearProgressIndicator(
                              value: _currentUploadProgress!.percentage,
                              backgroundColor: colors.surfaceDark,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                _currentUploadProgress!.isCompleted
                                    ? colors.success
                                    : colors.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Resize Handle at Bottom-Right Corner
                  if (!widget.session.isMaximized)
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: GestureDetector(
                        onPanUpdate: (details) {
                          manager.updateSize(
                            widget.session.sessionId,
                            Size(
                              widget.session.size.width + details.delta.dx,
                              widget.session.size.height + details.delta.dy,
                            ),
                          );
                        },
                        child: Container(
                          width: 20,
                          height: 20,
                          color: Colors.transparent,
                          alignment: Alignment.bottomRight,
                          child: Icon(
                            Icons.south_east_rounded,
                            size: 14,
                            color: colors.textMuted.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (widget.session.isMaximized) {
      return Positioned.fill(
        child: Listener(
          onPointerDown: (_) => manager.bringToFront(widget.session.sessionId),
          child: windowContent,
        ),
      );
    }

    return Positioned(
      left: widget.session.position.dx,
      top: widget.session.position.dy,
      width: widget.session.size.width,
      height: widget.session.size.height,
      child: Listener(
        onPointerDown: (_) => manager.bringToFront(widget.session.sessionId),
        child: windowContent,
      ),
    );
  }

  Widget _buildTitleBar(
    BuildContext context,
    RemoteSessionState state,
    AppColorPalette colors,
    FloatingSessionManager manager,
  ) {
    final isConnected = state.isConnected;
    final title =
        (state.peerInfo != null && state.peerInfo!.hostname.isNotEmpty)
            ? state.peerInfo!.hostname
            : widget.session.displayName;

    return GestureDetector(
      onDoubleTap: () =>
          manager.toggleMaximizeSession(widget.session.sessionId),
      onPanUpdate: (details) {
        if (!widget.session.isMaximized) {
          final newPos = widget.session.position + details.delta;
          final screenSize = MediaQuery.of(context).size;
          final clampedX = newPos.dx.clamp(
            0.0,
            (screenSize.width - 200).clamp(0.0, double.infinity),
          );
          final clampedY = newPos.dy.clamp(
            0.0,
            (screenSize.height - 60).clamp(0.0, double.infinity),
          );
          manager.updatePosition(
            widget.session.sessionId,
            Offset(clampedX, clampedY),
          );
        }
      },
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colors.surfaceDark,
          border: Border(bottom: BorderSide(color: colors.border, width: 1)),
        ),
        child: Row(
          children: [
            // OS / Device Icon
            Icon(
              Icons.desktop_windows_rounded,
              size: 16,
              color: isConnected ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: 8),

            // Hostname & Title
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: colors.border),
                    ),
                    child: Text(
                      widget.session.peerId,
                      style: TextStyle(
                        color: colors.primary,
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Window Controls
            // Pop-out / Standalone OS Window Button (Picture-in-Picture)
            _buildWindowButton(
              icon: Icons.open_in_new_rounded,
              tooltip: 'Tách thành Cửa sổ riêng ngoài Desktop (Pop-out / PIP)',
              color: colors.primary,
              onTap: () {
                openStandaloneWindow(
                  '/web-client?peer=${widget.session.peerId}',
                  name: 'bvdkkh_popout_${widget.session.peerId}',
                );
                manager.closeSession(widget.session.sessionId);
              },
            ),
            const SizedBox(width: 4),

            // Minimize Button (Crisp solid horizontal bar)
            Tooltip(
              message: 'Thu nhỏ xuống thanh Dock',
              child: InkWell(
                onTap: () => manager.minimizeSession(widget.session.sessionId),
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  child: Container(
                    width: 12,
                    height: 2.2,
                    decoration: BoxDecoration(
                      color: colors.textSecondary,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),

            // Maximize / Restore Button
            _buildWindowButton(
              icon: widget.session.isMaximized
                  ? Icons.filter_none_rounded
                  : Icons.crop_square_rounded,
              tooltip: widget.session.isMaximized ? 'Khôi phục' : 'Phóng to',
              color: colors.textSecondary,
              onTap: () =>
                  manager.toggleMaximizeSession(widget.session.sessionId),
            ),
            const SizedBox(width: 4),

            // Close Button
            _buildWindowButton(
              icon: Icons.close_rounded,
              tooltip: 'Đóng phiên kết nối',
              color: AppColors.danger,
              hoverColor: AppColors.danger.withValues(alpha: 0.15),
              onTap: () => manager.closeSession(widget.session.sessionId),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWindowButton({
    required IconData icon,
    required String tooltip,
    required Color color,
    Color? hoverColor,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        hoverColor: hoverColor,
        child: Padding(
          padding: const EdgeInsets.all(4.0),
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }

  Widget _buildConnectingOrDisconnectedView(
    BuildContext context,
    RemoteSessionState state,
    AppColorPalette colors,
  ) {
    final status = state.status;
    final isConnecting = status == ConnectionStatus.connectingRendezvous ||
        status == ConnectionStatus.connectingRelay ||
        status == ConnectionStatus.handshaking ||
        status == ConnectionStatus.authenticating ||
        status == ConnectionStatus.reconnecting;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isConnecting) ...[
            SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Đang kết nối tới ${widget.session.displayName}...',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _getStatusDescription(status),
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ] else ...[
            Icon(Icons.link_off_rounded, size: 48, color: colors.textMuted),
            const SizedBox(height: 14),
            Text(
              'Phiên điều khiển đã kết thúc',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () {
                final manager = getIt<FloatingSessionManager>();
                manager.openSession(
                  peerId: widget.session.peerId,
                  hostname: widget.session.hostname,
                );
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Kết nối lại'),
            ),
          ],
        ],
      ),
    );
  }

  String _getStatusDescription(ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.connectingRendezvous:
        return 'Đang liên hệ Rendezvous Server...';
      case ConnectionStatus.connectingRelay:
        return 'Đang thiết lập kênh WebSocket Relay...';
      case ConnectionStatus.handshaking:
        return 'Đang trao đổi khóa mã hóa NaCl...';
      case ConnectionStatus.authenticating:
        return 'Đang xác thực bảo mật...';
      case ConnectionStatus.reconnecting:
        return 'Đang thử kết nối lại...';
      default:
        return 'Đang xử lý...';
    }
  }
}
