// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/file_transfer_model.dart';

class FileTransferDetailDialog extends StatelessWidget {
  final FileTransferModel transfer;

  const FileTransferDetailDialog({super.key, required this.transfer});

  static Future<void> show(BuildContext context, FileTransferModel transfer) {
    return showDialog(
      context: context,
      builder: (ctx) => FileTransferDetailDialog(transfer: transfer),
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
                      child: Icon(Icons.folder_shared_rounded,
                          color: colors.primary, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Chi tiết Truyền Gửi Tệp Tin',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Giám sát phòng chống thất thoát dữ liệu & rò rỉ thông tin',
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
                      Icon(Icons.description_rounded,
                          color: colors.primary, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tóm tắt truyền tệp:',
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
                                children: [
                                  TextSpan(
                                      text: transfer.type == 1
                                          ? 'Máy hỗ trợ '
                                          : 'Máy trạm '),
                                  TextSpan(
                                    text: transfer.peerId.isNotEmpty
                                        ? transfer.peerId
                                        : 'Điều khiển',
                                    style: TextStyle(
                                        color: colors.primary,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  TextSpan(
                                      text: transfer.type == 1
                                          ? ' đã gửi tệp '
                                          : ' đã tải về tệp '),
                                  TextSpan(
                                    text: transfer.fileName,
                                    style: TextStyle(
                                        color: colors.textPrimary,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  TextSpan(
                                      text: transfer.type == 1
                                          ? ' lên máy '
                                          : ' từ máy '),
                                  TextSpan(
                                    text: transfer.deviceCode.isNotEmpty
                                        ? transfer.deviceCode
                                        : 'Đích',
                                    style: TextStyle(
                                        color: colors.textPrimary,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  const TextSpan(text: '.'),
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

                // Thông số chi tiết
                _buildInfoRow(colors, 'Tên tệp tin:', transfer.fileName,
                    icon: Icons.insert_drive_file_rounded, isBold: true),
                _buildInfoRow(
                  colors,
                  'Phương thức truyền:',
                  transfer.transferMethodLabel,
                  icon: transfer.isClipboard
                      ? Icons.content_paste_rounded
                      : Icons.folder_open_rounded,
                  badgeText:
                      transfer.isClipboard ? 'Ctrl+C / Ctrl+V' : 'File Manager',
                  badgeColor: colors.primary,
                ),
                _buildInfoRow(
                    colors, 'Chiều truyền gửi:', transfer.directionTitle,
                    badgeText: transfer.type == 1 ? 'Tải lên' : 'Tải về',
                    badgeColor:
                        transfer.type == 1 ? colors.primary : colors.warning),
                if (transfer.fileCount > 0 || transfer.totalSize > 0)
                  _buildInfoRow(
                    colors,
                    'Số lượng & Dung lượng:',
                    '${transfer.fileCount > 0 ? transfer.fileCount : 1} tệp • ${transfer.formattedTotalSize}',
                    icon: Icons.data_usage_rounded,
                    isBold: true,
                  ),
                _buildInfoRow(
                    colors,
                    'Máy điều khiển (Peer):',
                    transfer.peerId.isNotEmpty
                        ? (transfer.peerName.isNotEmpty
                            ? '${transfer.peerId} (${transfer.peerName})'
                            : transfer.peerId)
                        : '—',
                    isMonospace: true,
                    canCopy: true,
                    context: context),
                _buildInfoRow(
                    colors,
                    'Máy trạm (Mã thiết bị):',
                    transfer.deviceCode.isNotEmpty
                        ? (transfer.toHostname.isNotEmpty
                            ? '${transfer.toHostname} (${transfer.deviceCode})'
                            : transfer.deviceCode)
                        : '—',
                    isMonospace: true,
                    canCopy: true,
                    context: context),
                _buildInfoRow(
                    colors,
                    'Đường dẫn tệp đầy đủ:',
                    transfer.path.isNotEmpty
                        ? transfer.path
                        : transfer.directoryPath,
                    isMonospace: true,
                    canCopy: transfer.path.isNotEmpty,
                    context: context),
                _buildInfoRow(colors, 'Thời điểm thực hiện:',
                    transfer.createdAt.isNotEmpty ? transfer.createdAt : '—',
                    icon: Icons.access_time_rounded),
                if (transfer.uuid.isNotEmpty)
                  _buildInfoRow(colors, 'Mã định danh (UUID):', transfer.uuid,
                      isMonospace: true, canCopy: true, context: context),

                if (transfer.files.length > 1) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Danh sách tệp trong phiên (${transfer.files.length} tệp):',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: colors.surfaceDark,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.border),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: transfer.files.length,
                        separatorBuilder: (_, __) =>
                            Divider(color: colors.border, height: 8),
                        itemBuilder: (ctx, idx) {
                          final item = transfer.files[idx];
                          return Row(
                            children: [
                              Icon(Icons.insert_drive_file_outlined,
                                  size: 14, color: colors.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.name.isNotEmpty
                                      ? item.name
                                      : item.baseName,
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                item.formattedSize,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],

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
    bool isBold = false,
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
              fontWeight:
                  (isMonospace || isBold) ? FontWeight.bold : FontWeight.w500,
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
                description: 'Đã sao chép đường dẫn vào bộ nhớ đệm',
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
