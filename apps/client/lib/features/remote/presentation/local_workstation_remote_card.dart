import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/local_host_provider.dart';

class LocalWorkstationRemoteCard extends HookConsumerWidget {
  const LocalWorkstationRemoteCard({
    super.key,
    this.onDarkSurface = false,
    this.compact = false,
  });

  final bool onDarkSurface;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final showPassword = useState(false);
    final p = context.palette;

    final bgColor = onDarkSurface
        ? Colors.white.withValues(alpha: 0.08)
        : p.surfaceSubtle;
    final borderColor = onDarkSurface
        ? Colors.white.withValues(alpha: 0.16)
        : p.border;
    final titleColor = onDarkSurface ? Colors.white : p.inkPrimary;
    final mutedColor = onDarkSurface ? AppTheme.onRailMuted : p.inkSecondary;
    final iconColor = onDarkSurface ? AppTheme.onRail : p.inkSecondary;
    final codeBg = onDarkSurface
        ? Colors.black.withValues(alpha: 0.22)
        : p.surface;

    final serviceActive = status.isServiceActive;
    final pillColor = serviceActive ? AppTheme.leafGreen : p.amberDot;
    final pillText = serviceActive
        ? 'Dịch vụ nền: Đang chạy'
        : 'Đang chờ dịch vụ';

    final formattedId = status.deviceCode.isNotEmpty
        ? formatDeviceCode(status.deviceCode)
        : 'Đang tải...';
    final hasTempPw = status.tempPassword.isNotEmpty;
    final displayPw = hasTempPw
        ? (showPassword.value ? status.tempPassword : '••••••')
        : '—';

    void copyText(String value, String label) {
      if (value.trim().isEmpty) return;
      Clipboard.setData(ClipboardData(text: value));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Đã sao chép $label'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }

    return Container(
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.desktop_windows_rounded,
                size: compact ? 16 : 18,
                color: onDarkSurface ? Colors.white : AppTheme.primaryBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Điều khiển từ xa — Máy này',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 13 : 14,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Làm mới trạng thái máy trạm',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                color: iconColor,
                icon: const Icon(Icons.refresh, size: 16),
                onPressed: () => ref.read(localHostProvider.notifier).refresh(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: pillColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: pillColor.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: pillColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      pillText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: onDarkSurface ? Colors.white : titleColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: compact ? 10 : 12),
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 8 : 10,
            ),
            decoration: BoxDecoration(
              color: codeBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Mã máy (ID 9 số)',
                  style: TextStyle(fontSize: 11, color: mutedColor),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        formattedId,
                        key: const Key('local_remote_device_code'),
                        style: AppTheme.tabular(
                          TextStyle(
                            fontSize: compact ? 18 : 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: titleColor,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Sao chép mã máy',
                      visualDensity: VisualDensity.compact,
                      color: iconColor,
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      onPressed: status.deviceCode.isEmpty
                          ? null
                          : () => copyText(status.deviceCode, 'mã máy'),
                    ),
                  ],
                ),
                Divider(height: compact ? 12 : 16, color: borderColor),
                Text(
                  'Mật khẩu tạm (1 lần)',
                  style: TextStyle(fontSize: 11, color: mutedColor),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        displayPw,
                        key: const Key('local_remote_temp_password'),
                        style: AppTheme.tabular(
                          TextStyle(
                            fontSize: compact ? 15 : 17,
                            fontWeight: FontWeight.w600,
                            letterSpacing: showPassword.value ? 1.0 : 2.0,
                            color: titleColor,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: showPassword.value
                          ? 'Ẩn mật khẩu tạm'
                          : 'Hiện mật khẩu tạm',
                      visualDensity: VisualDensity.compact,
                      color: iconColor,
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
                          ? () => showPassword.value = !showPassword.value
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Sao chép mật khẩu tạm',
                      visualDensity: VisualDensity.compact,
                      color: iconColor,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.copy_outlined, size: 16),
                      onPressed: hasTempPw
                          ? () => copyText(status.tempPassword, 'mật khẩu tạm')
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Đổi mật khẩu tạm mới',
                      visualDensity: VisualDensity.compact,
                      color: iconColor,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.autorenew_rounded, size: 16),
                      onPressed: status.connected
                          ? () => ref
                                .read(localHostProvider.notifier)
                                .refreshTempPassword()
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (status.hostname.isNotEmpty)
                Text(
                  status.hostname,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: mutedColor),
                ),
              if (status.vipLocked)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: p.crimsonDot.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'VIP Lock',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: onDarkSurface ? Colors.white : p.crimsonInk,
                    ),
                  ),
                ),
              Text(
                'LAN nội bộ',
                style: TextStyle(fontSize: 11, color: mutedColor),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
