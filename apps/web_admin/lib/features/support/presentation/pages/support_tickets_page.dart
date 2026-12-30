import 'package:davi/davi.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/responsive/responsive.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/ticket_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_layouts.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_page_header.dart';

class SupportTicketsPage extends StatefulWidget {
  const SupportTicketsPage({super.key});

  @override
  State<SupportTicketsPage> createState() => _SupportTicketsPageState();
}

class _SupportTicketsPageState extends State<SupportTicketsPage> {
  final TextEditingController _searchController = TextEditingController();
  DaviModel<SupportTicketModel>? _tableModel;
  List<SupportTicketModel>? _tableRows;

  @override
  void dispose() {
    _searchController.dispose();
    _tableModel?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final manager = getIt<SupportTicketManager>();
    final isDesktop = context.isDesktop;

    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        if (isDesktop) {
          return Scaffold(
            backgroundColor: colors.background,
            body: Padding(
              padding: context.pagePadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ResponsivePageHeader(
                    title: 'Yêu cầu hỗ trợ kỹ thuật',
                    subtitle:
                        'Tiếp nhận, chẩn đoán sự cố và điều khiển từ xa hỗ trợ các khoa phòng',
                    actions: [
                      OutlinedButton.icon(
                        icon: manager.isLoading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Làm mới'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                        ),
                        onPressed: manager.isLoading
                            ? null
                            : () => manager.refresh(silent: false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ResponsiveStatRow(
                    cards: [
                      _buildStatCard(
                        colors,
                        title: 'Chờ tiếp nhận',
                        count: manager.openCount,
                        color: AppColors.danger,
                        icon: Icons.notifications_active_rounded,
                      ),
                      _buildStatCard(
                        colors,
                        title: 'Đang xử lý',
                        count: manager.inProgressCount,
                        color: AppColors.warning,
                        icon: Icons.sync_rounded,
                      ),
                      _buildStatCard(
                        colors,
                        title: 'Tổng yêu cầu',
                        count: manager.total,
                        color: colors.primary,
                        icon: Icons.checklist_rounded,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildFilterToolbar(context, manager, colors),
                  const SizedBox(height: 12),
                  Expanded(
                    child: manager.tickets.isEmpty
                        ? AppTable(child: _buildEmptyState(manager, colors))
                        : _buildTicketTable(manager),
                  ),
                ],
              ),
            ),
          );
        }

        return Scaffold(
          backgroundColor: colors.background,
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: context.pagePadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ResponsivePageHeader(
                        title: 'Yêu cầu hỗ trợ kỹ thuật',
                        subtitle:
                            'Tiếp nhận, chẩn đoán sự cố và điều khiển từ xa hỗ trợ các khoa phòng',
                        actions: [
                          OutlinedButton.icon(
                            icon: manager.isLoading
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Làm mới'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colors.textPrimary,
                            ),
                            onPressed: manager.isLoading
                                ? null
                                : () => manager.refresh(silent: false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ResponsiveStatRow(
                        cards: [
                          _buildStatCard(
                            colors,
                            title: 'Chờ tiếp nhận',
                            count: manager.openCount,
                            color: AppColors.danger,
                            icon: Icons.notifications_active_rounded,
                          ),
                          _buildStatCard(
                            colors,
                            title: 'Đang xử lý',
                            count: manager.inProgressCount,
                            color: AppColors.warning,
                            icon: Icons.sync_rounded,
                          ),
                          _buildStatCard(
                            colors,
                            title: 'Tổng yêu cầu',
                            count: manager.total,
                            color: colors.primary,
                            icon: Icons.checklist_rounded,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(context.pagePadding.left, 8,
                      context.pagePadding.right, 8),
                  child: _buildFilterToolbar(context, manager, colors),
                ),
              ),
              if (manager.tickets.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyState(manager, colors),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    context.pagePadding.left,
                    12,
                    context.pagePadding.right,
                    16,
                  ),
                  sliver: SliverList.separated(
                    itemCount: manager.tickets.length,
                    itemBuilder: (ctx, index) =>
                        _buildTicketCard(ctx, manager.tickets[index], colors),
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterToolbar(BuildContext context, SupportTicketManager manager,
      AppColorPalette colors) {
    return ResponsiveFilterBar(
      leading: SizedBox(
        height: 38,
        child: TextField(
          controller: _searchController,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Tìm theo ID, tên máy, mô tả lỗi',
            hintStyle: TextStyle(fontSize: 12, color: colors.textSecondary),
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            filled: true,
            fillColor: colors.surfaceDark,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colors.border),
            ),
          ),
          onSubmitted: manager.setSearch,
        ),
      ),
      children: [
        AppDropdown<AppDropdownItem<String>>.search(
          key: ValueKey(manager.statusFilter),
          width: context.isDesktop ? 220 : null,
          initialItem: AppDropdownItem(
            value: manager.statusFilter,
            label: _statusLabel(manager.statusFilter),
          ),
          items: [
            for (final status in const [
              'all',
              'open',
              'assigned',
              'in_progress',
              'resolved',
              'closed'
            ])
              AppDropdownItem(value: status, label: _statusLabel(status)),
          ],
          onChanged: (item) {
            if (item != null) manager.setFilter(item.value);
          },
        ),
      ],
    );
  }

  Widget _buildEmptyState(
      SupportTicketManager manager, AppColorPalette colors) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.inbox_rounded,
            size: 48,
            color: colors.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            manager.isLoading
                ? 'Đang tải danh sách yêu cầu...'
                : 'Không có yêu cầu hỗ trợ nào',
            style: TextStyle(
              fontSize: 14,
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  /// Stacked ticket layout for phones and tablets.
  Widget _buildTicketCard(
    BuildContext context,
    SupportTicketModel ticket,
    AppColorPalette colors,
  ) {
    final statusColor = _getStatusColor(ticket.status);

    return InkWell(
      onTap: () => TicketDetailDialog.show(context, ticket),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surfaceDark,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(_getStatusIcon(ticket.status),
                      color: statusColor, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              ticket.deviceId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          if (ticket.isUrgent) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.danger.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'GẤP',
                                style: TextStyle(
                                  color: AppColors.danger,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ticket.hostname.isEmpty
                            ? ticket.ipAddress
                            : ticket.hostname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${ticket.createdAt.hour.toString().padLeft(2, '0')}:${ticket.createdAt.minute.toString().padLeft(2, '0')}',
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _statusBadge(ticket.status),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                ticket.categoryLabel,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              ticket.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: colors.textPrimary),
            ),
            if (ticket.assignedAdmin.isNotEmpty ||
                ticket.durationSeconds > 0) ...[
              const SizedBox(height: 6),
              if (ticket.assignedAdmin.isNotEmpty)
                Text(
                  'Xử lý: ${ticket.assignedAdmin}',
                  style: TextStyle(fontSize: 11, color: colors.textSecondary),
                ),
              if (ticket.durationSeconds > 0)
                Text(
                  'Thời lượng: ${ticket.durationFormatted}',
                  style: const TextStyle(fontSize: 11, color: Colors.green),
                ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                if (ticket.isOpen)
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.touch_app_rounded, size: 14),
                      label: const Text('Nhận việc'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.warning,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () =>
                          getIt<SupportTicketManager>().claimTicket(ticket.id),
                    ),
                  ),
                if (ticket.isOpen) const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.cast_connected_rounded, size: 14),
                    label: const Text('Kết nối'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () {
                      getIt<FloatingSessionManager>().openSession(
                        peerId: ticket.deviceId,
                        hostname: ticket.hostname,
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTicketTable(SupportTicketManager manager) {
    final model = _tableModel ??= DaviModel<SupportTicketModel>(
      rows: manager.tickets,
      columns: [
        DaviColumn(
          id: 'status',
          name: 'Trạng thái',
          width: 170,
          dataComparator: (_, __, a, b) => a.status.compareTo(b.status),
          cellWidget: (params) => _statusBadge(params.data.status),
        ),
        DaviColumn(
          id: 'device',
          name: 'Thiết bị',
          width: 190,
          dataComparator: (_, __, a, b) => a.deviceId.compareTo(b.deviceId),
          cellWidget: (params) {
            final ticket = params.data;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ticket.deviceId,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(ticket.hostname.isEmpty
                    ? ticket.ipAddress
                    : ticket.hostname),
                if (ticket.isUrgent)
                  Text('Khẩn',
                      style: TextStyle(
                          color: AppColors.of(context).danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w500)),
              ],
            );
          },
        ),
        DaviColumn(
          id: 'description',
          name: 'Nội dung / Người báo',
          width: 300,
          grow: 2,
          dataComparator: (_, __, a, b) =>
              a.description.compareTo(b.description),
          cellWidget: (params) {
            final ticket = params.data;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ticket.categoryLabel,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(ticket.description,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                if (ticket.contactName.isNotEmpty)
                  Text('Người báo: ${ticket.contactName}'),
              ],
            );
          },
        ),
        DaviColumn(
          id: 'assignee',
          name: 'Người phụ trách',
          width: 180,
          dataComparator: (_, __, a, b) =>
              a.assignedAdmin.compareTo(b.assignedAdmin),
          cellWidget: (params) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(params.data.assignedAdmin.isEmpty
                  ? 'Chưa có người nhận'
                  : params.data.assignedAdmin),
              if (params.data.durationSeconds > 0)
                Text('Thời lượng: ${params.data.durationFormatted}'),
            ],
          ),
        ),
        DaviColumn(
          id: 'createdAt',
          name: 'Tạo lúc',
          width: 160,
          dataComparator: (_, __, a, b) => a.createdAt.compareTo(b.createdAt),
          cellWidget: (params) => Text(
              DateFormat('HH:mm dd/MM/yyyy').format(params.data.createdAt)),
        ),
        DaviColumn(
          id: 'actions',
          name: 'Thao tác',
          width: 250,
          sortable: false,
          cellFocusTraversalEnabled: true,
          cellWidget: (params) {
            final ticket = params.data;
            final colors = AppColors.of(context);
            return Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (ticket.isOpen)
                  TextButton.icon(
                    icon: const Icon(Icons.touch_app_rounded, size: 14),
                    label: const Text('Nhận việc'),
                    onPressed: () => manager.claimTicket(ticket.id),
                  ),
                ElevatedButton.icon(
                  icon: const Icon(Icons.cast_connected_rounded, size: 14),
                  label: const Text('Kết nối'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.primaryButtonText,
                  ),
                  onPressed: () => getIt<FloatingSessionManager>().openSession(
                      peerId: ticket.deviceId, hostname: ticket.hostname),
                ),
              ],
            );
          },
        ),
      ],
    );
    if (!identical(_tableRows, manager.tickets)) {
      _tableRows = manager.tickets;
      model.replaceRows(manager.tickets);
    }
    return AppTable(
      child: Davi<SupportTicketModel>(
        model,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
        semanticsEnabled: true,
        onRowTap: (ticket) => TicketDetailDialog.show(context, ticket),
      ),
    );
  }

  Widget _statusBadge(String status) {
    final color = _getStatusColor(status);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.22 : 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(_statusLabel(status),
          style: TextStyle(
            color: dark ? Color.lerp(color, Colors.white, 0.45) : color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          )),
    );
  }

  String _statusLabel(String status) => switch (status) {
        'all' => 'Tất cả trạng thái',
        'open' => 'Chờ tiếp nhận',
        'assigned' => 'Đã nhận việc',
        'in_progress' => 'Đang điều khiển',
        'resolved' => 'Đã hoàn thành',
        'closed' => 'Đã đóng',
        _ => 'Không rõ',
      };

  Widget _buildStatCard(
    AppColorPalette colors, {
    required String title,
    required int count,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              Icon(icon, color: colors.textMuted, size: 16),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$count',
            style: AppDesignTokens.mono(
              colors.textPrimary,
              size: 24,
              weight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Color _getStatusColor(String status) {
    final colors = AppColors.of(context);
    switch (status) {
      case 'open':
        return colors.danger;
      case 'assigned':
        return colors.warning;
      case 'in_progress':
        return colors.info;
      case 'resolved':
        return colors.success;
      default:
        return colors.textMuted;
    }
  }

  IconData _getStatusIcon(String status) {
    switch (status) {
      case 'open':
        return Icons.priority_high_rounded;
      case 'assigned':
        return Icons.person_pin_rounded;
      case 'in_progress':
        return Icons.cast_connected_rounded;
      case 'resolved':
        return Icons.check_circle_rounded;
      default:
        return Icons.task_alt_rounded;
    }
  }
}
