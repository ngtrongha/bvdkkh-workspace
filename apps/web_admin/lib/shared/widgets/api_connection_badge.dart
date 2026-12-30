// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:material_ui/material_ui.dart';
import '../../core/network/api_connection_status.dart';
import '../../core/network/api_endpoint_interceptor.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

class ApiConnectionBadge extends StatelessWidget {
  const ApiConnectionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.of(context);
    return ValueListenableBuilder<ApiConnection>(
      valueListenable: apiConnectionStatus,
      builder: (context, connection, _) {
        final origin = connection.origin;
        final internal = origin != null && isHospitalApi(Uri.parse(origin));
        final route = origin == null
            ? 'Chưa xác định'
            : internal
                ? 'Nội bộ (LAN)'
                : 'Tùy chỉnh';
        final label = 'API: $route${connection.failed ? ' · Lỗi' : ''}';
        final dotColor = connection.failed
            ? palette.danger
            : origin == null
                ? palette.textMuted
                : internal
                    ? palette.primary
                    : palette.info;
        final detail = origin == null
            ? 'Chưa có phản hồi API trong phiên này.'
            : '$origin\n${connection.failed ? 'Yêu cầu gần nhất gặp lỗi kết nối.' : 'Đường API của phản hồi gần nhất.'}';
        return Tooltip(
          message:
              '$label\n$detail\nTrạng thái API độc lập với phiên điều khiển từ xa.',
          triggerMode: TooltipTriggerMode.tap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: palette.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppDesignTokens.mono(
                      connection.failed
                          ? palette.danger
                          : palette.textSecondary,
                      size: 11,
                      weight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
