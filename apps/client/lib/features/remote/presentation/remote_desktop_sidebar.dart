import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../providers/local_host_provider.dart';
import 'remote_dialogs.dart';
import 'remote_stitch_colors.dart';
import 'support_ticket_dialog.dart';

class RemoteDesktopSidebar extends HookConsumerWidget {
  const RemoteDesktopSidebar({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final showPassword = useState(false);
    final localIp = useState('127.0.0.1');

    final isDark = RemoteStitchColors.isDark(context);
    final hairline = RemoteStitchColors.hairlineOf(context);
    final surface = RemoteStitchColors.surfaceOf(context);
    final canvas = RemoteStitchColors.canvasOf(context);
    final headerBg = RemoteStitchColors.cardHeaderOf(context);
    final innerBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final idBoxBg = RemoteStitchColors.idBoxOf(context);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);

    useEffect(() {
      var cancelled = false;
      () async {
        try {
          final interfaces = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
            includeLoopback: false,
          );
          String? primary;
          String? fallback;
          for (final iface in interfaces) {
            final name = iface.name.toLowerCase();
            final isVirtual =
                name.contains('vethernet') ||
                name.contains('virtual') ||
                name.contains('wsl') ||
                name.contains('vmware') ||
                name.contains('loopback');
            for (final addr in iface.addresses) {
              if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
                if (!isVirtual) {
                  primary ??= addr.address;
                } else {
                  fallback ??= addr.address;
                }
              }
            }
            if (primary != null) break;
          }
          if (!cancelled && (primary ?? fallback) != null) {
            localIp.value = (primary ?? fallback)!;
          }
        } catch (_) {}
      }();
      return () {
        cancelled = true;
      };
    }, const []);

    void notify(String msg, {bool isError = false}) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: isError ? RemoteStitchColors.emergencyRed : null,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }

    final isReady = status.isServiceActive;
    final statusColor = isReady
        ? RemoteStitchColors.statusGreen
        : RemoteStitchColors.statusRed;
    final formattedId = status.deviceCode.isNotEmpty
        ? formatDeviceCode(status.deviceCode)
        : '--- --- ---';
    final hasTempPw = status.tempPassword.isNotEmpty;
    final maskedPw = hasTempPw
        ? (showPassword.value ? status.tempPassword : '••••••')
        : '------';
    final uiLocked = status.uiLocked;

    return Theme(
      data: Theme.of(context).copyWith(
        switchTheme: RemoteStitchColors.switchTheme(context),
      ),
      child: ColoredBox(
        color: canvas,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Stitch Emergency SOS Card
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF450A0A).withValues(alpha: 0.35)
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: RemoteStitchColors.statusRed.withValues(alpha: 0.5),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: RemoteStitchColors.statusRed,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.emergency_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'YÊU CẦU HỖ TRỢ IT KHẨN CẤP',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: RemoteStitchColors.emergencyRed,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Gửi yêu cầu hỗ trợ kỹ thuật trực tiếp tới phòng CNTT',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      key: const Key('f8-support-button'),
                      icon: const Icon(
                        Icons.notification_important_rounded,
                        size: 16,
                      ),
                      label: const Text(
                        'GỬI YÊU CẦU HỖ TRỢ IT (SOS)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.3,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RemoteStitchColors.emergencyRed,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        elevation: 0,
                      ),
                      onPressed: () => showSupportTicketDialog(context, ref),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Stitch THIẾT BỊ NÀY / YOUR DESK Card
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: headerBg,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(12),
                        ),
                        border: Border(bottom: BorderSide(color: hairline)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.computer_rounded,
                            size: 18,
                            color: RemoteStitchColors.clinicalTeal,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'THIẾT BỊ NÀY / YOUR DESK',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: textPrimary,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: statusColor.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: statusColor,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  isReady
                                      ? 'Sẵn sàng (Online)'
                                      : 'Chưa kết nối',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: statusColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Local IP Row
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: innerBg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: hairline),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Địa chỉ mạng nội bộ:',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  localIp.value,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'monospace',
                                    color: RemoteStitchColors.clinicalTeal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),

                          // YOUR ID Box
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: idBoxBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: RemoteStitchColors.clinicalTeal
                                    .withValues(alpha: 0.35),
                                width: 1.5,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MÃ ĐỊNH DANH THIẾT BỊ (YOUR ID)',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: textSecondary,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: SelectableText(
                                        formattedId,
                                        key: const Key(
                                          'local_remote_device_code',
                                        ),
                                        style: const TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          fontFamily: 'monospace',
                                          color: RemoteStitchColors.idTeal,
                                          letterSpacing: 1.2,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    ElevatedButton.icon(
                                      key: const Key('copy-device-id-button'),
                                      icon: const Icon(
                                        Icons.copy_rounded,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'Sao chép ID',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor:
                                            RemoteStitchColors.clinicalTeal,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        elevation: 0,
                                      ),
                                      onPressed: status.deviceCode.isEmpty
                                          ? null
                                          : () {
                                              Clipboard.setData(
                                                ClipboardData(
                                                  text: status.deviceCode,
                                                ),
                                              );
                                              notify('Đã sao chép mã thiết bị.');
                                            },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),

                          // ONE-TIME KEY Box
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: innerBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: hairline),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'MẬT KHẨU PHIÊN (ONE-TIME KEY)',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: textSecondary,
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      key: const Key('refresh-temp-pw'),
                                      onTap: status.connected
                                          ? () {
                                              if (hostCtrl
                                                  .refreshTempPassword()) {
                                                notify(
                                                  'Đã làm mới mật khẩu tạm.',
                                                );
                                              }
                                            }
                                          : null,
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.refresh_rounded,
                                            size: 13,
                                            color: RemoteStitchColors
                                                .clinicalTeal,
                                          ),
                                          SizedBox(width: 3),
                                          Text(
                                            'Làm mới mã',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: RemoteStitchColors
                                                  .clinicalTeal,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    InkWell(
                                      key: const Key('edit-fixed-pw'),
                                      onTap: status.connected
                                          ? () async {
                                              final pw =
                                                  await showDialog<String>(
                                                    context: context,
                                                    builder: (_) =>
                                                        SetFixedPasswordDialog(
                                                          hasExisting: status
                                                              .hasCustomPassword,
                                                        ),
                                                  );
                                              if (pw != null) {
                                                final ok = hostCtrl
                                                    .setFixedPassword(pw);
                                                notify(
                                                  ok
                                                      ? (pw.isEmpty
                                                            ? 'Đã xóa mật khẩu cố định.'
                                                            : 'Đã cập nhật mật khẩu cố định.')
                                                      : 'Không thể lưu mật khẩu.',
                                                  isError: !ok,
                                                );
                                              }
                                            }
                                          : null,
                                      child: Tooltip(
                                        message: 'Đặt / Đổi mật khẩu cố định',
                                        child: Icon(
                                          Icons.edit_outlined,
                                          size: 13,
                                          color: textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 4,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  alignment: WrapAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SelectableText(
                                          maskedPw,
                                          key: const Key(
                                            'local_remote_temp_password',
                                          ),
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                            fontFamily: 'monospace',
                                            letterSpacing: 1.2,
                                            color: textPrimary,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        SizedBox(
                                          width: 28,
                                          height: 28,
                                          child: IconButton(
                                            key: const Key(
                                              'toggle-pw-visibility',
                                            ),
                                            padding: EdgeInsets.zero,
                                            icon: Icon(
                                              showPassword.value
                                                  ? Icons.visibility_off_rounded
                                                  : Icons.visibility_rounded,
                                              size: 16,
                                              color: textSecondary,
                                            ),
                                            tooltip: showPassword.value
                                                ? 'Ẩn mật khẩu'
                                                : 'Hiện mật khẩu',
                                            onPressed: hasTempPw
                                                ? () => showPassword.value =
                                                      !showPassword.value
                                                : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                    OutlinedButton.icon(
                                      key: const Key('copy-temp-pw'),
                                      icon: const Icon(
                                        Icons.key_rounded,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'Sao chép mật khẩu',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: textPrimary,
                                        side: BorderSide(color: hairline),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                      ),
                                      onPressed: hasTempPw
                                          ? () {
                                              Clipboard.setData(
                                                ClipboardData(
                                                  text: status.tempPassword,
                                                ),
                                              );
                                              notify(
                                                'Đã sao chép mật khẩu tạm.',
                                              );
                                            }
                                          : null,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // Exact 4 Stitch permission toggles
                          Text(
                            'QUYỀN TRUY CẬP KHI KẾT NỐI',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: textSecondary,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _PermissionToggleRow(
                            rowKey: const Key('perm-row-keyboard'),
                            innerBg: innerBg,
                            hairline: hairline,
                            textPrimary: textPrimary,
                            icon: Icons.mouse_outlined,
                            title: 'Cho phép điều khiển chuột/phím',
                            value: status.boolSetting(
                              'allow_keyboard',
                              fallback: true,
                            ),
                            onChanged: status.connected && !uiLocked
                                ? (v) => hostCtrl.updateHostSettings({
                                    'permission_profile': 'custom',
                                    'allow_keyboard': v,
                                  })
                                : null,
                          ),
                          const SizedBox(height: 8),
                          _PermissionToggleRow(
                            rowKey: const Key('perm-row-clipboard'),
                            innerBg: innerBg,
                            hairline: hairline,
                            textPrimary: textPrimary,
                            icon: Icons.content_paste_outlined,
                            title: 'Cho phép đồng bộ Clipboard',
                            value: status.boolSetting(
                              'allow_clipboard',
                              fallback: true,
                            ),
                            onChanged: status.connected && !uiLocked
                                ? (v) => hostCtrl.updateHostSettings({
                                    'permission_profile': 'custom',
                                    'allow_clipboard': v,
                                  })
                                : null,
                          ),
                          const SizedBox(height: 8),
                          _PermissionToggleRow(
                            rowKey: const Key('perm-row-recording'),
                            innerBg: innerBg,
                            hairline: hairline,
                            textPrimary: textPrimary,
                            icon: Icons.videocam_outlined,
                            title: 'Ghi hình phiên hỗ trợ (Tuân thủ y tế)',
                            value: status.boolSetting('auto_record_incoming'),
                            onChanged: status.connected && !uiLocked
                                ? (v) => hostCtrl.updateHostSettings({
                                    'auto_record_incoming': v,
                                  })
                                : null,
                          ),
                          const SizedBox(height: 8),
                          _PermissionToggleRow(
                            rowKey: const Key('perm-row-privacy'),
                            switchKey: const Key('privacy-curtain-switch'),
                            innerBg: innerBg,
                            hairline: hairline,
                            textPrimary: textPrimary,
                            icon: Icons.visibility_off_outlined,
                            title: 'Màn hình riêng tư',
                            value: status.privacyCurtainActive,
                            onChanged: status.connected
                                ? (v) => hostCtrl.setPrivacyCurtain(v)
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 3. Stitch THÔNG SỐ MÁY TRẠM Card
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: headerBg,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(12),
                        ),
                        border: Border(bottom: BorderSide(color: hairline)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.memory_rounded,
                            size: 16,
                            color: RemoteStitchColors.clinicalTeal,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'THÔNG SỐ MÁY TRẠM',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: textPrimary,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          if (status.vipLocked)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: RemoteStitchColors.emergencyRed
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'VIP Lock',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: RemoteStitchColors.emergencyRed,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          _TelemetryRow(
                            label: 'Tên máy trạm (Hostname):',
                            value: status.hostname.isNotEmpty
                                ? status.hostname
                                : Platform.localHostname,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                            isHighlight: true,
                          ),
                          Divider(height: 12, color: hairline),
                          _TelemetryRow(
                            label: 'Hệ điều hành / Phiên bản:',
                            value: Platform.operatingSystemVersion,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                          Divider(height: 12, color: hairline),
                          _TelemetryRow(
                            label: 'Bộ vi xử lý (CPU):',
                            value: '${Platform.numberOfProcessors} nhân CPU',
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                          Divider(height: 12, color: hairline),
                          _TelemetryRow(
                            label: 'Địa chỉ IP nội bộ:',
                            value: localIp.value,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                            isHighlight: true,
                          ),
                          Divider(height: 12, color: hairline),
                          _TelemetryRow(
                            label: 'Host Service:',
                            value: status.version.isNotEmpty
                                ? 'v${status.version} (${status.serviceRunning ? "Running" : "Stopped"})'
                                : 'Chưa phản hồi',
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionToggleRow extends StatelessWidget {
  const _PermissionToggleRow({
    this.rowKey,
    this.switchKey,
    required this.innerBg,
    required this.hairline,
    required this.textPrimary,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final Key? rowKey;
  final Key? switchKey;
  final Color innerBg;
  final Color hairline;
  final Color textPrimary;
  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Container(
      key: rowKey,
      height: RemoteStitchColors.controlHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: innerBg,
        borderRadius: BorderRadius.circular(RemoteStitchColors.controlRadius),
        border: Border.all(color: hairline),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: enabled
                ? RemoteStitchColors.clinicalTeal
                : RemoteStitchColors.textMutedOf(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: enabled
                    ? textPrimary
                    : RemoteStitchColors.textSecondaryOf(context),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Transform.scale(
            scale: 0.78,
            alignment: Alignment.centerRight,
            child: Switch(
              key: switchKey,
              value: value,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _TelemetryRow extends StatelessWidget {
  const _TelemetryRow({
    required this.label,
    required this.value,
    required this.textPrimary,
    required this.textSecondary,
    this.isHighlight = false,
  });

  final String label;
  final String value;
  final Color textPrimary;
  final Color textSecondary;
  final bool isHighlight;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Clipboard.setData(ClipboardData(text: value)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: textSecondary),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: value,
              child: Text(
                value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isHighlight ? FontWeight.bold : FontWeight.w600,
                  fontFamily: isHighlight ? 'monospace' : null,
                  color: isHighlight
                      ? RemoteStitchColors.clinicalTeal
                      : textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
