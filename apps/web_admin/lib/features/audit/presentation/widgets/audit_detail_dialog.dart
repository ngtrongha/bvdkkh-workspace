import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/audit_model.dart';

class AuditDetailDialog extends StatelessWidget {
  final AuditModel audit;

  const AuditDetailDialog({super.key, required this.audit});

  static Future<void> show(BuildContext context, AuditModel audit) {
    return showDialog(
      context: context,
      builder: (ctx) => AuditDetailDialog(audit: audit),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: colors.primary.withValues(alpha: 0.3)),
                      ),
                      child: Icon(Icons.verified_user_rounded,
                          color: colors.primary, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Chi tiết Nhật ký Kết nối',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Bản ghi kiểm toán an toàn thông tin hệ thống',
                            style: TextStyle(
                                color: colors.textSecondary, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded,
                          color: colors.textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Divider(color: colors.border, height: 1),
                const SizedBox(height: 20),

                // Diễn giải trực quan (Story card)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.surfaceDark,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        audit.isAuthenticatedSession
                            ? Icons.verified_user_rounded
                            : Icons.info_outline_rounded,
                        color: audit.isAuthenticatedSession
                            ? colors.primary
                            : colors.warning,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              audit.isAuthenticatedSession
                                  ? 'Tóm tắt phiên điều khiển:'
                                  : 'Tóm tắt yêu cầu kết nối:',
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 4),
                            RichText(
                              text: TextSpan(
                                style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 13,
                                    height: 1.4),
                                children: audit.isAuthenticatedSession
                                    ? [
                                        const TextSpan(
                                            text: 'Máy Kỹ thuật viên '),
                                        TextSpan(
                                          text: audit.peerName.isNotEmpty
                                              ? '${audit.fromId} (${audit.peerName})'
                                              : audit.fromId,
                                          style: TextStyle(
                                              color: colors.primary,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const TextSpan(
                                            text:
                                                ' đã kết nối điều khiển đến máy trạm '),
                                        TextSpan(
                                          text: audit.toHostname.isNotEmpty
                                              ? '${audit.toHostname} (${audit.toId})'
                                              : (audit.toId.isNotEmpty
                                                  ? audit.toId
                                                  : 'Chưa rõ'),
                                          style: TextStyle(
                                              color: colors.textPrimary,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const TextSpan(text: ' vào lúc '),
                                        TextSpan(
                                          text: audit.createdAt,
                                          style: TextStyle(
                                              color: colors.textPrimary,
                                              fontWeight: FontWeight.w600),
                                        ),
                                        if (audit.closedAt.isNotEmpty) ...[
                                          const TextSpan(
                                              text: ' và kết thúc lúc '),
                                          TextSpan(
                                            text: audit.closedAt,
                                            style: TextStyle(
                                                color: colors.textPrimary,
                                                fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                        const TextSpan(text: '.'),
                                      ]
                                    : [
                                        const TextSpan(
                                            text:
                                                'Ghi nhận yêu cầu mở kết nối mạng từ địa chỉ IP '),
                                        TextSpan(
                                          text: audit.ip.isNotEmpty
                                              ? audit.ip
                                              : 'Chưa rõ',
                                          style: TextStyle(
                                              color: colors.warning,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const TextSpan(text: ' tới máy trạm '),
                                        TextSpan(
                                          text: audit.toHostname.isNotEmpty
                                              ? '${audit.toHostname} (${audit.toId})'
                                              : (audit.toId.isNotEmpty
                                                  ? audit.toId
                                                  : 'Chưa rõ'),
                                          style: TextStyle(
                                              color: colors.textPrimary,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const TextSpan(text: ' vào lúc '),
                                        TextSpan(
                                          text: audit.createdAt,
                                          style: TextStyle(
                                              color: colors.textPrimary,
                                              fontWeight: FontWeight.w600),
                                        ),
                                        const TextSpan(
                                            text:
                                                ' (chưa có danh tính máy điều khiển được xác thực).'),
                                      ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Danh sách thông số chi tiết
                _buildInfoRow(
                  colors,
                  'Trạng thái / Loại tác vụ:',
                  audit.friendlyActionTitle,
                  icon: Icons.bolt_rounded,
                  badgeText: audit.isAuthenticatedSession
                      ? 'Đã xác thực'
                      : 'Khởi tạo / Chưa xác thực',
                  badgeColor: audit.isAuthenticatedSession
                      ? colors.success
                      : colors.warning,
                ),
                if (audit.isAuthenticatedSession) ...[
                  _buildInfoRow(
                      colors, 'Máy thực hiện (From ID):', audit.fromId,
                      isMonospace: true, canCopy: true, context: context),
                  if (audit.peerName.isNotEmpty)
                    _buildInfoRow(colors, 'Tên máy KTV:', audit.peerName),
                ] else ...[
                  _buildInfoRow(colors, 'Máy thực hiện (From):',
                      'Chưa xác thực danh tính (từ IP: ${audit.ip})'),
                ],
                _buildInfoRow(
                    colors,
                    'Máy nhận điều khiển (To):',
                    audit.toHostname.isNotEmpty
                        ? '${audit.toHostname} (${audit.toId})'
                        : (audit.toId.isNotEmpty ? audit.toId : '—'),
                    isMonospace: true,
                    canCopy: true,
                    context: context),
                _buildInfoRow(
                  colors,
                  'Địa chỉ IP & Vị trí mạng:',
                  '${audit.ip.isNotEmpty ? audit.ip : "—"} (${audit.networkType})',
                  badgeText: audit.isInternalNetwork ? 'Nội bộ BV' : 'Internet',
                  badgeColor:
                      audit.isInternalNetwork ? colors.success : colors.warning,
                ),
                _buildInfoRow(colors, 'Thời điểm bắt đầu:',
                    audit.createdAt.isNotEmpty ? audit.createdAt : '—',
                    icon: Icons.access_time_rounded),
                if (audit.closedAt.isNotEmpty)
                  _buildInfoRow(colors, 'Thời điểm kết thúc:', audit.closedAt,
                      icon: Icons.timer_off_rounded),
                if (audit.note.isNotEmpty)
                  _buildInfoRow(colors, 'Ghi chú phiên:', audit.note,
                      icon: Icons.edit_note_rounded),
                if (audit.sessionId.isNotEmpty)
                  _buildInfoRow(
                      colors, 'Mã phiên (Session ID):', audit.sessionId,
                      isMonospace: true, canCopy: true, context: context),
                if (audit.connId.isNotEmpty)
                  _buildInfoRow(
                      colors, 'Mã kết nối (Connection ID):', audit.connId,
                      isMonospace: true),

                const SizedBox(height: 20),

                // Footer Action
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: colors.primaryButtonText,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Đã hiểu / Đóng',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow(
    AppColorPalette colors,
    String label,
    String value, {
    IconData? icon,
    bool isMonospace = false,
    bool canCopy = false,
    BuildContext? context,
    String? badgeText,
    Color? badgeColor,
  }) {
    final labelWidget = SizedBox(
      width: 190,
      child: Text(
        label,
        style: TextStyle(
            color: colors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500),
      ),
    );
    final valueRow = Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: colors.primary),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 13,
              fontWeight: isMonospace ? FontWeight.bold : FontWeight.w500,
              fontFamily: isMonospace ? 'monospace' : null,
            ),
          ),
        ),
        if (badgeText != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: (badgeColor ?? colors.primary).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color:
                        (badgeColor ?? colors.primary).withValues(alpha: 0.3)),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  color: badgeColor ?? colors.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
        if (canCopy && context != null && value.isNotEmpty && value != '—') ...[
          const SizedBox(width: 6),
          InkWell(
            onTap: () {
              Clipboard.setData(ClipboardData(text: value));
              AppToast.info(
                context,
                title: 'Đã sao chép',
                description: 'Đã sao chép vào bộ nhớ đệm',
                autoCloseDuration: const Duration(seconds: 2),
              );
            },
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.all(2.0),
              child: Icon(Icons.copy_rounded,
                  size: 14, color: colors.textSecondary),
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 420
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [labelWidget, valueRow],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [labelWidget, Expanded(child: valueRow)],
              ),
      ),
    );
  }
}
