import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/local_host_provider.dart';
import 'remote_dialogs.dart';
import 'support_ticket_dialog.dart';

class RemoteDesktopSidebar extends HookConsumerWidget {
  const RemoteDesktopSidebar({
    super.key,
    this.onOpenSettings,
  });

  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final showPassword = useState(false);
    final localIp = useState('127.0.0.1');
    final p = context.palette;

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
            backgroundColor: isError ? AppTheme.crimsonUrgent : null,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }

    void copyValue(String value, String label) {
      if (value.trim().isEmpty) return;
      Clipboard.setData(ClipboardData(text: value));
      notify('Đã sao chép $label.');
    }

    final isReady = status.isServiceActive;
    final statusColor = isReady ? AppTheme.leafGreen : p.amberDot;
    final statusText = isReady ? 'Sẵn sàng (Online)' : 'Chưa kết nối dịch vụ';
    final formattedId = status.deviceCode.isNotEmpty
        ? formatDeviceCode(status.deviceCode)
        : 'Đang tải...';
    final hasTempPw = status.tempPassword.isNotEmpty;
    final maskedPw = hasTempPw
        ? (showPassword.value ? status.tempPassword : '••••••')
        : '------';
    final uiLocked = status.uiLocked;

    return ColoredBox(
      color: p.canvas,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. SOS / Emergency IT support card
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.crimsonSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.crimsonBorder, width: 1.5),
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
                          color: AppTheme.crimsonUrgent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.support_agent_rounded,
                          color: Colors.white,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'YÊU CẦU HỖ TRỢ IT KHẨN CẤP',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: p.crimsonInk,
                                letterSpacing: 0.2,
                              ),
                            ),
                            Text(
                              'Gửi yêu cầu trực tiếp tới Phòng CNTT (F8)',
                              style: TextStyle(
                                fontSize: 10,
                                color: p.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('f8-support-button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.crimsonUrgent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    onPressed: () => showSupportTicketDialog(context, ref),
                    icon: const Icon(
                      Icons.notification_important_rounded,
                      size: 16,
                    ),
                    label: const Text(
                      'GỬI YÊU CẦU HỖ TRỢ IT (SOS)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. YOUR DESK card (ID, password, quick permissions)
            Container(
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: p.surfaceSubtle,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(12),
                      ),
                      border: Border(bottom: BorderSide(color: p.border)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.computer_rounded,
                          size: 17,
                          color: p.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'THIẾT BỊ NÀY / YOUR DESK',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: p.inkPrimary,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Làm mới trạng thái máy trạm',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          icon: const Icon(Icons.refresh, size: 15),
                          onPressed: hostCtrl.refresh,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: statusColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    statusText,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              'LAN: ${localIp.value}',
                              style: AppTheme.tabular(
                                TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: p.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),

                        // ID Box
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.primary.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: p.primary.withValues(alpha: 0.32),
                              width: 1.2,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'MÃ ĐỊNH DANH THIẾT BỊ (YOUR ID)',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: p.inkSecondary,
                                  letterSpacing: 0.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: SelectableText(
                                      formattedId,
                                      key: const Key('local_remote_device_code'),
                                      style: AppTheme.tabular(
                                        TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 1.1,
                                          color: p.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  FilledButton.tonalIcon(
                                    key: const Key('copy-device-id-button'),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: status.deviceCode.isEmpty
                                        ? null
                                        : () => copyValue(
                                            status.deviceCode,
                                            'mã thiết bị',
                                          ),
                                    icon: const Icon(
                                      Icons.copy_rounded,
                                      size: 13,
                                    ),
                                    label: const Text(
                                      'Sao chép',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Password Box
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surfaceSubtle,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.border),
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
                                        fontWeight: FontWeight.w700,
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    key: const Key('refresh-temp-pw'),
                                    onTap: status.connected
                                        ? () {
                                            if (hostCtrl
                                                .refreshTempPassword()) {
                                              notify('Đã tạo mật khẩu tạm mới.');
                                            }
                                          }
                                        : null,
                                    child: Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                      color: p.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    key: const Key('edit-fixed-pw'),
                                    onTap: status.connected
                                        ? () async {
                                            final pw = await showDialog<String>(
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
                                                    : (ref
                                                              .read(
                                                                localHostProvider,
                                                              )
                                                              .error ??
                                                          'Không thể lưu mật khẩu.'),
                                                isError: !ok,
                                              );
                                            }
                                          }
                                        : null,
                                    child: Tooltip(
                                      message: 'Đặt / Đổi mật khẩu cố định',
                                      child: Icon(
                                        Icons.edit_outlined,
                                        size: 15,
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: SelectableText(
                                      maskedPw,
                                      key: const Key(
                                        'local_remote_temp_password',
                                      ),
                                      style: AppTheme.tabular(
                                        TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: showPassword.value
                                              ? 1.0
                                              : 2.0,
                                          color: p.inkPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    key: const Key('toggle-pw-visibility'),
                                    tooltip: showPassword.value
                                        ? 'Ẩn mật khẩu'
                                        : 'Hiện mật khẩu',
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: Icon(
                                      showPassword.value
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 16,
                                    ),
                                    onPressed: hasTempPw
                                        ? () => showPassword.value =
                                              !showPassword.value
                                        : null,
                                  ),
                                  IconButton(
                                    key: const Key('copy-temp-pw'),
                                    tooltip: 'Sao chép mật khẩu tạm',
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(
                                      Icons.copy_outlined,
                                      size: 16,
                                    ),
                                    onPressed: hasTempPw
                                        ? () => copyValue(
                                            status.tempPassword,
                                            'mật khẩu tạm',
                                          )
                                        : null,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Quick permission toggles
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'QUYỀN TRUY CẬP KHI KẾT NỐI',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: p.inkSecondary,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                            if (uiLocked)
                              Tooltip(
                                message: 'Đang khóa — mở khóa trong Cài đặt Remote',
                                child: InkWell(
                                  onTap: onOpenSettings,
                                  child: Icon(
                                    Icons.lock_outline,
                                    size: 14,
                                    color: p.amberDot,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        _QuickPermTile(
                          label: 'Chuột & Bàn phím',
                          value: status.boolSetting(
                            'allow_keyboard',
                            fallback: true,
                          ),
                          enabled: status.connected && !uiLocked,
                          onChanged: (v) =>
                              hostCtrl.updateHostSettings({'allow_keyboard': v}),
                        ),
                        _QuickPermTile(
                          label: 'Đồng bộ Clipboard',
                          value: status.boolSetting(
                            'allow_clipboard',
                            fallback: true,
                          ),
                          enabled: status.connected && !uiLocked,
                          onChanged: (v) => hostCtrl.updateHostSettings({
                            'allow_clipboard': v,
                          }),
                        ),
                        _QuickPermTile(
                          label: 'Truyền tệp tin',
                          value: status.boolSetting(
                            'allow_file_transfer',
                            fallback: true,
                          ),
                          enabled: status.connected && !uiLocked,
                          onChanged: (v) => hostCtrl.updateHostSettings({
                            'allow_file_transfer': v,
                          }),
                        ),
                        _QuickPermTile(
                          label: 'Truyền âm thanh',
                          value: status.boolSetting(
                            'allow_audio',
                            fallback: true,
                          ),
                          enabled: status.connected && !uiLocked,
                          onChanged: (v) =>
                              hostCtrl.updateHostSettings({'allow_audio': v}),
                        ),
                        _QuickPermTile(
                          label: 'In ấn từ xa',
                          value: status.boolSetting(
                            'allow_remote_printer',
                            fallback: true,
                          ),
                          enabled: status.connected && !uiLocked,
                          onChanged: (v) => hostCtrl.updateHostSettings({
                            'allow_remote_printer': v,
                          }),
                        ),
                        if (onOpenSettings != null) ...[
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: onOpenSettings,
                            icon: const Icon(Icons.tune_outlined, size: 15),
                            label: const Text(
                              'Mở cài đặt Remote đầy đủ',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3. Telemetry card
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.monitor_heart_outlined,
                        size: 15,
                        color: p.inkSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'THÔNG SỐ MÁY TRẠM',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: p.inkSecondary,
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
                            color: p.crimsonSoft,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'VIP Lock',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: p.crimsonInk,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _InfoLine(
                    label: 'Tên máy',
                    value: status.hostname.isNotEmpty
                        ? status.hostname
                        : Platform.localHostname,
                  ),
                  _InfoLine(
                    label: 'CPU',
                    value: '${Platform.numberOfProcessors} nhân xử lý',
                  ),
                  _InfoLine(
                    label: 'Hệ điều hành',
                    value: Platform.operatingSystem.toUpperCase(),
                  ),
                  _InfoLine(
                    label: 'Host Service',
                    value: status.version.isNotEmpty
                        ? 'v${status.version} (${status.serviceRunning ? "Running" : "Stopped"})'
                        : 'Chưa phản hồi',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickPermTile extends StatelessWidget {
  const _QuickPermTile({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: enabled
                    ? context.palette.inkPrimary
                    : context.palette.inkMuted,
              ),
            ),
          ),
          Transform.scale(
            scale: 0.72,
            alignment: Alignment.centerRight,
            child: Switch(
              value: value,
              onChanged: enabled ? onChanged : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: context.palette.inkMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.tabular(
                TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: context.palette.inkPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
