import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/security/encrypted_storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../../../auth/data/repositories/auth_repository.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../data/models/connection_models.dart';
import '../../data/services/file_transfer_service.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';
import '../widgets/chat_panel.dart';
import '../widgets/file_manager_dialog.dart';
import '../widgets/floating_quick_actions.dart';
import '../widgets/mobile_keyboard_bar.dart';
import '../widgets/password_dialog.dart';
import '../widgets/remote_canvas.dart';
import '../widgets/remote_input_handler.dart';
import '../widgets/remote_toolbar.dart';
import '../widgets/web_input_helper.dart';

class RemoteDesktopPage extends StatefulWidget {
  final String? peerId;

  const RemoteDesktopPage({super.key, this.peerId});

  @override
  State<RemoteDesktopPage> createState() => _RemoteDesktopPageState();
}

class _RemoteDesktopPageState extends State<RemoteDesktopPage> {
  final TextEditingController _targetIdController = TextEditingController();
  bool _isChatOpen = false;
  bool _isKeyboardOpen = false;
  bool _isDraggingFile = false;
  bool _hasSavedPassword = false;
  bool _hasShownOrientationHint = false;
  List<StreamSubscription> _dragSubs = [];
  StreamSubscription? _visibilitySub;
  StreamSubscription? _windowFocusSub;
  FileTransferService? _fileTransferService;
  StreamSubscription<FileTransferProgress>? _uploadProgressSub;
  FileTransferProgress? _currentUploadProgress;
  RemoteSessionBloc? _activeBloc;
  bool _closeTabAfterDisconnect = false;

  void _endSession(BuildContext context) {
    final bloc = context.read<RemoteSessionBloc>();
    if (bloc.state.status == ConnectionStatus.disconnected) {
      closeBrowserTab();
      return;
    }
    _closeTabAfterDisconnect = true;
    bloc.add(const RemoteSessionDisconnect());
  }

