import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';
import 'file_manager_dialog.dart';
import 'remote_quality_dialog.dart';
import 'web_input_helper.dart';

class RemoteToolbar extends StatefulWidget {
  final VoidCallback onEndSession;
  final VoidCallback onToggleChat;
  final bool isChatOpen;
  final VoidCallback? onToggleKeyboard;
  final bool isKeyboardOpen;

  const RemoteToolbar({
    super.key,
    required this.onEndSession,
    required this.onToggleChat,
    required this.isChatOpen,
    this.onToggleKeyboard,
    this.isKeyboardOpen = false,
  });

  @override
  State<RemoteToolbar> createState() => _RemoteToolbarState();
}

class _RemoteToolbarState extends State<RemoteToolbar> {
  bool _isFullscreen = false;
  StreamSubscription? _fullscreenSub;

  @override
  void initState() {
    super.initState();
    _isFullscreen = isBrowserFullscreen();
    _fullscreenSub = listenFullscreenChange((isFull) {
      if (mounted && _isFullscreen != isFull) {
        setState(() => _isFullscreen = isFull);
      }
    });
  }

  @override
  void dispose() {
    _fullscreenSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
      builder: (context, state) => LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 1280;
          final info = state.peerInfo;
          final quality =
              state.options['image-quality'] as String? ?? 'balanced';
          final qualityLabel = quality == 'custom'
              ? "Tùy chỉnh ${state.options['custom-image-quality'] ?? 50}%"
              : RemoteQualityDialog.labels[quality] ?? 'Cân bằng';
          final identity = Row(
            children: [
              if (constraints.maxWidth >= 400) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.desktop_windows_rounded,
                      color: colors.primary, size: 20),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info?.hostname.isNotEmpty == true
                          ? info!.hostname
                          : state.peerId ?? 'Phiên điều khiển',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(Icons.circle,
                            size: 7,
                            color: state.isConnected
                                ? colors.success
                                : colors.textMuted),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            state.isConnected
                                ? 'Đã kết nối · ${state.pingRtt} ms'
                                : state.isConnecting || state.isReconnecting
                                    ? 'Đang kết nối…'
                                    : 'Chưa kết nối',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: colors.textSecondary, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
          final endButton = Tooltip(
            message: 'Kết thúc phiên',
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.call_end_rounded, size: 18),
              label: const Text('Kết thúc phiên'),
              onPressed: widget.onEndSession,
            ),
          );
          final controls = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.onToggleKeyboard != null)
                _buildActionButton(
                  context: context,
                  colors: colors,
                  icon: Icons.keyboard_alt_rounded,
                  tooltip: 'Bàn phím ảo & Nhập văn bản',
                  isActive: widget.isKeyboardOpen,
                  onTap: widget.onToggleKeyboard!,
                ),
              _buildActionButton(
                context: context,
                colors: colors,
                icon: _isFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                tooltip:
                    _isFullscreen ? 'Thoát toàn màn hình' : 'Toàn màn hình',
                isActive: _isFullscreen,
                onTap: () async {
                  final full = await toggleBrowserFullscreen();
                  if (mounted) setState(() => _isFullscreen = full);
                },
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Chất lượng hình ảnh',
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.primary,
                    backgroundColor: colors.primary.withValues(alpha: 0.1),
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(
                      '$qualityLabel · ${state.options['custom-fps'] ?? 30} FPS'),
                  onPressed: () => _showQualityDialog(context),
                ),
              ),
              const SizedBox(width: 8),
              _buildDisplayMenu(context, state, colors),
              if (compact)
                _buildActionButton(
                  context: context,
                  colors: colors,
                  icon: Icons.more_horiz_rounded,
                  tooltip: 'Thêm công cụ',
                  onTap: () => _showMobileActionsSheet(context, state, colors),
                )
              else ...[
                const SizedBox(width: 8),
                _buildShortcutsMenu(context, colors),
                const SizedBox(width: 8),
                _buildSystemActionsMenu(context, state, colors),
                const SizedBox(width: 12),
                _buildActionButton(
                  context: context,
                  colors: colors,
                  icon: Icons.folder_shared_rounded,
                  tooltip: 'Quản lý tập tin từ xa',
                  onTap: () {
                    final connection =
                        context.read<RemoteSessionBloc>().connection;
                    if (connection != null) {
                      FileManagerDialog.show(context,
                          connection: connection,
                          peerHostname:
                              info?.hostname ?? state.peerId ?? 'Máy từ xa');
                    }
                  },
                ),
                _buildActionButton(
                  context: context,
                  colors: colors,
                  icon: Icons.chat_outlined,
                  tooltip: 'Trò chuyện trực tiếp',
                  isActive: widget.isChatOpen,
                  badgeCount: state.chatMessages.where((m) => !m.isSelf).length,
                  onTap: widget.onToggleChat,
                ),
              ],
            ],
          );
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(flex: 2, child: identity),
                    if (!compact && state.isConnected)
                      Flexible(
                        flex: 5,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: controls,
                        ),
                      ),
                    const SizedBox(width: 12),
                    endButton,
                  ],
                ),
                if (compact && state.isConnected) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: controls,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showQualityDialog(BuildContext context) async {
    final bloc = context.read<RemoteSessionBloc>();
    final st = bloc.state;
    final result = await showDialog<RemoteQualitySelection>(
      context: context,
      builder: (_) => RemoteQualityDialog(
        options: st.options,
        peerCapabilities: st.peerInfo?.capabilities,
        viewerCodecs: st.viewerCodecs,
        activeCodec: st.activeCodec ?? st.peerInfo?.activeCodec,
        hardwareAccelerated: st.codecHardwareAccelerated,
        recommendedPreset: st.peerInfo?.recommendedPreset,
      ),
    );
    if (result != null && !bloc.isClosed && bloc.state.isConnected) {
      bloc.add(RemoteSessionSetQuality(
        result.quality,
        customQuality: result.customQuality,
        fps: result.fps,
        adaptiveBitrate: result.adaptiveBitrate,
        maxWidth: result.maxWidth,
        codec: result.codec,
      ));
    }
  }

  Widget _buildSystemActionsMenu(
      BuildContext context, RemoteSessionState state, AppColorPalette colors) {
    final isBlockInput = state.isBlockInputActive;
    final isPrivacyMode = state.isPrivacyModeActive;

    return PopupMenuButton<String>(
      tooltip: 'Hành động hệ thống & Quyền UAC',
      onSelected: (val) {
        if (val == 'elevation_direct') {
          context
              .read<RemoteSessionBloc>()
              .add(const RemoteSessionRequestElevation(direct: true));
        } else if (val == 'elevation_logon') {
          _showLogonElevationDialog(context, colors);
        } else if (val == 'block_input') {
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionToggleBlockInput(!isBlockInput));
        } else if (val == 'privacy_mode') {
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionTogglePrivacyMode(!isPrivacyMode));
        } else if (val == 'restart') {
          _showRestartConfirm(context, colors);
        } else if (val == 'shutdown') {
          _showShutdownConfirm(context, colors);
        } else if (val.startsWith('session_')) {
          final sid = int.tryParse(val.replaceFirst('session_', ''));
          if (sid != null) {
            context
                .read<RemoteSessionBloc>()
                .add(RemoteSessionSwitchWindowsSession(sid));
          }
        }
      },
      color: colors.surface,
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: 'privacy_mode',
          child: Row(
            children: [
              Icon(
                isPrivacyMode
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 16,
                color: isPrivacyMode ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                isPrivacyMode
                    ? 'Tắt màn hình bảo mật'
                    : 'Bật màn hình bảo mật',
                style: TextStyle(
                    color: isPrivacyMode ? colors.primary : colors.textPrimary),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'restart',
          child: const Row(
            children: [
              Icon(Icons.restart_alt_rounded,
                  size: 16, color: Color(0xFFEF4444)),
              SizedBox(width: 8),
              Text('Khởi động lại máy',
                  style: TextStyle(color: Color(0xFFEF4444))),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'shutdown',
          child: const Row(
            children: [
              Icon(Icons.power_settings_new_rounded,
                  size: 16, color: Color(0xFFEF4444)),
              SizedBox(width: 8),
              Text('Tắt máy từ xa', style: TextStyle(color: Color(0xFFEF4444))),
            ],
          ),
        ),
        if (state.peerInfo?.windowsSessions.isNotEmpty ?? false) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            enabled: false,
            child: Text('Chuyển Windows Session:',
                style: TextStyle(color: colors.textMuted, fontSize: 11)),
          ),
          for (final sess in state.peerInfo!.windowsSessions)
            PopupMenuItem(
              value: 'session_${sess.sid}',
              child: Row(
                children: [
                  Icon(Icons.person_outline_rounded,
                      size: 16, color: colors.primary),
                  const SizedBox(width: 8),
                  Text('${sess.name} (SID: ${sess.sid})',
                      style: TextStyle(color: colors.textPrimary)),
                ],
              ),
            ),
        ],
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: colors.surfaceDark,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.settings_remote_rounded,
                size: 18, color: colors.primary),
            const SizedBox(width: 5),
            Text(
              'Điều khiển',
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded,
                size: 15, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildDisplayMenu(
      BuildContext context, RemoteSessionState state, AppColorPalette colors) {
    final scaleMode = state.scaleMode;
    final info = state.peerInfo;
    final showCursor = state.options['show-remote-cursor'] == true;
    final disableAudio = state.options['disable-audio'] == true;
    final isWhiteboard = state.isWhiteboardActive;
    final isHud = state.isPerformanceHudActive;

    return PopupMenuButton<String>(
      tooltip: 'Tùy chọn hiển thị & Màn hình',
      onSelected: (val) {
        if (val.startsWith('scale_')) {
          final mode = val.replaceFirst('scale_', '');
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionSetScaleMode(mode));
        } else if (val.startsWith('res_')) {
          final parts = val.replaceFirst('res_', '').split('x');
          final w = int.tryParse(parts[0]) ?? 1920;
          final h = int.tryParse(parts[1]) ?? 1080;
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionChangeResolution(width: w, height: h));
        } else if (val.startsWith('disp_')) {
          final idx = int.tryParse(val.replaceFirst('disp_', '')) ?? 0;
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionSwitchDisplay(idx));
        } else if (val == 'toggle_whiteboard') {
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionToggleWhiteboard(!isWhiteboard));
        } else if (val == 'toggle_hud') {
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionTogglePerformanceHud(!isHud));
        } else if (val == 'toggle_cursor') {
          context.read<RemoteSessionBloc>().add(
              RemoteSessionToggleOption('show-remote-cursor', !showCursor));
        } else if (val == 'toggle_audio') {
          context
              .read<RemoteSessionBloc>()
              .add(RemoteSessionToggleOption('disable-audio', !disableAudio));
        }
      },
      color: colors.surface,
      itemBuilder: (ctx) => [
        PopupMenuItem(
          enabled: false,
          child: Text('Tỉ lệ hiển thị (Scale Mode):',
              style: TextStyle(color: colors.textMuted, fontSize: 11)),
        ),
        PopupMenuItem(
          value: 'scale_fit',
          child: Row(
            children: [
              Icon(Icons.aspect_ratio_rounded,
                  size: 16,
                  color: scaleMode == 'fit'
                      ? colors.primary
                      : colors.textSecondary),
              const SizedBox(width: 8),
              Text('Vừa màn hình (Fit)',
                  style: TextStyle(
                      color: scaleMode == 'fit'
                          ? colors.primary
                          : colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'scale_original',
          child: Row(
            children: [
              Icon(Icons.zoom_out_map_rounded,
                  size: 16,
                  color: scaleMode == 'original'
                      ? colors.primary
                      : colors.textSecondary),
              const SizedBox(width: 8),
              Text('Kích thước gốc 1:1 (Pan & Zoom)',
                  style: TextStyle(
                      color: scaleMode == 'original'
                          ? colors.primary
                          : colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'scale_stretch',
          child: Row(
            children: [
              Icon(Icons.fullscreen_rounded,
                  size: 16,
                  color: scaleMode == 'stretch'
                      ? colors.primary
                      : colors.textSecondary),
              const SizedBox(width: 8),
              Text('Kéo dãn toàn khung (Stretch)',
                  style: TextStyle(
                      color: scaleMode == 'stretch'
                          ? colors.primary
                          : colors.textPrimary)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          enabled: false,
          child: Text('Công cụ hiển thị & Tiện ích:',
              style: TextStyle(color: colors.textMuted, fontSize: 11)),
        ),
        PopupMenuItem(
          value: 'toggle_whiteboard',
          child: Row(
            children: [
              Icon(
                isWhiteboard ? Icons.draw_rounded : Icons.border_color_outlined,
                size: 16,
                color: isWhiteboard ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                isWhiteboard
                    ? 'Tắt bút vẽ Whiteboard'
                    : 'Bật bút vẽ ghi chú (Whiteboard)',
                style: TextStyle(
                    color: isWhiteboard ? colors.primary : colors.textPrimary),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'toggle_hud',
          child: Row(
            children: [
              Icon(
                isHud ? Icons.speed_rounded : Icons.speed_outlined,
                size: 16,
                color: isHud ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                isHud
                    ? 'Ẩn thông số mạng (HUD)'
                    : 'Hiện thông số mạng & FPS (HUD)',
                style: TextStyle(
                    color: isHud ? colors.primary : colors.textPrimary),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'toggle_cursor',
          child: Row(
            children: [
              Icon(
                showCursor ? Icons.mouse_rounded : Icons.mouse_outlined,
                size: 16,
                color: showCursor ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                showCursor
                    ? 'Ẩn con trỏ chuột máy từ xa'
                    : 'Hiện con trỏ chuột máy từ xa',
                style: TextStyle(
                    color: showCursor ? colors.primary : colors.textPrimary),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'toggle_audio',
          child: Row(
            children: [
              Icon(
                disableAudio
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                size: 16,
                color: !disableAudio ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                disableAudio
                    ? 'Bật âm thanh máy từ xa'
                    : 'Tắt âm thanh máy từ xa',
                style: TextStyle(
                    color: !disableAudio ? colors.primary : colors.textPrimary),
              ),
            ],
          ),
        ),
        if ((info?.displays.length ?? 0) > 1) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            enabled: false,
            child: Text('Chọn màn hình:',
                style: TextStyle(color: colors.textMuted, fontSize: 11)),
          ),
          for (var i = 0; i < info!.displays.length; i++)
            PopupMenuItem(
              value: 'disp_$i',
              child: Text(
                  'Màn hình ${i + 1} (${info.displays[i].width}x${info.displays[i].height})',
                  style: TextStyle(color: colors.textPrimary)),
            ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(
          enabled: false,
          child: Text('Đổi độ phân giải máy đích:',
              style: TextStyle(color: colors.textMuted, fontSize: 11)),
        ),
        PopupMenuItem(
            value: 'res_1920x1080',
            child: Text('1920 x 1080 (Full HD)',
                style: TextStyle(color: colors.textPrimary))),
        PopupMenuItem(
            value: 'res_1600x900',
            child: Text('1600 x 900 (HD+)',
                style: TextStyle(color: colors.textPrimary))),
        PopupMenuItem(
            value: 'res_1366x768',
            child: Text('1366 x 768 (WXGA)',
                style: TextStyle(color: colors.textPrimary))),
        PopupMenuItem(
            value: 'res_1280x720',
            child: Text('1280 x 720 (HD)',
                style: TextStyle(color: colors.textPrimary))),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: colors.surfaceDark,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.monitor_rounded, size: 15, color: colors.primary),
            const SizedBox(width: 5),
            Text(
              'Hiển thị',
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded,
                size: 15, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildShortcutsMenu(BuildContext context, AppColorPalette colors) {
    return PopupMenuButton<String>(
      tooltip: 'Phím tắt nhanh (Shortcuts)',
      onSelected: (val) {
        if (val == 'ctrl_alt_del') {
          context
              .read<RemoteSessionBloc>()
              .add(const RemoteSessionCtrlAltDel());
        } else if (val == 'lock_screen') {
          context
              .read<RemoteSessionBloc>()
              .add(const RemoteSessionLockScreen());
        } else if (val == 'send_clipboard') {
          _showClipboardDialog(context, colors);
        } else {
          context.read<RemoteSessionBloc>().add(RemoteSessionSendShortcut(val));
        }
      },
      color: colors.surface,
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: 'win_shift_s',
          child: Row(
            children: [
              const Icon(Icons.screenshot_monitor_rounded,
                  size: 16, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Text('Win + Shift + S (Chụp ảnh màn hình)',
                  style: TextStyle(
                      color: colors.textPrimary, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'send_clipboard',
          child: Row(
            children: [
              Icon(Icons.content_paste_go_rounded,
                  size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Text('Gửi Clipboard sang máy từ xa',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'ctrl_alt_del',
          child: const Row(
            children: [
              Icon(Icons.security_rounded, size: 16, color: Color(0xFFEF4444)),
              SizedBox(width: 8),
              Text('Ctrl + Alt + Del (Bảo mật Windows)',
                  style: TextStyle(color: Color(0xFFEF4444))),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'ctrl_shift_esc',
          child: Row(
            children: [
              Icon(Icons.assessment_outlined, size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Text('Ctrl + Shift + Esc (Task Manager)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win',
          child: Row(
            children: [
              Icon(Icons.grid_view_rounded, size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Text('Phím Win (Menu Start)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_e',
          child: Row(
            children: [
              const Icon(Icons.folder_open_rounded,
                  size: 16, color: Color(0xFFF59E0B)),
              const SizedBox(width: 8),
              Text('Win + E (File Explorer)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_r',
          child: Row(
            children: [
              const Icon(Icons.play_circle_outline_rounded,
                  size: 16, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Text('Win + R (Run Dialog)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_i',
          child: Row(
            children: [
              Icon(Icons.settings_outlined,
                  size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Win + I (Cài đặt Windows)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_x',
          child: Row(
            children: [
              Icon(Icons.admin_panel_settings_outlined,
                  size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Win + X (Menu Quản trị nhanh)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_v',
          child: Row(
            children: [
              Icon(Icons.history_rounded,
                  size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Win + V (Lịch sử Clipboard)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_tab',
          child: Row(
            children: [
              Icon(Icons.tab_rounded, size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Win + Tab (Task View)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'win_d',
          child: Row(
            children: [
              Icon(Icons.desktop_windows_rounded,
                  size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Win + D (Hiện Desktop)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'alt_tab',
          child: Row(
            children: [
              Icon(Icons.swap_horiz_rounded,
                  size: 16, color: colors.textSecondary),
              const SizedBox(width: 8),
              Text('Alt + Tab (Chuyển cửa sổ)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'lock_screen',
          child: Row(
            children: [
              const Icon(Icons.lock_outline_rounded,
                  size: 16, color: Color(0xFFF59E0B)),
              const SizedBox(width: 8),
              Text('Win + L (Khóa màn hình)',
                  style: TextStyle(color: colors.textPrimary)),
            ],
          ),
        ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: colors.surfaceDark,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.keyboard_command_key_rounded,
                size: 15, color: colors.primary),
            const SizedBox(width: 5),
            Text(
              'Phím tắt',
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded,
                size: 15, color: colors.textSecondary),
          ],
        ),
      ),
    );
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
                color: colors.primary, size: 20),
            const SizedBox(width: 8),
            Text('Đồng bộ Clipboard sang Remote',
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
              'Nhập hoặc dán nội dung văn bản muốn gửi vào bộ nhớ đệm máy từ xa:',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 5,
              autofocus: true,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Dán nội dung văn bản / đường dẫn',
                hintStyle: TextStyle(color: colors.textMuted),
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

  void _showLogonElevationDialog(BuildContext context, AppColorPalette colors) {
    final userController = TextEditingController(text: 'Administrator');
    final passController = TextEditingController();
    var obscurePass = true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border),
          ),
          title: Row(
            children: [
              const Icon(Icons.admin_panel_settings_rounded,
                  color: Color(0xFFF59E0B), size: 22),
              const SizedBox(width: 10),
              Text('Nâng quyền bằng tài khoản Admin',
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
                'Nhập thông tin tài khoản Quản trị viên của máy trạm đích để nâng quyền thực thi:',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: userController,
                style: TextStyle(color: colors.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Tên người dùng (Username)',
                  labelStyle: TextStyle(color: colors.textSecondary),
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
              const SizedBox(height: 12),
              TextField(
                controller: passController,
                obscureText: obscurePass,
                style: TextStyle(color: colors.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Mật khẩu (Password)',
                  labelStyle: TextStyle(color: colors.textSecondary),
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
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscurePass
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: colors.textSecondary,
                      size: 18,
                    ),
                    onPressed: () =>
                        setModalState(() => obscurePass = !obscurePass),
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
                backgroundColor: const Color(0xFFF59E0B),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.security_rounded, size: 16),
              label: const Text('Xác nhận nâng quyền'),
              onPressed: () {
                final user = userController.text.trim();
                final pass = passController.text;
                if (user.isNotEmpty) {
                  context.read<RemoteSessionBloc>().add(
                        RemoteSessionRequestElevation(
                          direct: false,
                          username: user,
                          password: pass,
                        ),
                      );
                  Navigator.pop(ctx);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required BuildContext context,
    required AppColorPalette colors,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool isActive = false,
    int badgeCount = 0,
    Color? iconColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          IconButton(
            icon: Icon(icon, size: 20),
            tooltip: tooltip,
            color:
                iconColor ?? (isActive ? colors.primary : colors.textSecondary),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            style: IconButton.styleFrom(
              backgroundColor: iconColor != null
                  ? iconColor.withValues(alpha: 0.15)
                  : (isActive
                      ? colors.primary.withValues(alpha: 0.15)
                      : colors.surfaceDark),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: iconColor != null
                      ? iconColor.withValues(alpha: 0.3)
                      : (isActive
                          ? colors.primary.withValues(alpha: 0.3)
                          : colors.border),
                ),
              ),
              padding: const EdgeInsets.all(12),
            ),
            onPressed: onTap,
          ),
          if (badgeCount > 0)
            Positioned(
              right: 2,
              top: 2,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(
                    color: AppColors.danger, shape: BoxShape.circle),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showRestartConfirm(BuildContext context, AppColorPalette colors) {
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
            const Icon(Icons.restart_alt_rounded,
                color: Color(0xFFEF4444), size: 22),
            const SizedBox(width: 10),
            Text('Xác nhận khởi động lại',
                style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Bạn có chắc chắn muốn khởi động lại máy tính từ xa không? Phiên điều khiển sẽ tạm thời gián đoạn cho đến khi máy khởi động xong.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Hủy', style: TextStyle(color: colors.textSecondary)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.restart_alt_rounded, size: 16),
            onPressed: () {
              context
                  .read<RemoteSessionBloc>()
                  .add(const RemoteSessionRestartRemoteDevice());
              Navigator.of(ctx).pop();
            },
            label: const Text('Khởi động lại ngay'),
          ),
        ],
      ),
    );
  }

  void _showShutdownConfirm(BuildContext context, AppColorPalette colors) {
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
            const Icon(Icons.power_settings_new_rounded,
                color: Color(0xFFEF4444), size: 22),
            const SizedBox(width: 10),
            Text('Xác nhận tắt máy từ xa',
                style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Bạn có chắc chắn muốn tắt máy tính từ xa (Shutdown) không? Phiên điều khiển sẽ kết thúc và bạn không thể kết nối lại cho đến khi máy được bật thủ công hoặc qua Wake-on-LAN.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Hủy', style: TextStyle(color: colors.textSecondary)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.power_settings_new_rounded, size: 16),
            onPressed: () {
              context
                  .read<RemoteSessionBloc>()
                  .add(const RemoteSessionShutdownRemoteDevice());
              Navigator.of(ctx).pop();
            },
            label: const Text('Tắt máy ngay'),
          ),
        ],
      ),
    );
  }

  void _showMobileActionsSheet(
      BuildContext context, RemoteSessionState state, AppColorPalette colors) {
    final bloc = context.read<RemoteSessionBloc>();
    final info = state.peerInfo;

    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return BlocProvider.value(
          value: bloc,
          child: DraggableScrollableSheet(
            initialChildSize: 0.7,
            minChildSize: 0.4,
            maxChildSize: 0.95,
            expand: false,
            builder: (ctx, scrollController) {
              return ListView(
                controller: scrollController,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: colors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  // Host info header
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFF10B981),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          info?.hostname.isNotEmpty == true
                              ? info!.hostname
                              : (state.peerId ?? 'Máy từ xa'),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '${state.pingRtt}ms | ${state.currentFps} FPS',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: colors.border, height: 1),
                  const SizedBox(height: 8),

                  ListTile(
                    leading: Icon(Icons.tune_rounded, color: colors.primary),
                    title: const Text('Chất lượng hình ảnh'),
                    subtitle: const Text('Độ nét tùy chỉnh và giới hạn FPS'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showQualityDialog(context);
                    },
                  ),

                  // File Manager
                  ListTile(
                    leading: Icon(Icons.folder_shared_rounded,
                        color: colors.primary),
                    title: const Text('Quản lý tập tin từ xa'),
                    subtitle: const Text('Truyền, tải xuống và duyệt tệp tin'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      if (bloc.connection != null) {
                        FileManagerDialog.show(
                          context,
                          connection: bloc.connection!,
                          peerHostname:
                              info?.hostname ?? state.peerId ?? 'Remote Host',
                        );
                      }
                    },
                  ),

                  // Live Chat
                  ListTile(
                    leading: Icon(Icons.chat_outlined, color: colors.primary),
                    title: const Text('Trò chuyện trực tiếp'),
                    subtitle: Text(
                      state.chatMessages.isNotEmpty
                          ? '${state.chatMessages.length} tin nhắn'
                          : 'Gửi tin nhắn cho người ngồi máy',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onToggleChat();
                    },
                  ),

                  const Divider(height: 16),

                  // Expansion: Shortcuts
                  ExpansionTile(
                    leading: Icon(Icons.keyboard_command_key_rounded,
                        color: colors.textSecondary),
                    title: const Text('Phím tắt nhanh (Shortcuts)'),
                    children: [
                      ListTile(
                        leading: Icon(Icons.screenshot_monitor_rounded,
                            color: colors.textSecondary, size: 20),
                        title:
                            const Text('Chụp ảnh màn hình (Win + Shift + S)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(
                              const RemoteSessionSendShortcut('win_shift_s'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.content_paste_go_rounded,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Gửi Clipboard sang máy từ xa'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showClipboardDialog(context, colors);
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.security_rounded,
                            color: colors.warning, size: 20),
                        title: const Text('Ctrl + Alt + Del (Bảo mật Windows)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionCtrlAltDel());
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.assessment_outlined,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Task Manager (Ctrl + Shift + Esc)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut(
                              'ctrl_shift_esc'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.grid_view_rounded,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Menu Start (Win)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut('win'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.folder_open_rounded,
                            color: colors.textSecondary, size: 20),
                        title: const Text('File Explorer (Win + E)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut('win_e'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.play_circle_outline_rounded,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Hộp thoại Run (Win + R)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut('win_r'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.desktop_windows_outlined,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Hiện Desktop (Win + D)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut('win_d'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.swap_horiz_rounded,
                            color: colors.textSecondary, size: 20),
                        title: const Text('Chuyển ứng dụng (Alt + Tab)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSendShortcut('alt_tab'));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.lock_outline_rounded,
                            color: colors.warning, size: 20),
                        title: const Text('Khóa máy (Win + L)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionLockScreen());
                        },
                      ),
                    ],
                  ),

                  // Expansion: System Actions
                  ExpansionTile(
                    leading: Icon(Icons.tune_rounded,
                        color: colors.warning),
                    title: const Text('Hành động hệ thống'),
                    children: [
                      ListTile(
                        leading: Icon(
                          state.isPrivacyModeActive
                              ? Icons.visibility_rounded
                              : Icons.visibility_off_outlined,
                          color: state.isPrivacyModeActive
                              ? colors.primary
                              : colors.textSecondary,
                          size: 20,
                        ),
                        title: Text(
                          state.isPrivacyModeActive
                              ? 'Tắt màn hình bảo mật'
                              : 'Bật màn hình bảo mật',
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(RemoteSessionTogglePrivacyMode(
                              !state.isPrivacyModeActive));
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.restart_alt_rounded,
                            color: colors.danger, size: 20),
                        title: const Text('Khởi động lại máy'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showRestartConfirm(context, colors);
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.power_settings_new_rounded,
                            color: colors.danger, size: 20),
                        title: const Text('Tắt máy từ xa'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showShutdownConfirm(context, colors);
                        },
                      ),
                    ],
                  ),

                  // Expansion: Display options
                  ExpansionTile(
                    leading: Icon(Icons.monitor_rounded, color: colors.primary),
                    title: const Text('Tùy chọn hiển thị'),
                    children: [
                      ListTile(
                        leading: Icon(
                          state.scaleMode == 'fit'
                              ? Icons.check_circle_rounded
                              : Icons.aspect_ratio_rounded,
                          color: state.scaleMode == 'fit'
                              ? colors.primary
                              : colors.textSecondary,
                          size: 20,
                        ),
                        title: const Text('Tỉ lệ: Vừa màn hình (Fit)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSetScaleMode('fit'));
                        },
                      ),
                      ListTile(
                        leading: Icon(
                          state.scaleMode == 'original'
                              ? Icons.check_circle_rounded
                              : Icons.zoom_out_map_rounded,
                          color: state.scaleMode == 'original'
                              ? colors.primary
                              : colors.textSecondary,
                          size: 20,
                        ),
                        title: const Text(
                            'Tỉ lệ: Kích thước gốc 1:1 (Pan & Zoom)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSetScaleMode('original'));
                        },
                      ),
                      ListTile(
                        leading: Icon(
                          state.scaleMode == 'stretch'
                              ? Icons.check_circle_rounded
                              : Icons.fullscreen_rounded,
                          color: state.scaleMode == 'stretch'
                              ? colors.primary
                              : colors.textSecondary,
                          size: 20,
                        ),
                        title:
                            const Text('Tỉ lệ: Kéo dãn toàn khung (Stretch)'),
                        onTap: () {
                          Navigator.pop(ctx);
                          bloc.add(const RemoteSessionSetScaleMode('stretch'));
                        },
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.draw_rounded, size: 20),
                        title: const Text('Bút vẽ Whiteboard'),
                        value: state.isWhiteboardActive,
                        onChanged: (val) {
                          Navigator.pop(ctx);
                          bloc.add(RemoteSessionToggleWhiteboard(val));
                        },
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.speed_rounded, size: 20),
                        title: const Text('Thông số hiệu năng (HUD)'),
                        value: state.isPerformanceHudActive,
                        onChanged: (val) {
                          Navigator.pop(ctx);
                          bloc.add(RemoteSessionTogglePerformanceHud(val));
                        },
                      ),
                      SwitchListTile(
                        secondary: Icon(
                          Icons.data_saver_on_rounded,
                          size: 20,
                          color: state.isDataSaver ? colors.primary : null,
                        ),
                        title: const Text('Tiết kiệm dữ liệu di động'),
                        subtitle: const Text(
                            'Giảm còn 15 FPS & chất lượng tối ưu cho 4G/5G'),
                        value: state.isDataSaver,
                        onChanged: (val) {
                          Navigator.pop(ctx);
                          bloc.add(RemoteSessionToggleDataSaver(val));
                        },
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
