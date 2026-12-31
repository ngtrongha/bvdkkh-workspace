import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../devices/data/models/device_model.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../data/services/floating_session_manager.dart';
import 'web_input_helper.dart';

class QuickConnectDialog extends StatefulWidget {
  final String? initialPeerId;

  const QuickConnectDialog({super.key, this.initialPeerId});

  static Future<void> show(BuildContext context, {String? initialPeerId}) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => QuickConnectDialog(initialPeerId: initialPeerId),
    );
  }

  @override
  State<QuickConnectDialog> createState() => _QuickConnectDialogState();
}

class _QuickConnectDialogState extends State<QuickConnectDialog> {
  final TextEditingController _idController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isPasswordVisible = false;
  List<DeviceModel> _recentOnlineDevices = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialPeerId != null) {
      _idController.text = widget.initialPeerId!;
    }
    _fetchRecentDevices();
  }

  @override
  void dispose() {
    _idController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _fetchRecentDevices() async {
    try {
      final repo = getIt<DeviceRepository>();
      final res = await repo.getDevices(current: 1, size: 6, status: 'online');
      if (mounted) {
        setState(() {
          _recentOnlineDevices = res.records;
        });
      }
    } catch (_) {}
  }

  bool _canControl() {
    try {
      final authState = context.read<AuthBloc>().state;
      if (authState is AuthAuthenticated) {
        return authState.userInfo.hasPermission(AppPermissions.devicesControl);
      }
    } catch (_) {}
    return false;
  }

  String _sessionErrorTitle(Object? statusCode) {
    if (statusCode == 403) return 'Không có quyền điều khiển';
    if (statusCode == 401) return 'Phiên đăng nhập hết hạn';
    return 'Không thể khởi tạo phiên';
  }

  Future<void> _submitConnection([String? directId, String? directHostname]) async {
    if (!_canControl()) {
      AppToast.error(context,
          title: 'Không có quyền',
          description: 'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị');
      return;
    }
    final rawId = directId ?? _idController.text.trim();
    final cleanId = rawId.replaceAll(' ', '');

    if (cleanId.isEmpty) {
      AppToast.warning(context,
          title: 'Thiếu thông tin',
          description: 'Vui lòng nhập ID máy trạm BVĐKKH - Remote cần điều khiển');
      return;
    }

    Map<String, dynamic>? preIssuedToken;
    if (getIt.isRegistered<DeviceRepository>()) {
      final res = await getIt<DeviceRepository>().requestSessionToken(cleanId);
      if (res['denied'] == true) {
        if (mounted) {
          AppToast.error(
            context,
            title: _sessionErrorTitle(res['status_code']),
            description: res['message']?.toString() ??
                'Không thể khởi tạo phiên kết nối từ máy chủ',
          );
        }
        return;
      }
      preIssuedToken = res;
    }

    if (!mounted) return;
    final password = _passwordController.text.isNotEmpty
        ? _passwordController.text
        : null;

    Navigator.of(context).pop();

    final manager = getIt<FloatingSessionManager>();
    manager.openSession(
      peerId: cleanId,
      hostname: directHostname,
      password: password,
      preIssuedToken: preIssuedToken,
    );
  }

  Future<void> _submitPopoutConnection([String? directId]) async {
    if (!_canControl()) {
      AppToast.error(context,
          title: 'Không có quyền',
          description: 'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị');
      return;
    }
    final rawId = directId ?? _idController.text.trim();
    final cleanId = rawId.replaceAll(' ', '');

    if (cleanId.isEmpty) {
      AppToast.warning(context,
          title: 'Thiếu thông tin',
          description: 'Vui lòng nhập ID máy trạm BVĐKKH - Remote cần điều khiển');
      return;
    }

    if (getIt.isRegistered<DeviceRepository>()) {
      final res = await getIt<DeviceRepository>().requestSessionToken(cleanId);
      if (res['denied'] == true) {
        if (mounted) {
          AppToast.error(
            context,
            title: _sessionErrorTitle(res['status_code']),
            description: res['message']?.toString() ??
                'Không thể khởi tạo phiên kết nối từ máy chủ',
          );
        }
        return;
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    openStandaloneWindow(
      '/web-client?peer=$cleanId',
      name: 'bvdkkh_popout_$cleanId',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border, width: 1),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: math.min(480.0, screenWidth - 32)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: colors.primary.withValues(alpha: 0.3)),
                    ),
                    child: Icon(Icons.cast_connected_rounded,
                        color: colors.primary, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Web Remote Desktop',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Điều khiển máy trạm từ xa trên cửa sổ nổi',
                          style: TextStyle(
                            color: colors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        color: colors.textSecondary, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 18),

              // Mã thiết bị Input
              Text(
                'Mã thiết bị máy trạm:',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _idController,
                autofocus: true,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                ),
                decoration: InputDecoration(
                  hintText: 'Ví dụ: 123 456 789',
                  prefixIcon: Icon(Icons.computer_rounded,
                      color: colors.primary, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(Icons.content_paste_rounded,
                        color: colors.textSecondary, size: 18),
                    tooltip: 'Dán từ bộ nhớ tạm',
                    onPressed: () async {
                      final data =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      if (data != null && data.text != null) {
                        _idController.text = data.text!;
                      }
                    },
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.primary, width: 1.5),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                onSubmitted: (_) => _submitConnection(),
              ),

              const SizedBox(height: 14),

              // Optional Password Input
              Text(
                'Mật khẩu điều khiển (Tùy chọn):',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passwordController,
                obscureText: !_isPasswordVisible,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Để trống nếu hệ thống tự điền mật khẩu lưu sẵn',
                  prefixIcon: Icon(Icons.lock_outline_rounded,
                      color: colors.textSecondary, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _isPasswordVisible
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      color: colors.textSecondary,
                      size: 18,
                    ),
                    onPressed: () => setState(
                        () => _isPasswordVisible = !_isPasswordVisible),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.primary, width: 1.5),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                onSubmitted: (_) => _submitConnection(),
              ),

              // Recent Online Devices Section
              if (_recentOnlineDevices.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  'Thiết bị đang Online gần đây:',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _recentOnlineDevices.map((dev) {
                    final cleanId = dev.deviceCode.replaceAll(' ', '');
                    final label = dev.hostname.isNotEmpty
                        ? dev.hostname
                        : cleanId;

                    return ActionChip(
                      avatar: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                        ),
                      ),
                      label: Text(label, style: const TextStyle(fontSize: 12)),
                      backgroundColor: colors.surfaceDark,
                      side: BorderSide(color: colors.border),
                      onPressed: () => _submitConnection(cleanId, dev.hostname),
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 24),

              // Action Buttons
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Hủy',
                        style: TextStyle(color: colors.textSecondary)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _submitPopoutConnection(),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Cửa sổ riêng (Pop-out)'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.border),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _submitConnection(),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Mở Cửa sổ nổi'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
