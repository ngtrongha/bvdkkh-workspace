// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:url_launcher/url_launcher.dart';

class TicketDetailDialog extends StatefulWidget {
  final SupportTicketModel ticket;

  const TicketDetailDialog({super.key, required this.ticket});

  static Future<void> show(BuildContext context, SupportTicketModel ticket) {
    return showDialog(
      context: context,
      builder: (ctx) => TicketDetailDialog(ticket: ticket),
    );
  }

  @override
  State<TicketDetailDialog> createState() => _TicketDetailDialogState();
}

class _TicketDetailDialogState extends State<TicketDetailDialog> {
  late SupportTicketModel _ticket;
  final TextEditingController _noteController = TextEditingController();
  bool _isActionLoading = false;

  @override
  void initState() {
    super.initState();
    _ticket = widget.ticket;
    _noteController.text = _ticket.resolutionNote;
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  void _claimTicket() async {
    setState(() => _isActionLoading = true);
    try {
      await getIt<SupportTicketManager>().claimTicket(_ticket.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã tiếp nhận xử lý yêu cầu hỗ trợ')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi khi tiếp nhận: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionLoading = false);
    }
  }

  void _updateStatus(String newStatus) async {
    setState(() => _isActionLoading = true);
    try {
      await getIt<SupportTicketManager>().updateStatus(
        _ticket.id,
        newStatus,
        resolutionNote: _noteController.text.trim(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Đã chuyển trạng thái sang: $newStatus')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi khi cập nhật trạng thái: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionLoading = false);
    }
  }

  void _connectWebRemote() {
    Navigator.of(context).pop();
    getIt<FloatingSessionManager>().openSession(
      peerId: _ticket.deviceId,
      hostname: _ticket.hostname,
    );
  }

  void _connectNativeClient() async {
    final cleanId = _ticket.deviceId.replaceAll(' ', '');
    final uri = Uri.parse('bvdkkh://$cleanId');
    var launched = false;
    try {
      launched = await launchUrl(uri,
          mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');
    } catch (_) {
      // Preserve the copy-ID fallback if the platform rejects the launch.
    }
    if (!launched) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Đã sao chép ID $cleanId vào bộ nhớ tạm')),
        );
        Clipboard.setData(ClipboardData(text: cleanId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: context.isCompact
          ? const EdgeInsets.all(8)
          : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      child: Container(
        // Fixed 720px would clip on a phone; stretch to the viewport instead.
        width: context.isCompact ? double.infinity : 720,
        constraints: BoxConstraints(
          maxHeight: context.isCompact
              ? MediaQuery.sizeOf(context).height * 0.94
              : 780,
        ),
        padding: context.isCompact
            ? const EdgeInsets.all(16)
            : const EdgeInsets.all(24),
        child: Builder(builder: (context) {
          final content = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _ticket.isUrgent
                          ? AppColors.danger.withValues(alpha: 0.15)
                          : colors.primary.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _ticket.isUrgent
                          ? Icons.warning_rounded
                          : Icons.support_agent_rounded,
                      color:
                          _ticket.isUrgent ? AppColors.danger : colors.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Yêu cầu hỗ trợ #${_ticket.id}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: colors.textPrimary,
                              ),
                            ),
                            _buildStatusBadge(_ticket.status),
                            if (_ticket.isUrgent)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color:
                                      AppColors.danger.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: AppColors.danger
                                          .withValues(alpha: 0.4)),
                                ),
                                child: const Text(
                                  'KHẨN CẤP',
                                  style: TextStyle(
                                    color: AppColors.danger,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Thời gian gửi: ${_ticket.createdAt.toLocal().toString().split('.')[0]}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng yêu cầu hỗ trợ',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                    color: colors.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 16),

              // Body
              Flexible(
                flex: context.isCompact ? 0 : 1,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Device & User Info Card
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colors.surfaceDark,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.border),
                        ),
                        child: LayoutBuilder(builder: (context, constraints) {
                          final groups = [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildInfoRow('Mã thiết bị:', _ticket.deviceId,
                                    isBold: true, copyable: true),
                                const SizedBox(height: 6),
                                _buildInfoRow('Tên máy tính:', _ticket.hostname,
                                    copyable: true),
                                const SizedBox(height: 6),
                                _buildInfoRow(
                                    'Địa chỉ IP LAN:', _ticket.ipAddress,
                                    copyable: true),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildInfoRow(
                                    'Người báo:',
                                    _ticket.contactName.isEmpty
                                        ? 'Không nêu'
                                        : _ticket.contactName,
                                    copyable:
                                        _ticket.contactName.trim().isNotEmpty),
                                const SizedBox(height: 6),
                                _buildInfoRow(
                                    'Điện thoại/Ext:',
                                    _ticket.contactPhone.isEmpty
                                        ? 'Không có'
                                        : _ticket.contactPhone,
                                    copyable:
                                        _ticket.contactPhone.trim().isNotEmpty),
                                const SizedBox(height: 6),
                                _buildInfoRow(
                                    'Hệ điều hành:',
                                    _ticket.os.isEmpty
                                        ? 'Windows'
                                        : _ticket.os),
                              ],
                            ),
                          ];
                          if (context.isCompact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                groups[0],
                                const SizedBox(height: 16),
                                groups[1]
                              ],
                            );
                          }
                          return Row(children: [
                            Expanded(child: groups[0]),
                            Container(
                              height: 65,
                              width: 1,
                              color: colors.border,
                              margin:
                                  const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            Expanded(child: groups[1]),
                          ]);
                        }),
                      ),
                      const SizedBox(height: 16),

                      // Issue Description
                      Text(
                        'Nội dung mô tả sự cố [${_ticket.categoryLabel}]:',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: colors.primary.withValues(alpha: 0.2)),
                        ),
                        child: Text(
                          _ticket.description,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.5,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Support Assignment & Session Info
                      if (_ticket.assignedAdmin.isNotEmpty ||
                          _ticket.durationSeconds > 0) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.warning.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color:
                                    AppColors.warning.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.person_pin_rounded,
                                  color: AppColors.warning, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Kỹ thuật viên phụ trách: ${_ticket.assignedAdmin}'
                                  '${_ticket.durationSeconds > 0 ? ' • Thời lượng hỗ trợ: ${_ticket.durationFormatted}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Logs (if available)
                      if (_ticket.logs.isNotEmpty) ...[
                        ExpansionTile(
                          title: Text(
                            'Log hệ thống / BVĐKKH - Remote kèm theo (${_ticket.logs.split('\n').length} dòng)',
                            style: TextStyle(
                                fontSize: 13, color: colors.textSecondary),
                          ),
                          children: [
                            Container(
                              height: 160,
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  _ticket.logs,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: Colors.greenAccent,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Resolution Note
                      Text(
                        'Ghi chú xử lý / Nguyên nhân (IT ghi chú):',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _noteController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'Nhập tóm tắt cách khắc phục sự cố...',
                          hintStyle: TextStyle(
                              fontSize: 13, color: colors.textSecondary),
                          filled: true,
                          fillColor: colors.surfaceDark,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: colors.border),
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

              // Action Buttons Bar
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Claim Button
                  if (_ticket.isOpen)
                    ElevatedButton.icon(
                      icon: const Icon(Icons.touch_app_rounded, size: 16),
                      label: const Text('Tiếp nhận'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.warning,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _isActionLoading ? null : _claimTicket,
                    ),
                  // 1-Click Connect Button
                  ElevatedButton.icon(
                    icon: const Icon(Icons.cast_connected_rounded, size: 16),
                    label: Text(context.isCompact
                        ? 'Kết nối Web'
                        : 'Kết nối Web Remote (1-Click)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _connectWebRemote,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('Mở Client App'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.primary,
                    ),
                    onPressed: _connectNativeClient,
                  ),

                  // Status Change Menu
                  PopupMenuButton<String>(
                    enabled: !_isActionLoading,
                    onSelected: _updateStatus,
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                          value: 'in_progress', child: Text('Đang xử lý')),
                      const PopupMenuItem(
                          value: 'resolved', child: Text('Đã hoàn thành')),
                      const PopupMenuItem(
                          value: 'closed', child: Text('Đóng yêu cầu')),
                    ],
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        border: Border.all(color: colors.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text('Đổi trạng thái',
                                style: TextStyle(
                                    fontSize: 13, color: colors.textPrimary)),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_drop_down_rounded, size: 18),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
          return context.isCompact
              ? SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: content,
                )
              : content;
        }),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value,
      {bool isBold = false, bool copyable = false}) {
    final valueRow = Row(
      children: [
        if (!context.isCompact)
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            ),
            overflow: context.isCompact ? null : TextOverflow.ellipsis,
          ),
        ),
        if (copyable && value.trim().isNotEmpty)
          IconButton(
            tooltip: 'Sao chép ${label.replaceAll(':', '')}',
            icon: const Icon(Icons.copy_rounded, size: 14),
            visualDensity: context.isCompact
                ? VisualDensity.standard
                : VisualDensity.compact,
            padding: const EdgeInsets.all(4),
            constraints: BoxConstraints(
                minWidth: context.isCompact ? 44 : 24,
                minHeight: context.isCompact ? 44 : 24),
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: value));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Đã sao chép ${label.replaceAll(':', '')}'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              } catch (_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('Không thể sao chép. Vui lòng thử lại.')),
                );
              }
            },
          ),
      ],
    );
    if (!context.isCompact) return valueRow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 12, color: AppColors.of(context).textSecondary)),
        valueRow,
      ],
    );
  }

  Widget _buildStatusBadge(String status) {
    final colors = AppColors.of(context);
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'open':
        bg = colors.danger.withValues(alpha: 0.12);
        fg = colors.danger;
        label = 'Mới tiếp nhận';
        break;
      case 'assigned':
        bg = colors.warning.withValues(alpha: 0.12);
        fg = colors.warning;
        label = 'Đã nhận việc';
        break;
      case 'in_progress':
        bg = colors.info.withValues(alpha: 0.12);
        fg = colors.info;
        label = 'Đang điều khiển';
        break;
      case 'resolved':
        bg = colors.success.withValues(alpha: 0.12);
        fg = colors.success;
        label = 'Đã hoàn thành';
        break;
      default:
        bg = colors.surfaceContainerHigh;
        fg = colors.textMuted;
        label = 'Đã đóng';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Theme.of(context).brightness == Brightness.dark
              ? Color.lerp(fg, Colors.white, 0.45)
              : fg,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
