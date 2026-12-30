import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/wol_log_model.dart';

class WolLogDetailDialog extends StatelessWidget {
  final WolLogModel log;

  const WolLogDetailDialog({super.key, required this.log});

  static Future<void> show(BuildContext context, WolLogModel log) {
    return showDialog(
      context: context,
      builder: (ctx) => WolLogDetailDialog(log: log),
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
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(22.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Header
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color:
                          (log.isBootSuccess ? colors.success : colors.primary)
                              .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (log.isBootSuccess
                                ? colors.success
                                : colors.primary)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    child: Icon(
                      Icons.power_settings_new_rounded,
                      color:
                          log.isBootSuccess ? colors.success : colors.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chi tiết Nhật Ký Bật Nguồn (WOL)',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Mã bản ghi #${log.id} • Thời điểm: ${log.createdAt.isNotEmpty ? log.createdAt : "—"}',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon:
                        Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 14),

              // 2. 4-Stage Stepper / Timeline (Scrollable)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      // Giai đoạn 1: Máy gửi lệnh & Thiết bị đích
                      _buildStageCard(
                        context: context,
                        colors: colors,
                        stageNumber: 1,
                        stageTitle: 'Yêu cầu Phát lệnh & Thiết bị Đích',
                        statusBadge: 'Đã gửi yêu cầu',
                        statusColor: colors.primary,
                        icon: Icons.send_rounded,
                        content: Column(
                          children: [
                            _buildInfoRow(
                              colors,
                              'Máy gửi lệnh (Caller):',
                              log.friendlyCaller,
                              isMonospace: true,
                              copyable: log.senderId.isNotEmpty,
                              onCopy: () =>
                                  _copy(context, log.senderId, 'ID máy gửi'),
                            ),
                            if (log.senderIp.isNotEmpty)
                              _buildInfoRow(colors, 'IP máy gửi:', log.senderIp,
                                  isMonospace: true),
                            _buildInfoRow(
                              colors,
                              'Thiết bị cần bật (Target):',
                              log.friendlyTarget,
                              isMonospace: true,
                              copyable: log.deviceCode.isNotEmpty,
                              onCopy: () =>
                                  _copy(context, log.deviceCode, 'ID máy đích'),
                            ),
                            _buildInfoRow(
                              colors,
                              'Địa chỉ MAC đích:',
                              log.macs.isNotEmpty ? log.macs : '—',
                              isMonospace: true,
                              copyable: log.macs.isNotEmpty,
                              onCopy: () =>
                                  _copy(context, log.macs, 'Địa chỉ MAC'),
                            ),
                            if (log.subnet.isNotEmpty)
                              _buildInfoRow(colors, 'Mạng con (Subnet):',
                                  '${log.subnet}.x / 24',
                                  isMonospace: true),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Giai đoạn 2: Server Tiếp nhận Job
                      () {
                        final bool isJobSuccess = log.jobStatus.toLowerCase() ==
                                'success' ||
                            (log.jobStatus.isEmpty && log.status != 'failed') ||
                            log.status == 'dispatched' ||
                            log.status == 'sent';
                        return _buildStageCard(
                          context: context,
                          colors: colors,
                          stageNumber: 2,
                          stageTitle: 'Máy chủ Tiếp nhận Job (Server Receive)',
                          statusBadge: isJobSuccess
                              ? 'Tiếp nhận thành công'
                              : 'Bị từ chối',
                          statusColor:
                              isJobSuccess ? colors.success : colors.danger,
                          icon: Icons.dns_rounded,
                          content: Column(
                            children: [
                              _buildInfoRow(
                                colors,
                                'Trạng thái tiếp nhận:',
                                isJobSuccess
                                    ? 'Hợp lệ & Đã tạo Job'
                                    : (log.detail.isNotEmpty
                                        ? log.detail
                                        : 'Từ chối (Lỗi xác thực thiết bị/MAC)'),
                              ),
                              _buildInfoRow(
                                  colors,
                                  'Thời điểm tạo job:',
                                  log.createdAt.isNotEmpty
                                      ? log.createdAt
                                      : '—'),
                            ],
                          ),
                        );
                      }(),
                      const SizedBox(height: 10),

                      // Giai đoạn 3: Tìm máy trung gian (Relay) & Phát Magic Packet
                      _buildStageCard(
                        context: context,
                        colors: colors,
                        stageNumber: 3,
                        stageTitle: 'Tìm Máy Trung Gian (Relay) & Phát Gói Tin',
                        statusBadge: log.status == 'sent'
                            ? 'Đã phát gói tin'
                            : (log.status == 'dispatched'
                                ? 'Đã đẩy sang Relay'
                                : (log.status == 'failed'
                                    ? 'Phát thất bại'
                                    : 'Đang trong hàng đợi')),
                        statusColor: log.status == 'sent'
                            ? colors.success
                            : (log.status == 'failed'
                                ? colors.danger
                                : colors.warning),
                        icon: Icons.cell_tower_rounded,
                        content: Column(
                          children: [
                            _buildInfoRow(
                              colors,
                              'Máy trung gian gọi (Relay):',
                              log.friendlyRelay,
                              isMonospace: log.relayDeviceId.isNotEmpty &&
                                  log.relayDeviceId != 'SERVER_DIRECT',
                              copyable: log.relayDeviceId.isNotEmpty &&
                                  log.relayDeviceId != 'SERVER_DIRECT',
                              onCopy: () => _copy(
                                  context, log.relayDeviceId, 'ID máy Relay'),
                            ),
                            if (log.relayIp.isNotEmpty)
                              _buildInfoRow(
                                  colors, 'Địa chỉ IP Relay:', log.relayIp,
                                  isMonospace: true),
                            _buildInfoRow(colors, 'Phương thức phát:',
                                log.friendlyMethod),
                            _buildInfoRow(
                              colors,
                              'Số gói Magic Packet:',
                              log.sentCount > 0
                                  ? '${log.sentCount} gói tin UDP (Port 7, 9)'
                                  : 'Chưa phát / 0 gói',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Giai đoạn 4: Trạng thái Khởi động Thực tế (Target Boot Verification)
                      _buildStageCard(
                        context: context,
                        colors: colors,
                        stageNumber: 4,
                        stageTitle: 'Kết quả Khởi động Thực tế (Target Status)',
                        statusBadge: log.friendlyBootStatusTitle,
                        statusColor: log.isBootSuccess
                            ? colors.success
                            : (log.isBootTimeout || log.isBootFailed
                                ? colors.danger
                                : colors.warning),
                        icon: log.isBootSuccess
                            ? Icons.check_circle_rounded
                            : (log.isBootTimeout || log.isBootFailed
                                ? Icons.error_rounded
                                : Icons.hourglass_top_rounded),
                        content: Column(
                          children: [
                            _buildInfoRow(
                              colors,
                              'Trạng thái máy đích:',
                              log.isBootSuccess
                                  ? 'Đã bật nguồn và trực tuyến'
                                  : (log.isBootTimeout
                                      ? 'Quá 3 phút không thấy máy đích kết nối lại'
                                      : (log.isBootFailed
                                          ? 'Thất bại'
                                          : 'Đang chờ máy đích khởi động và kết nối...')),
                            ),
                            if (log.bootDurationSec > 0)
                              _buildInfoRow(colors, 'Thời gian khởi động:',
                                  '${log.bootDurationSec} giây'),
                            if (log.wokenAt.isNotEmpty)
                              _buildInfoRow(
                                  colors, 'Thời điểm online:', log.wokenAt),
                            if (log.detail.isNotEmpty)
                              _buildInfoRow(
                                  colors, 'Chi tiết nhật ký:', log.detail),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 14),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 12),

              // 3. Footer Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.border),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Đóng'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStageCard({
    required BuildContext context,
    required AppColorPalette colors,
    required int stageNumber,
    required String stageTitle,
    required String statusBadge,
    required Color statusColor,
    required IconData icon,
    required Widget content,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '$stageNumber',
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(icon, size: 16, color: statusColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  stageTitle,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    statusBadge,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(color: colors.border.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    AppColorPalette colors,
    String label,
    String value, {
    bool isMonospace = false,
    bool copyable = false,
    VoidCallback? onCopy,
  }) {
    final labelWidget = SizedBox(
      width: 170,
      child: Text(
        label,
        style: TextStyle(color: colors.textSecondary, fontSize: 11.5),
      ),
    );
    final valueRow = Row(
      children: [
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              fontFamily: isMonospace ? 'monospace' : null,
            ),
          ),
        ),
        if (copyable && onCopy != null) ...[
          const SizedBox(width: 4),
          IconButton(
            icon:
                Icon(Icons.copy_rounded, size: 12, color: colors.textSecondary),
            tooltip: 'Sao chép',
            onPressed: onCopy,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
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

  void _copy(BuildContext context, String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    AppToast.info(context,
        title: 'Đã sao chép', description: 'Đã sao chép $label: $text');
  }
}
