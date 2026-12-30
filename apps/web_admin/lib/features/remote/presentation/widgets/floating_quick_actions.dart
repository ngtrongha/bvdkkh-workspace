import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';
import 'web_input_helper.dart';

/// Draggable Floating Action Button with Speed Dial Quick Actions for Mobile Web Client.
class FloatingQuickActions extends StatefulWidget {
  final VoidCallback onToggleKeyboard;
  final VoidCallback onOpenClipboard;
  final VoidCallback onOpenFileTransfer;
  final void Function(String filename, dynamic bytes) onUploadFile;

  const FloatingQuickActions({
    super.key,
    required this.onToggleKeyboard,
    required this.onOpenClipboard,
    required this.onOpenFileTransfer,
    required this.onUploadFile,
  });

  @override
  State<FloatingQuickActions> createState() => _FloatingQuickActionsState();
}

class _FloatingQuickActionsState extends State<FloatingQuickActions>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _expandAnimation;

  bool _isOpen = false;
  Offset _position = const Offset(16, 120);

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: AppDesignTokens.medium,
    );
    _expandAnimation = CurvedAnimation(
      parent: _animationController,
      curve: AppDesignTokens.easeOut,
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _toggleMenu() {
    setState(() {
      _isOpen = !_isOpen;
      if (_isOpen) {
        _animationController.forward();
      } else {
        _animationController.reverse();
      }
    });
  }

  void _closeMenu() {
    if (_isOpen) {
      setState(() {
        _isOpen = false;
        _animationController.reverse();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final screenSize = MediaQuery.of(context).size;

    return BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
      builder: (context, state) {
        if (!state.isConnected) return const SizedBox.shrink();

        final isTrackpad = state.isTrackpadMode;

        return Positioned(
          left: _position.dx.clamp(8, max(8.0, screenSize.width - 64)),
          top: _position.dy.clamp(60, max(60.0, screenSize.height - 180)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: _position.dx > screenSize.width / 2
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              // Expanded Speed Dial Actions Menu
              SizeTransition(
                sizeFactor: _expandAnimation,
                child: FadeTransition(
                  opacity: _expandAnimation,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: colors.surface.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.border, width: 1.2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: _position.dx > screenSize.width / 2
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        // 1. Keyboard Toggle
                        _buildActionItem(
                          icon: Icons.keyboard_alt_outlined,
                          label: 'Bàn phím & Phím tắt',
                          color: colors.primary,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            widget.onToggleKeyboard();
                          },
                        ),
                        const SizedBox(height: 4),

                        // 2. Mouse Mode Switch (Touch <-> Trackpad)
                        _buildActionItem(
                          icon: isTrackpad
                              ? Icons.touch_app_rounded
                              : Icons.mouse_rounded,
                          label: isTrackpad
                              ? 'Chuyển Chạm trực tiếp'
                              : 'Chuyển Rê chuột Trackpad',
                          color: colors.textSecondary,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            final newMode = isTrackpad ? 'direct' : 'trackpad';
                            context
                                .read<RemoteSessionBloc>()
                                .add(RemoteSessionSetInputMode(newMode));
                            AppToast.info(
                              context,
                              title: isTrackpad
                                  ? 'Chế độ Chạm trực tiếp'
                                  : 'Chế độ Touchpad',
                              description: isTrackpad
                                  ? 'Chạm trực tiếp vào vị trí cần click'
                                  : 'Rê ngón tay để di chuyển chuột tương đối',
                            );
                          },
                        ),
                        const SizedBox(height: 4),

                        // 3. File Upload from Mobile
                        _buildActionItem(
                          icon: Icons.upload_file_rounded,
                          label: 'Tải tệp từ điện thoại',
                          color: colors.textSecondary,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            pickAndUploadFiles(
                              onFileSelected: (filename, bytes) {
                                widget.onUploadFile(filename, bytes);
                              },
                            );
                          },
                        ),
                        const SizedBox(height: 4),

                        // 4. Clipboard Dialog
                        _buildActionItem(
                          icon: Icons.content_paste_go_rounded,
                          label: 'Gửi Bộ nhớ tạm (Clipboard)',
                          color: colors.textSecondary,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            widget.onOpenClipboard();
                          },
                        ),
                        const SizedBox(height: 4),

                        // 5. Refresh Screen / I-Frame
                        _buildActionItem(
                          icon: Icons.refresh_rounded,
                          label: 'Làm mới khung hình',
                          color: colors.textSecondary,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            context
                                .read<RemoteSessionBloc>()
                                .add(const RemoteSessionRefresh());
                            AppToast.info(context,
                                title: 'Đã gửi yêu cầu làm mới',
                                description:
                                    'Đang yêu cầu Keyframe mới từ máy trạm');
                          },
                        ),
                        const SizedBox(height: 4),

                        // 6. Lock Remote Screen
                        _buildActionItem(
                          icon: Icons.lock_outline_rounded,
                          label: 'Khóa màn hình máy trạm',
                          color: colors.danger,
                          colors: colors,
                          onTap: () {
                            _closeMenu();
                            context
                                .read<RemoteSessionBloc>()
                                .add(const RemoteSessionLockScreen());
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Main Draggable Trigger FAB Button
              GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    _position += details.delta;
                  });
                },
                onPanEnd: (_) {
                  setState(() {
                    // Snap towards nearest screen horizontal edge
                    final targetX = _position.dx < screenSize.width / 2
                        ? 16.0
                        : screenSize.width - 64.0;
                    _position = Offset(targetX, _position.dy);
                  });
                },
                onTap: _toggleMenu,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: _isOpen ? colors.danger : colors.primary,
                    shape: BoxShape.circle,
                    boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
                  ),
                  child: Center(
                    child: AnimatedRotation(
                      turns: _isOpen ? 0.125 : 0.0,
                      duration: AppDesignTokens.fast,
                      curve: AppDesignTokens.easeOut,
                      child: Icon(
                        _isOpen ? Icons.close_rounded : Icons.bolt_rounded,
                        color: _isOpen ? Colors.white : colors.primaryButtonText,
                        size: 24,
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

  Widget _buildActionItem({
    required IconData icon,
    required String label,
    required Color color,
    required AppColorPalette colors,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