  @override
  void initState() {
    super.initState();
    if (widget.peerId != null && widget.peerId!.isNotEmpty) {
      _targetIdController.text = widget.peerId!;
    }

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

      _visibilitySub = listenTabVisibilityChange(() {
        if (mounted && (_activeBloc?.state.isConnected ?? false)) {
          _activeBloc?.add(const RemoteSessionRefresh());
        }
      });

      _windowFocusSub = listenWindowFocusChange((hasFocus) {
        if (hasFocus && mounted && (_activeBloc?.state.isConnected ?? false)) {
          _activeBloc?.add(const RemoteSessionRefresh());
        }
      });
    }
  }

  @override
  void dispose() {
    for (final s in _dragSubs) {
      s.cancel();
    }
    _visibilitySub?.cancel();
    _windowFocusSub?.cancel();
    _uploadProgressSub?.cancel();
    _fileTransferService?.dispose();
    _targetIdController.dispose();
    super.dispose();
  }

  void _handleDroppedFile(String filename, Uint8List bytes) async {
    final bloc = _activeBloc;
    if (bloc == null || bloc.connection == null || !bloc.state.isConnected) {
      if (mounted) {
        AppToast.warning(context,
            title: 'Chưa kết nối',
            description: 'Vui lòng kết nối máy trạm trước khi kéo thả tệp');
      }
      return;
    }

    _fileTransferService ??= FileTransferService(bloc.connection!);
    _uploadProgressSub?.cancel();
    _uploadProgressSub = _fileTransferService!.progressStream.listen((prog) {
      if (mounted) {
        setState(() {
          _currentUploadProgress = prog.isCompleted ? null : prog;
        });
      }
    });

    final isWin = bloc.state.peerInfo?.platform.toLowerCase() == 'windows';
    final targetPath = isWin ? r'C:\Users\Public\Desktop' : '/tmp';

    if (mounted) {
      AppToast.info(context,
          title: 'Đang tải tệp lên...',
          description: 'Đang gửi $filename sang máy từ xa');
    }
    try {
      await _fileTransferService!.uploadFile(targetPath, filename, bytes);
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

  void _startConnection(RemoteSessionBloc bloc, String rawId) async {
    _activeBloc = bloc;
    final cleanId = rawId.replaceAll(' ', '').trim();
    if (cleanId.isEmpty) return;

    // Request clipboard permission on web proactively during user click
    if (kIsWeb) {
      requestClipboardPermission();
    }

    // Resolve same-origin clean-room WS URLs if running on Web
    String rendezvousServer = '/ws/bvdkkh/signal';
    String relayServer = '/ws/bvdkkh/relay';

    if (kIsWeb) {
      final base = Uri.base;
      final proto = base.scheme == 'https' ? 'wss:' : 'ws:';
      final portSuffix = base.hasPort ? ':${base.port}' : '';
      rendezvousServer = '$proto//${base.host}$portSuffix/ws/bvdkkh/signal';
      relayServer = '$proto//${base.host}$portSuffix/ws/bvdkkh/relay';
    }

    // Retrieve current logged in admin user info
    String? myId;
    String? myName;
    final userInfoFuture = getIt<AuthRepository>()
        .getUserInfo()
        .catchError((Object _) => null);
    final autoPrivacyFuture = getIt<DeviceRepository>()
        .shouldAutoEnablePrivacyMode(cleanId)
        .catchError((Object _) => false);
    try {
      final userInfo = await userInfoFuture;
      if (userInfo != null &&
          !userInfo.hasPermission(AppPermissions.devicesControl)) {
        if (mounted) {
          AppToast.error(
            context,
            title: 'Không có quyền',
            description:
                'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị',
          );
        }
        return;
      }
      if (userInfo != null && userInfo.effectiveUsername.isNotEmpty) {
        myId = '${userInfo.effectiveUsername}-web';
        myName = userInfo.effectiveDisplayName;
      }
    } catch (_) {}

    // 1. Check local encrypted storage first for saved control password
    String? storedPassword;
    final storage = getIt<EncryptedStorageService>();
    try {
      storedPassword = await storage.getString('remote_pwd_$cleanId');
    } catch (_) {}

    final bool hasLocalPassword =
        storedPassword != null && storedPassword.isNotEmpty;
    if (mounted) {
      setState(() => _hasSavedPassword = hasLocalPassword);
    }

    // 3. Request short-lived JWT session token from backend before connecting.
    final tokenResult = await getIt<DeviceRepository>()
        .requestSessionToken(cleanId, mode: 'desktop');
    if (tokenResult['denied'] == true ||
        (tokenResult['session_token']?.toString() ?? '').isEmpty) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Không thể khởi tạo phiên',
          description: tokenResult['message']?.toString() ??
              'Không thể cấp token phiên kết nối cho thiết bị này',
        );
      }
      return;
    }

    final relaySessionId = tokenResult['session_id']?.toString();
    final sessionToken = tokenResult['session_token']?.toString();
    final autoAuthAllowed = tokenResult['auto_auth_allowed'] == true;
    if (!kIsWeb) {
      final endpoints = tokenResult['endpoints'];
      if (endpoints is Map && endpoints['lan_ws'] is String) {
        final lanWs = (endpoints['lan_ws'] as String).trim();
        if (lanWs.isNotEmpty) {
          final baseWs = lanWs.endsWith('/')
              ? lanWs.substring(0, lanWs.length - 1)
              : lanWs;
          rendezvousServer =
              baseWs.endsWith('/signal') ? baseWs : '$baseWs/signal';
          relayServer = baseWs.endsWith('/relay') ? baseWs : '$baseWs/relay';
        }
      }
    }

    final autoEnablePrivacyMode = await autoPrivacyFuture;

    final config = ConnectionConfig(
      peerId: cleanId,
      rendezvousServer: rendezvousServer,
      relayServer: relayServer,
      sessionId: relaySessionId,
      sessionToken: sessionToken,
      relayWsUrl: rendezvousServer,
      storedPassword: storedPassword,
      myId: myId,
      myName: myName,
      autoEnablePrivacyMode: autoEnablePrivacyMode,
      autoAuthAllowed: autoAuthAllowed,
    );

    bloc.add(RemoteSessionConnect(config));
  }

  void _handlePasswordSubmit(RemoteSessionBloc bloc, String peerId,
      String password, bool remember) async {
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

    bloc.add(RemoteSessionSubmitPassword(password));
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

  void _toggleChat() {
    if (ResponsiveUtils.isMobile(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => FractionallySizedBox(
          heightFactor: 0.75,
          child: BlocProvider.value(
            value: context.read<RemoteSessionBloc>(),
            child: ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
              child: ChatPanel(onClose: () => Navigator.pop(ctx)),
            ),
          ),
        ),
      );
    } else {
      setState(() => _isChatOpen = !_isChatOpen);
    }
  }

  void _showClipboardDialog(BuildContext context, AppColorPalette colors) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.content_paste_go_rounded,
                color: colors.primary, size: 22),
            const SizedBox(width: 10),
            Text('Gửi Clipboard sang máy từ xa',
                style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Nhập văn bản cần dán vào máy trạm từ xa:',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 4,
              autofocus: true,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Dán hoặc nhập nội dung tại đây...',
                hintStyle: TextStyle(color: colors.textSecondary),
                filled: true,
                fillColor: colors.surfaceDark,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.primary, width: 2),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Hủy', style: TextStyle(color: colors.textSecondary)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.primary,
              foregroundColor: colors.primaryButtonText,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: const Text('Gửi Clipboard'),
            onPressed: () {
              final text = controller.text;
              if (text.isNotEmpty) {
                context
                    .read<RemoteSessionBloc>()
                    .add(RemoteSessionSendClipboard(text));
                AppToast.success(context,
                    title: 'Đã gửi',
                    description: 'Đã cập nhật clipboard máy từ xa');
              }
              Navigator.pop(ctx);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isMobile = ResponsiveUtils.isMobile(context);

    return BlocProvider(
      create: (context) {
        final bloc = RemoteSessionBloc();
        if (widget.peerId != null && widget.peerId!.isNotEmpty) {
          _startConnection(bloc, widget.peerId!);
        }
        return bloc;
      },
      child: Builder(
        builder: (context) {
          return BlocConsumer<RemoteSessionBloc, RemoteSessionState>(
            listener: (context, state) {
              if (_closeTabAfterDisconnect &&
                  state.status == ConnectionStatus.disconnected) {
                _closeTabAfterDisconnect = false;
                closeBrowserTab();
                AppToast.info(context,
                    title: 'Phiên đã kết thúc',
                    description:
                        'Nếu tab chưa tự đóng, bạn có thể đóng tab này.');
              }
              if (state.isConnected && !_hasShownOrientationHint && isMobile) {
                _hasShownOrientationHint = true;
                if (MediaQuery.orientationOf(context) == Orientation.portrait) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      AppToast.info(
                        context,
                        title: 'Gợi ý hiển thị',
                        description:
                            'Xoay ngang màn hình (Landscape) để thao tác tốt nhất',
                      );
                    }
                  });
                }
              }

              if (state.errorMessage != null &&
                  state.errorMessage!.isNotEmpty) {
                final err = state.errorMessage!;
                context
                    .read<RemoteSessionBloc>()
                    .add(const RemoteSessionClearErrorMessage());
                AppToast.error(
                  context,
                  title: 'Lỗi phiên điều khiển',
                  description: err,
                );
              }

              if (state.notificationMessage != null &&
                  state.notificationMessage!.isNotEmpty) {
                final msg = state.notificationMessage!;
                final type = state.notificationType;
                context
                    .read<RemoteSessionBloc>()
                    .add(const RemoteSessionClearNotification());
                switch (type) {
                  case 'success':
                    AppToast.success(context,
                        title: 'Thành công', description: msg);
                    break;
                  case 'warning':
                    AppToast.warning(context,
                        title: 'Thông báo', description: msg);
                    break;
                  case 'error':
                    AppToast.error(context, title: 'Lỗi', description: msg);
                    break;
                  case 'info':
                  default:
                    AppToast.info(context, title: 'Hệ thống', description: msg);
                    break;
                }
              }
            },
            builder: (context, state) {
              final isConnected = state.isConnected;

              return Scaffold(
                backgroundColor: colors.background,
                resizeToAvoidBottomInset: true,
                floatingActionButton: (!isMobile &&
                        isConnected &&
                        !_isKeyboardOpen)
                    ? FloatingActionButton.small(
                        backgroundColor: colors.primary,
                        foregroundColor: Colors.white,
                        tooltip: 'Bật bàn phím & phím tắt',
                        onPressed: () => setState(() => _isKeyboardOpen = true),
                        child:
                            const Icon(Icons.keyboard_alt_outlined, size: 20),
                      )
                    : null,
                body: SafeArea(
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          // Top Toolbar
                          RemoteToolbar(
                            onEndSession: () => _endSession(context),
                            onToggleChat: _toggleChat,
                            isChatOpen: _isChatOpen,
                            onToggleKeyboard: () => setState(
                                () => _isKeyboardOpen = !_isKeyboardOpen),
                            isKeyboardOpen: _isKeyboardOpen,
                          ),

                          // Main Content Area
                          Expanded(
                            child: Row(
                              children: [
                                // Remote Canvas + Input Handler
                                Expanded(
                                  child: isConnected
                                      ? const RemoteInputHandler(
                                          child: RemoteCanvas())
                                      : _buildDisconnectedOrConnectingView(
                                          context, state, colors),
                                ),

                                // Slide-over Chat Panel (Desktop only)
                                if (_isChatOpen && isConnected && !isMobile)
                                  ChatPanel(
                                      onClose: () =>
                                          setState(() => _isChatOpen = false)),
                              ],
                            ),
                          ),

                          // Bottom Mobile Keyboard & Function Bar
                          if (_isKeyboardOpen && isConnected)
                            MobileKeyboardBar(
                              onClose: () =>
                                  setState(() => _isKeyboardOpen = false),
                            ),
                        ],
                      ),

                      // Floating Quick Actions Speed Dial Overlay (Mobile Only)
                      if (isMobile && isConnected)
                        FloatingQuickActions(
                          onToggleKeyboard: () => setState(
                              () => _isKeyboardOpen = !_isKeyboardOpen),
                          onOpenClipboard: () =>
                              _showClipboardDialog(context, colors),
                          onOpenFileTransfer: () {
                            if (_activeBloc?.connection != null) {
                              FileManagerDialog.show(
                                context,
                                connection: _activeBloc!.connection!,
                                peerHostname: state.peerInfo?.hostname ??
                                    state.peerId ??
                                    'Remote Host',
                              );
                            }
                          },
                          onUploadFile: (filename, bytes) {
                            _handleDroppedFile(filename, bytes as Uint8List);
                          },
                        ),

                      // Password Dialog Modal Overlay
                      if (state.isPasswordRequired)
                        Positioned.fill(
                          child: Container(
                            color: Colors.black54,
                            child: Center(
                              child: PasswordDialog(
                                peerId: state.peerId ?? '',
                                errorMessage: state.errorMessage,
                                hasSavedPassword: _hasSavedPassword,
                                onSubmitted: (password, remember) =>
                                    _handlePasswordSubmit(
                                  context.read<RemoteSessionBloc>(),
                                  state.peerId ?? '',
                                  password,
                                  remember,
                                ),
                                onForgetSavedPassword: () =>
                                    _handleForgetSavedPassword(
                                        state.peerId ?? ''),
                              ),
                            ),
                          ),
                        ),

                      // Drag & Drop File Transfer Overlay
                      if (_isDraggingFile && isConnected)
                        Positioned.fill(
                          child: Container(
                            color: colors.primary.withValues(alpha: 0.15),
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 32, vertical: 24),
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(
                                      AppDesignTokens.radiusCard),
                                  border: Border.all(
                                      color: colors.primary, width: 1.5),
                                  boxShadow: AppDesignTokens.floatingShadow(
                                      colors.isDark),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.cloud_upload_rounded,
                                        color: colors.primary, size: 48),
                                    const SizedBox(height: 16),
                                    Text(
                                      'Thả tập tin vào đây',
                                      style: TextStyle(
                                        color: colors.textPrimary,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Tệp sẽ được tự động truyền lên Desktop máy từ xa',
                                      style: TextStyle(
                                          color: colors.textSecondary,
                                          fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      // Floating Upload Progress Indicator
                      if (_currentUploadProgress != null)
                        Positioned(
                          bottom: 16,
                          right: 16,
                          left: isMobile ? 16 : null,
                          child: Container(
                            width: isMobile ? null : 320,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.border),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.25),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.upload_file_rounded,
                                        color: colors.primary, size: 18),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _currentUploadProgress!.filename,
                                        style: TextStyle(
                                          color: colors.textPrimary,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.close_rounded,
                                          size: 14),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () {
                                        _fileTransferService?.cancelTransfer(
                                            _currentUploadProgress!.id);
                                        setState(() =>
                                            _currentUploadProgress = null);
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: _currentUploadProgress!.percentage,
                                  backgroundColor: colors.border,
                                  valueColor:
                                      AlwaysStoppedAnimation(colors.primary),
                                  minHeight: 4,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${(_currentUploadProgress!.percentage * 100).toStringAsFixed(1)}%',
                                      style: TextStyle(
                                          color: colors.textSecondary,
                                          fontSize: 11),
                                    ),
                                    if (_currentUploadProgress!
                                            .speedBytesPerSec >
                                        0)
                                      Text(
                                        '${(_currentUploadProgress!.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s',
                                        style: TextStyle(
                                            color: colors.primary,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildDisconnectedOrConnectingView(
      BuildContext context, RemoteSessionState state, AppColorPalette colors) {
    final isMobile = ResponsiveUtils.isMobile(context);

    if (state.isReconnecting) {
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isMobile ? 16 : 0),
          child: Container(
            width: isMobile ? double.infinity : 460,
            padding: EdgeInsets.all(isMobile ? 24 : 32),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(color: colors.warning, width: 1),
              boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(
                    color: colors.warning,
                    strokeWidth: 3,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Đang tự động kết nối lại',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Lần thử: ${state.reconnectAttempt}/5 • Vui lòng kiểm tra kết nối mạng di động',
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger,
                        side: const BorderSide(color: AppColors.danger),
                      ),
                      onPressed: () => context
                          .read<RemoteSessionBloc>()
                          .add(const RemoteSessionCancelReconnect()),
                      child: const Text('Hủy'),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.primary,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Thử lại ngay'),
                      onPressed: () => context
                          .read<RemoteSessionBloc>()
                          .add(const RemoteSessionRetryConnect()),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (state.isConnecting) {
      String subtitle = 'Khởi tạo kênh truyền và xác thực bảo mật E2EE';
      if (state.status == ConnectionStatus.connectingRendezvous) {
        subtitle = 'Đang tìm kiếm máy trạm qua Rendezvous Server...';
      } else if (state.status == ConnectionStatus.connectingRelay) {
        subtitle = 'Đang kết nối qua Relay Server trung gian...';
      } else if (state.status == ConnectionStatus.handshaking) {
        subtitle = 'Đang bắt tay bảo mật và đàm phán mã hóa E2EE...';
      } else if (state.status == ConnectionStatus.authenticating) {
        subtitle = 'Đang xác thực thông tin đăng nhập và quyền truy cập...';
      }

      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isMobile ? 16 : 0),
          child: Container(
            width: isMobile ? double.infinity : 460,
            padding: EdgeInsets.all(isMobile ? 24 : 32),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: CircularProgressIndicator(
                      color: colors.primary, strokeWidth: 3),
                ),
                const SizedBox(height: 24),
                Text(
                  'Đang kết nối tới ${state.peerId ?? 'máy trạm'}...',
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 24),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: const BorderSide(color: AppColors.danger),
                  ),
                  onPressed: () => context
                      .read<RemoteSessionBloc>()
                      .add(const RemoteSessionDisconnect()),
                  child: const Text('Hủy kết nối'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Idle / Disconnected State with Connect Form
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(isMobile ? 16 : 0),
        child: Container(
          width: isMobile ? double.infinity : 460,
          padding: EdgeInsets.all(isMobile ? 20 : 32),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: colors.primary.withValues(alpha: 0.3)),
                  ),
                  child: Icon(Icons.settings_remote_rounded,
                      color: colors.primary, size: 30),
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Text(
                  'BVĐKKH - Remote Remote Desktop',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                  'Điều khiển máy trạm từ xa trực tiếp trong trình duyệt',
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ),
              if (state.errorMessage != null &&
                  state.errorMessage!.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          color: AppColors.danger, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          state.errorMessage!,
                          style: const TextStyle(
                              color: AppColors.danger, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              TextField(
                controller: _targetIdController,
                style: TextStyle(
                    color: colors.textPrimary,
                    fontFamily: 'monospace',
                    fontSize: 16),
                decoration: InputDecoration(
                  labelText: 'ID Máy trạm BVĐKKH - Remote',
                  labelStyle: TextStyle(color: colors.textSecondary),
                  hintText: 'Ví dụ: 123 456 789',
                  hintStyle: TextStyle(color: colors.textMuted),
                  filled: true,
                  fillColor: colors.surfaceDark,
                  prefixIcon:
                      Icon(Icons.computer_rounded, color: colors.primary),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.primary, width: 2),
                  ),
                ),
                onSubmitted: (val) =>
                    _startConnection(context.read<RemoteSessionBloc>(), val),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('Bắt đầu Điều khiển',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                onPressed: () => _startConnection(
                    context.read<RemoteSessionBloc>(),
                    _targetIdController.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
