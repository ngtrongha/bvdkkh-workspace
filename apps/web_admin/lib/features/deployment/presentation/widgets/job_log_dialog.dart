import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/job_detail_model.dart';

class JobLogDialog extends StatelessWidget {
  final JobTargetDetailModel target;
  final String jobName;

  const JobLogDialog({
    super.key,
    required this.target,
    required this.jobName,
  });

  static Future<void> show(
    BuildContext context, {
    required JobTargetDetailModel target,
    required String jobName,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => JobLogDialog(target: target, jobName: jobName),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final logText = target.log.trim();

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.terminal_rounded,
                        color: colors.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Nhật ký thực thi — ${target.hostname.isNotEmpty ? target.hostname : target.deviceId}',
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: target.statusColor(context).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                target.statusLabel,
                                style: TextStyle(
                                  color: target.statusColor(context),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tác vụ: $jobName • Máy: ${target.deviceId} • Thời lượng: ${target.duration.isNotEmpty ? target.duration : '—'}',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 12),

              // Status / Exit code banner if message or exit code exists
              if (target.message.isNotEmpty || target.exitCode != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: (target.isSuccess ? colors.success : colors.danger)
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: (target.isSuccess ? colors.success : colors.danger)
                          .withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        target.isSuccess
                            ? Icons.check_circle_outline_rounded
                            : Icons.error_outline_rounded,
                        size: 16,
                        color: target.isSuccess ? colors.success : colors.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          target.message.isNotEmpty
                              ? target.message
                              : (target.isSuccess ? 'Thành công' : 'Thất bại'),
                          style: TextStyle(
                            color: target.isSuccess ? colors.success : colors.danger,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (target.exitCode != null)
                        Text(
                          'Mã thoát (Exit Code): ${target.exitCode}',
                          style: TextStyle(
                            color: colors.textMuted,
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Console Terminal Area
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141417),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF2A2A30)),
                  ),
                  child: logText.isEmpty
                      ? const Center(
                          child: Text(
                            'Chưa có dữ liệu nhật ký console cho thiết bị này.',
                            style: TextStyle(
                              color: Color(0xFF71717A),
                              fontSize: 13,
                              fontFamily: 'monospace',
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          child: SelectableText.rich(
                            TextSpan(
                              children: _buildColoredLogLines(logText),
                            ),
                          ),
                        ),
                ),
              ),

              const SizedBox(height: 14),

              // Footer Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Bắt đầu: ${target.startedAt.isNotEmpty ? target.startedAt : '—'} | Kết thúc: ${target.finishedAt.isNotEmpty ? target.finishedAt : '—'}',
                    style: TextStyle(color: colors.textMuted, fontSize: 11),
                  ),
                  Row(
                    children: [
                      if (logText.isNotEmpty)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.copy_rounded, size: 14),
                          label: const Text('Sao chép Log'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colors.textSecondary,
                            side: BorderSide(color: colors.border),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: logText));
                            AppToast.success(
                              context,
                              title: 'Đã sao chép',
                              description: 'Nội dung log đã được lưu vào clipboard.',
                            );
                          },
                        ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: colors.primaryButtonText,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Đóng'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<TextSpan> _buildColoredLogLines(String raw) {
    final lines = raw.split('\n');
    final spans = <TextSpan>[];

    for (final line in lines) {
      Color color = const Color(0xFFE4E4E7); // default light gray
      final lower = line.toLowerCase();

      if (line.contains('[stderr]')) {
        color = const Color(0xFFF87171); // red
      } else if (line.contains('[system]')) {
        color = const Color(0xFF38BDF8); // sky blue
      } else if (line.contains('[stdout]')) {
        if (line.contains('[LOI]') ||
            line.contains('[ERROR]') ||
            line.contains('[THAT BAI]') ||
            lower.contains('execution error') ||
            lower.contains('failed with error')) {
          color = const Color(0xFFF87171); // red
        } else if (line.contains('[SUCCESS]') ||
            line.contains('[OK]') ||
            line.contains('[INFO]') ||
            line.contains('[ADD]')) {
          color = const Color(0xFF34D399); // green
        } else {
          color = const Color(0xFFE4E4E7); // default light gray
        }
      } else if (line.contains('[LOI]') ||
          line.contains('[ERROR]') ||
          line.contains('[THAT BAI]') ||
          lower.contains('is not recognized') ||
          lower.contains('exception') ||
          lower.contains('syntax error')) {
        color = const Color(0xFFF87171); // red
      } else if (line.contains('[SUCCESS]') || line.contains('[OK]')) {
        color = const Color(0xFF34D399); // green
      }

      spans.add(TextSpan(
        text: '$line\n',
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontFamily: 'monospace',
          height: 1.45,
        ),
      ));
    }

    return spans;
  }
}
