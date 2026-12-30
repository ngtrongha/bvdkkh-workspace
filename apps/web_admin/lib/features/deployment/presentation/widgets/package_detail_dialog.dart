import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../data/models/package_model.dart';
import '../../data/repositories/deployment_repository.dart';
import 'create_job_dialog.dart';
import 'edit_package_dialog.dart';

class PackageDetailDialog extends StatelessWidget {
  final PackageModel package;
  final VoidCallback onUpdated;

  const PackageDetailDialog({
    super.key,
    required this.package,
    required this.onUpdated,
  });

  static Future<void> show(
    BuildContext context, {
    required PackageModel package,
    required VoidCallback onUpdated,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => PackageDetailDialog(
        package: package,
        onUpdated: onUpdated,
      ),
    );
  }

  void _downloadPackage(BuildContext context) async {
    final url = Uri.parse('/api/admin/deployment/packages/${package.id}/download');
    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } else {
        if (context.mounted) {
          AppToast.error(context, title: 'Không thể mở liên kết tải xuống');
        }
      }
    } catch (e) {
      if (context.mounted) {
        AppToast.error(context, title: 'Lỗi tải xuống', description: e.toString());
      }
    }
  }

  void _deletePackage(BuildContext context) async {
    final colors = AppColors.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận Xóa Gói Phần Mềm'),
        content: Text(
            'Bạn có chắc chắn muốn xóa gói "${package.name} (${package.version})"? File cài đặt trên máy chủ cũng sẽ bị xóa vĩnh viễn.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa vĩnh viễn'),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    try {
      final ok =
          await getIt<DeploymentRepository>().deletePackage(package.id);
      if (!context.mounted) return;
      if (ok) {
        Navigator.of(context).pop();
        onUpdated();
        AppToast.success(context,
            title: 'Đã xóa',
            description: 'Gói phần mềm ${package.name} đã được xóa thành công.');
      } else {
        AppToast.error(context, title: 'Không thể xóa gói');
      }
    } catch (e) {
      if (context.mounted) {
        AppToast.error(context, title: 'Lỗi xóa gói', description: e.toString());
      }
    }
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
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
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: colors.primary.withValues(alpha: 0.25)),
                    ),
                    child: Icon(Icons.inventory_2_rounded,
                        color: colors.primary, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                package.name,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'v${package.version}',
                                style: TextStyle(
                                  color: colors.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.surfaceDark,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: colors.border),
                              ),
                              child: Text(
                                package.typeLabel,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            OsIcon(os: package.os, size: 14),
                            const SizedBox(width: 6),
                            Text(
                              '${package.os} (${package.architecture}) • Dung lượng: ${package.formattedSize} • Ngày tạo: ${package.createdAt}',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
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
              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 16),

              // Details Body
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // File name & Checksum
                      _buildInfoBlock(
                        colors,
                        title: 'Tên tệp lưu trữ & Mã SHA256',
                        content: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildCopyableRow(
                              colors,
                              label: 'Tệp tin:',
                              value: package.fileName,
                              icon: Icons.attach_file_rounded,
                            ),
                            const SizedBox(height: 6),
                            _buildCopyableRow(
                              colors,
                              label: 'SHA256:',
                              value: package.sha256.isNotEmpty
                                  ? package.sha256
                                  : '—',
                              icon: Icons.fingerprint_rounded,
                              isMonospace: true,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Install Command
                      _buildInfoBlock(
                        colors,
                        title: 'Lệnh Cài đặt (Install Command)',
                        content: _buildCopyableRow(
                          colors,
                          label: 'Thực thi:',
                          value: package.installCommand.isNotEmpty
                              ? package.installCommand
                              : '—',
                          icon: Icons.terminal_rounded,
                          isMonospace: true,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Uninstall Command (if exists)
                      if (package.uninstallCommand.isNotEmpty) ...[
                        _buildInfoBlock(
                          colors,
                          title: 'Lệnh Gỡ cài đặt (Uninstall Command)',
                          content: _buildCopyableRow(
                            colors,
                            label: 'Thực thi:',
                            value: package.uninstallCommand,
                            icon: Icons.delete_sweep_rounded,
                            isMonospace: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Sample Path (for ZIP patches)
                      if (package.samplePath.isNotEmpty) ...[
                        _buildInfoBlock(
                          colors,
                          title: 'Đường dẫn mẫu bản vá (.zip)',
                          content: _buildCopyableRow(
                            colors,
                            label: 'Đường dẫn:',
                            value: package.samplePath,
                            icon: Icons.folder_rounded,
                            isMonospace: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Registry Pre-check (if exists)
                      if (package.preCheckRegKey.isNotEmpty) ...[
                        _buildInfoBlock(
                          colors,
                          title: 'Quy tắc Kiểm tra Registry Trước khi Cài',
                          content: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Key: ${package.preCheckRegKey}',
                                  style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 12,
                                      fontFamily: 'monospace')),
                              if (package.preCheckRegValue.isNotEmpty)
                                Text('Value: ${package.preCheckRegValue}',
                                    style: TextStyle(
                                        color: colors.textSecondary,
                                        fontSize: 12)),
                              if (package.preCheckRegExpected.isNotEmpty)
                                Text(
                                    'So sánh: ${package.preCheckRegCompare} ${package.preCheckRegExpected}',
                                    style: TextStyle(
                                        color: colors.textSecondary,
                                        fontSize: 12)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Description / Release notes
                      _buildInfoBlock(
                        colors,
                        title: 'Mô tả / Ghi chú phiên bản',
                        content: Text(
                          package.description.isNotEmpty
                              ? package.description
                              : 'Chưa có ghi chú mô tả cho gói phần mềm này.',
                          style: TextStyle(
                            color: package.description.isNotEmpty
                                ? colors.textPrimary
                                : colors.textMuted,
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 16),

              // Footer Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Delete Button
                  TextButton.icon(
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 18, color: colors.danger),
                    label: Text('Xóa gói',
                        style: TextStyle(color: colors.danger, fontSize: 13)),
                    onPressed: () => _deletePackage(context),
                  ),

                  Row(
                    children: [
                      // Download button
                      OutlinedButton.icon(
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Tải file về máy'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                          side: BorderSide(color: colors.border),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => _downloadPackage(context),
                      ),
                      const SizedBox(width: 8),

                      // Edit button
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit_note_rounded, size: 16),
                        label: const Text('Chỉnh sửa'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.primary,
                          side: BorderSide(
                              color: colors.primary.withValues(alpha: 0.4)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () async {
                          final edited = await showDialog<bool>(
                            context: context,
                            builder: (ctx) =>
                                EditPackageDialog(package: package),
                          );
                          if (edited == true && context.mounted) {
                            Navigator.of(context).pop();
                            onUpdated();
                          }
                        },
                      ),
                      const SizedBox(width: 8),

                      // Deploy Now button
                      ElevatedButton.icon(
                        icon: const Icon(Icons.rocket_launch_rounded, size: 16),
                        label: const Text('Triển khai ngay'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: colors.primaryButtonText,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          showDialog(
                            context: context,
                            builder: (_) =>
                                CreateJobDialog(initialPackage: package),
                          );
                        },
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

  Widget _buildInfoBlock(AppColorPalette colors,
      {required String title, required Widget content}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          content,
        ],
      ),
    );
  }

  Widget _buildCopyableRow(
    AppColorPalette colors, {
    required String label,
    required String value,
    required IconData icon,
    bool isMonospace = false,
  }) {
    return Builder(builder: (ctx) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: colors.textSecondary),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 12,
                fontFamily: isMonospace ? 'monospace' : null,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () {
              Clipboard.setData(ClipboardData(text: value));
              AppToast.success(
                ctx,
                title: 'Đã sao chép',
                description: 'Nội dung đã được lưu vào clipboard.',
              );
            },
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.copy_rounded,
                  size: 14, color: colors.textSecondary),
            ),
          ),
        ],
      );
    });
  }
}
