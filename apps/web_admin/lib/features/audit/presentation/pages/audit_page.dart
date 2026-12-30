// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:math';
import 'package:davi/davi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../data/models/audit_model.dart';
import '../../data/models/file_transfer_model.dart';
import '../../data/models/wol_log_model.dart';
import '../../data/repositories/audit_repository.dart';
import '../widgets/audit_detail_dialog.dart';
import '../widgets/file_transfer_detail_dialog.dart';
import '../widgets/wol_log_detail_dialog.dart';

class AuditPage extends StatefulWidget {
  const AuditPage({super.key});

  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();

  // Audit Connection states
  List<AuditModel> _audits = [];
  int _auditTotal = 0;
  int _auditCurrentPage = 1;
  int _auditPageSize = 15;
  bool _isAuditLoading = true;

  // File Transfer states
  List<FileTransferModel> _fileTransfers = [];
  int _transferTotal = 0;
  int _transferCurrentPage = 1;
  int _transferPageSize = 15;
  bool _isTransferLoading = true;

  // WOL Log states
  List<WolLogModel> _wolLogs = [];
  int _wolTotal = 0;
  int _wolCurrentPage = 1;
  int _wolPageSize = 15;
  bool _isWolLoading = true;

  // Filter states
  String _dateFilter = 'all'; // 'all', 'today', '7days'

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    _loadAudits();
    _loadFileTransfers();
    _loadWolLogs();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _getDatesForFilter(String filter,
      {required Function(String? start, String? end) onDates}) {
    if (filter == 'today') {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day, 0, 0, 0);
      final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
      onDates(start.toIso8601String(), end.toIso8601String());
    } else if (filter == '7days') {
      final now = DateTime.now();
      final start = now.subtract(const Duration(days: 7));
      onDates(start.toIso8601String(), now.toIso8601String());
    } else {
      onDates(null, null);
    }
  }

  Future<void> _loadAudits({int? page, int? size}) async {
    final targetPage = page ?? _auditCurrentPage;
    final targetSize = size ?? _auditPageSize;
    setState(() => _isAuditLoading = true);

    String? start;
    String? end;
    _getDatesForFilter(_dateFilter, onDates: (s, e) {
      start = s;
      end = e;
    });

    final keyword = _searchController.text.trim();

    try {
      final res = await getIt<AuditRepository>().getAudits(
        current: targetPage,
        size: targetSize,
        deviceCode: keyword.isNotEmpty ? keyword : null,
        createdAtStart: start,
        createdAtEnd: end,
      );
      if (mounted) {
        setState(() {
          _audits = res.records;
          _auditTotal = res.total;
          _auditCurrentPage = targetPage;
          _auditPageSize = targetSize;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isAuditLoading = false);
    }
  }

  Future<void> _loadFileTransfers({int? page, int? size}) async {
    final targetPage = page ?? _transferCurrentPage;
    final targetSize = size ?? _transferPageSize;
    setState(() => _isTransferLoading = true);

    String? start;
    String? end;
    _getDatesForFilter(_dateFilter, onDates: (s, e) {
      start = s;
      end = e;
    });

    final keyword = _searchController.text.trim();

    try {
      final res = await getIt<AuditRepository>().getFileTransfers(
        current: targetPage,
        size: targetSize,
        deviceCode: keyword.isNotEmpty ? keyword : null,
        createdAtStart: start,
        createdAtEnd: end,
      );
      if (mounted) {
        setState(() {
          _fileTransfers = res.records;
          _transferTotal = res.total;
          _transferCurrentPage = targetPage;
          _transferPageSize = targetSize;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isTransferLoading = false);
    }
  }

  Future<void> _loadWolLogs({int? page, int? size}) async {
    final targetPage = page ?? _wolCurrentPage;
    final targetSize = size ?? _wolPageSize;
    setState(() => _isWolLoading = true);

    String? start;
    String? end;
    _getDatesForFilter(_dateFilter, onDates: (s, e) {
      start = s;
      end = e;
    });

    final keyword = _searchController.text.trim();

    try {
      final res = await getIt<AuditRepository>().getWolLogs(
        current: targetPage,
        size: targetSize,
        keyword: keyword.isNotEmpty ? keyword : null,
        createdAtStart: start,
        createdAtEnd: end,
      );
      if (mounted) {
        setState(() {
          _wolLogs = res.records;
          _wolTotal = res.total;
          _wolCurrentPage = targetPage;
          _wolPageSize = targetSize;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isWolLoading = false);
    }
  }

  void _onRefresh() {
    _loadAudits(page: 1);
    _loadFileTransfers(page: 1);
    _loadWolLogs(page: 1);
    AppToast.info(
      context,
      title: 'Đã làm mới',
      description: 'Dữ liệu nhật ký & kiểm toán đã được cập nhật',
      autoCloseDuration: const Duration(seconds: 2),
    );
  }

  void _onSearchSubmit(String val) {
    if (_tabController.index == 0) {
      _loadAudits(page: 1);
    } else if (_tabController.index == 1) {
      _loadFileTransfers(page: 1);
    } else if (_tabController.index == 2) {
      _loadWolLogs(page: 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: context.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Page Header
            _buildPageHeader(context, colors, isDesktop),
            const SizedBox(height: 12),
            // 2. Compact Stats Ribbon
            _buildCompactStatsRibbon(colors, isDesktop),
            const SizedBox(height: 12),
            // 3. Unified Toolbar: Tabs + Search + Filter Chips
            _buildUnifiedToolbar(colors, isDesktop),
            const SizedBox(height: 12),
            // 4. Tab View Body
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildConnectionAuditsTab(colors, isDesktop),
                  _buildFileTransfersTab(colors, isDesktop),
                  _buildWolLogsTab(colors, isDesktop),
                  _buildAuditGuideTab(colors, isDesktop),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- 1. COMPACT PAGE HEADER ---
  Widget _buildPageHeader(
      BuildContext context, AppColorPalette colors, bool isDesktop) {
    final refreshButton = IconButton(
      icon: Icon(Icons.refresh_rounded, color: colors.primary, size: 20),
      tooltip: 'Làm mới dữ liệu',
      style: IconButton.styleFrom(
        backgroundColor: colors.surface,
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.all(8),
      ),
      onPressed: _onRefresh,
    );

    return ResponsivePageHeader(
      title: 'Nhật ký và kiểm toán hệ thống',
      subtitle:
          'Giám sát các phiên điều khiển từ xa, lịch sử truyền tệp và kiểm toán an toàn',
      actions: [refreshButton],
    );
  }

  // --- 2. COMPACT STATS RIBBON (Tiết kiệm diện tích) ---
  Widget _buildCompactStatsRibbon(AppColorPalette colors, bool isDesktop) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 820) {
            return Row(
              children: [
                _buildStatPill(
                  colors: colors,
                  icon: Icons.settings_remote_rounded,
                  iconColor: colors.primary,
                  label: 'Phiên kết nối:',
                  value: '$_auditTotal',
                ),
                _buildDivider(colors),
                _buildStatPill(
                  colors: colors,
                  icon: Icons.folder_shared_rounded,
                  iconColor: colors.warning,
                  label: 'Truyền gửi tệp:',
                  value: '$_transferTotal',
                ),
                _buildDivider(colors),
                _buildStatPill(
                  colors: colors,
                  icon: Icons.power_settings_new_rounded,
                  iconColor: colors.success,
                  label: 'Bật nguồn WOL:',
                  value: '$_wolTotal',
                ),
                _buildDivider(colors),
                _buildStatPill(
                  colors: colors,
                  icon: Icons.security_rounded,
                  iconColor: colors.primaryLight,
                  label: 'Kiểm toán:',
                  value: '100% Ghi vết',
                ),
              ],
            );
          }
          return Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _buildStatPill(
                colors: colors,
                icon: Icons.settings_remote_rounded,
                iconColor: colors.primary,
                label: 'Phiên:',
                value: '$_auditTotal',
              ),
              _buildStatPill(
                colors: colors,
                icon: Icons.folder_shared_rounded,
                iconColor: colors.warning,
                label: 'Tệp:',
                value: '$_transferTotal',
              ),
              _buildStatPill(
                colors: colors,
                icon: Icons.power_settings_new_rounded,
                iconColor: colors.success,
                label: 'WOL:',
                value: '$_wolTotal',
              ),
              _buildStatPill(
                colors: colors,
                icon: Icons.security_rounded,
                iconColor: colors.primaryLight,
                label: 'Kiểm toán:',
                value: '100% An toàn',
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStatPill({
    required AppColorPalette colors,
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: iconColor),
        const SizedBox(width: 6),
        Text(label,
            style: TextStyle(color: colors.textSecondary, fontSize: 12)),
        const SizedBox(width: 4),
        Text(value,
            style: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 12)),
      ],
    );
  }

  Widget _buildDivider(AppColorPalette colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Container(width: 1, height: 14, color: colors.border),
    );
  }

  // --- 3. UNIFIED TOOLBAR: TABS & FILTERS ---
  Widget _buildUnifiedToolbar(AppColorPalette colors, bool isDesktop) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 860;

          if (isWide) {
            return Row(
              children: [
                // TabBar
                _buildTabBarWidget(colors),
                const SizedBox(width: 12),
                const Spacer(),

                // Search & Date filters
                if (_tabController.index != 3) ...[
                  _buildSearchField(colors, width: 260),
                  const SizedBox(width: 8),
                  _buildDateFilterRow(colors),
                ],
              ],
            );
          }

          // Phone: search on its own line, date filters beneath it.
          if (constraints.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTabBarWidget(colors),
                if (_tabController.index != 3) ...[
                  const SizedBox(height: 8),
                  _buildSearchField(colors),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _buildDateFilterRow(colors),
                  ),
                ],
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTabBarWidget(colors),
              if (_tabController.index != 3) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _buildSearchField(colors)),
                    const SizedBox(width: 8),
                    _buildDateFilterRow(colors),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildTabBarWidget(AppColorPalette colors) {
    return TabBar(
      controller: _tabController,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
      ),
      labelColor: colors.primary,
      unselectedLabelColor: colors.textSecondary,
      labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
      unselectedLabelStyle:
          const TextStyle(fontWeight: FontWeight.normal, fontSize: 12.5),
      labelPadding: const EdgeInsets.symmetric(horizontal: 10),
      tabs: [
        Tab(
          height: 34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.settings_remote_rounded, size: 15),
              const SizedBox(width: 5),
              Text('Phiên điều khiển ($_auditTotal)'),
            ],
          ),
        ),
        Tab(
          height: 34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.folder_shared_rounded, size: 15),
              const SizedBox(width: 5),
              Text('Truyền gửi tệp ($_transferTotal)'),
            ],
          ),
        ),
        Tab(
          height: 34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.power_settings_new_rounded, size: 15),
              const SizedBox(width: 5),
              Text('Bật nguồn WOL ($_wolTotal)'),
            ],
          ),
        ),
        const Tab(
          height: 34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lightbulb_outline_rounded, size: 15),
              SizedBox(width: 5),
              Text('Hướng dẫn kiểm toán'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField(AppColorPalette colors, {double? width}) {
    final field = SizedBox(
      height: 34,
      child: TextField(
        controller: _searchController,
        onSubmitted: _onSearchSubmit,
        style: TextStyle(color: colors.textPrimary, fontSize: 12.5),
        decoration: InputDecoration(
          hintText: 'Tìm ID máy trạm, IP...',
          hintStyle: TextStyle(color: colors.textMuted, fontSize: 12),
          prefixIcon:
              Icon(Icons.search_rounded, size: 16, color: colors.textMuted),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 14),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    _searchController.clear();
                    _onSearchSubmit('');
                  },
                )
              : null,
          filled: true,
          fillColor: colors.surfaceDark,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: colors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: colors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: colors.primary, width: 1.5),
          ),
        ),
      ),
    );

    if (width != null) {
      return SizedBox(width: width, child: field);
    }
    return field;
  }

  Widget _buildDateFilterRow(AppColorPalette colors) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildFilterChip(colors, 'Tất cả', 'all'),
        const SizedBox(width: 4),
        _buildFilterChip(colors, 'Hôm nay', 'today'),
        const SizedBox(width: 4),
        _buildFilterChip(colors, '7 ngày', '7days'),
      ],
    );
  }

  Widget _buildFilterChip(AppColorPalette colors, String label, String key) {
    final isSelected = _dateFilter == key;
    return InkWell(
      onTap: () {
        if (!isSelected) {
          setState(() => _dateFilter = key);
          _loadAudits(page: 1);
          _loadFileTransfers(page: 1);
          _loadWolLogs(page: 1);
        }
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? colors.primary : colors.surfaceDark,
          borderRadius: BorderRadius.circular(6),
          border:
              Border.all(color: isSelected ? colors.primary : colors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? colors.primaryButtonText : colors.textSecondary,
          ),
        ),
      ),
    );
  }

  /// [compact] drops the secondary columns so the table stays readable on a
  /// phone instead of squeezing every column into ~300px.
  DaviModel<AuditModel> _buildAuditLogsDaviModel(AppColorPalette colors,
      {bool compact = false}) {
    return DaviModel<AuditModel>(
      rows: _audits,
      columns: [
        DaviColumn<AuditModel>(
          id: 'action',
          name: 'Loại tác vụ / Hành động',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.friendlyActionTitle.compareTo(b.friendlyActionTitle),
          cellWidget: (params) {
            final a = params.data;
            return Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: (a.isAuthenticatedSession
                            ? colors.primary
                            : colors.warning)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    a.isAuthenticatedSession
                        ? Icons.settings_remote_rounded
                        : Icons.cell_tower_rounded,
                    size: 16,
                    color: a.isAuthenticatedSession
                        ? colors.primary
                        : colors.warning,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              a.friendlyActionTitle,
                              style: TextStyle(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: (a.isAuthenticatedSession
                                      ? colors.success
                                      : colors.warning)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              a.isAuthenticatedSession
                                  ? 'Đã xác thực'
                                  : 'Khởi tạo',
                              style: TextStyle(
                                color: a.isAuthenticatedSession
                                    ? colors.success
                                    : colors.warning,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        a.friendlySummary,
                        style: TextStyle(color: colors.textMuted, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<AuditModel>(
          id: 'fromId',
          name: 'Máy thực hiện (From)',
          width: 160,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.fromId.compareTo(b.fromId),
          cellWidget: (params) {
            final a = params.data;
            if (a.isAuthenticatedSession) {
              return Row(
                children: [
                  Flexible(
                    child: Text(
                      a.fromId,
                      style: TextStyle(
                          color: colors.primary,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.copy_rounded,
                        size: 12, color: colors.textSecondary),
                    tooltip: 'Sao chép ID',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: a.fromId));
                      AppToast.info(context,
                          title: 'Đã sao chép',
                          description: 'Đã sao chép ID ${a.fromId}');
                    },
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                  ),
                ],
              );
            }
            return Row(
              children: [
                Icon(Icons.info_outline_rounded,
                    size: 12, color: colors.textMuted),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'IP: ${a.ip.isNotEmpty ? a.ip : "Chưa rõ"}',
                    style: TextStyle(color: colors.textMuted, fontSize: 11.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<AuditModel>(
          id: 'toId',
          name: 'Máy nhận điều khiển (To)',
          width: 180,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.toHostname.isNotEmpty
              ? a.toHostname.compareTo(b.toHostname)
              : a.toId.compareTo(b.toId),
          cellWidget: (params) {
            final a = params.data;
            return Row(
              children: [
                if (a.toHostname.isNotEmpty) ...[
                  Flexible(
                    child: Text(
                      a.toHostname,
                      style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    a.toId.isNotEmpty ? a.toId : '—',
                    style: TextStyle(
                        color: a.toHostname.isNotEmpty
                            ? colors.textSecondary
                            : colors.textPrimary,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                        fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (a.toId.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.copy_rounded,
                        size: 12, color: colors.textSecondary),
                    tooltip: 'Sao chép ID',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: a.toId));
                      AppToast.info(context,
                          title: 'Đã sao chép',
                          description: 'Đã sao chép ID ${a.toId}');
                    },
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                  ),
                ],
              ],
            );
          },
        ),
        if (!compact)
          DaviColumn<AuditModel>(
            id: 'ip',
            name: 'Địa chỉ IP & Vị trí',
            width: 160,
            sortable: true,
            dataComparator: (va, vb, a, b) => a.ip.compareTo(b.ip),
            cellWidget: (params) {
              final a = params.data;
              return Row(
                children: [
                  Flexible(
                    child: Text(
                      a.ip.isNotEmpty ? a.ip : '—',
                      style: TextStyle(
                          color: colors.textPrimary,
                          fontFamily: 'monospace',
                          fontSize: 11.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: a.isInternalNetwork
                          ? colors.success.withValues(alpha: 0.12)
                          : colors.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      a.isInternalNetwork ? 'Nội bộ' : 'Internet',
                      style: TextStyle(
                        color: a.isInternalNetwork
                            ? colors.success
                            : colors.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        DaviColumn<AuditModel>(
          id: 'time',
          name: 'Thời điểm & Trạng thái',
          width: 160,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.createdAt.compareTo(b.createdAt),
          cellWidget: (params) {
            final a = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  a.createdAt.isNotEmpty ? a.createdAt : '—',
                  style: TextStyle(color: colors.textSecondary, fontSize: 11.5),
                  overflow: TextOverflow.ellipsis,
                ),
                if (a.closedAt.isNotEmpty)
                  Text(
                    'Đóng: ${a.closedAt}',
                    style: TextStyle(color: colors.textMuted, fontSize: 10),
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            );
          },
        ),
        if (!compact)
          DaviColumn<AuditModel>(
            id: 'actions',
            name: 'Thao tác',
            width: 85,
            cellWidget: (params) {
              final a = params.data;
              return OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.border),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(28, 28),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
                onPressed: () => AuditDetailDialog.show(context, a),
                child: const Text('Chi tiết',
                    style:
                        TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
              );
            },
          ),
      ],
    );
  }

  DaviModel<FileTransferModel> _buildFileTransfersDaviModel(
      AppColorPalette colors,
      {bool compact = false}) {
    return DaviModel<FileTransferModel>(
      rows: _fileTransfers,
      columns: [
        DaviColumn<FileTransferModel>(
          id: 'direction',
          name: 'Hướng truyền gửi',
          width: 130,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.type.compareTo(b.type),
          cellWidget: (params) {
            final t = params.data;
            return Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: (t.type == 1 ? colors.primary : colors.warning)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    t.type == 1
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                    size: 15,
                    color: t.type == 1 ? colors.primary : colors.warning,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  t.type == 1 ? 'Tải lên' : 'Tải về',
                  style: TextStyle(
                    color: t.type == 1 ? colors.primary : colors.warning,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<FileTransferModel>(
          id: 'file',
          name: 'Tệp tin & Đường dẫn',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.fileName.compareTo(b.fileName),
          cellWidget: (params) {
            final t = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        t.fileName,
                        style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (t.isClipboard) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                              color: colors.primary.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.content_paste_rounded,
                                size: 10, color: colors.primary),
                            const SizedBox(width: 3),
                            Text(
                              'Ctrl+C/V',
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (t.totalSize > 0) ...[
                      const SizedBox(width: 6),
                      Text(
                        '(${t.formattedTotalSize})',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  t.directoryPath,
                  style: TextStyle(color: colors.textMuted, fontSize: 10.5),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          },
        ),
        if (!compact)
          DaviColumn<FileTransferModel>(
            id: 'stream',
            name: 'Luồng truyền (Từ → Đến)',
            grow: 1,
            sortable: true,
            dataComparator: (va, vb, a, b) =>
                a.friendlySummary.compareTo(b.friendlySummary),
            cellWidget: (params) {
              final t = params.data;
              return Text(
                t.friendlySummary,
                style: TextStyle(
                    color: colors.textPrimary,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    fontSize: 12),
                overflow: TextOverflow.ellipsis,
              );
            },
          ),
        DaviColumn<FileTransferModel>(
          id: 'time',
          name: 'Thời điểm',
          width: 160,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.createdAt.compareTo(b.createdAt),
          cellWidget: (params) {
            final t = params.data;
            return Text(
              t.createdAt.isNotEmpty ? t.createdAt : '—',
              style: TextStyle(color: colors.textSecondary, fontSize: 11.5),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<FileTransferModel>(
          id: 'actions',
          name: 'Thao tác',
          width: 85,
          cellWidget: (params) {
            final t = params.data;
            return OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.primary,
                side: BorderSide(color: colors.border),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(28, 28),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6)),
              ),
              onPressed: () => FileTransferDetailDialog.show(context, t),
              child: const Text('Chi tiết',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
            );
          },
        ),
      ],
    );
  }

  DaviModel<WolLogModel> _buildWolLogsDaviModel(AppColorPalette colors,
      {bool compact = false}) {
    return DaviModel<WolLogModel>(
      rows: _wolLogs,
      columns: [
        DaviColumn<WolLogModel>(
          id: 'sender',
          name: 'Mã log & Người gửi (From)',
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.id.compareTo(b.id),
          cellWidget: (params) {
            final log = params.data;
            Color badgeColor = colors.warning;
            if (log.isBootSuccess) {
              badgeColor = colors.success;
            } else if (log.isBootTimeout || log.isBootFailed) {
              badgeColor = colors.danger;
            }
            return Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    size: 17,
                    color: badgeColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '#${log.id} • ${log.friendlyCaller}',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        log.senderIp.isNotEmpty
                            ? 'IP: ${log.senderIp}'
                            : 'Hệ thống Admin',
                        style: TextStyle(color: colors.textMuted, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<WolLogModel>(
          id: 'target',
          name: 'Thiết bị cần bật (To / Target)',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.deviceCode.compareTo(b.deviceCode),
          cellWidget: (params) {
            final log = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        log.deviceCode.isNotEmpty ? log.deviceCode : '—',
                        style: TextStyle(
                          color: colors.primary,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (log.deviceCode.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        icon: Icon(Icons.copy_rounded,
                            size: 12, color: colors.textSecondary),
                        tooltip: 'Sao chép ID',
                        onPressed: () {
                          Clipboard.setData(
                              ClipboardData(text: log.deviceCode));
                          AppToast.info(context,
                              title: 'Đã sao chép',
                              description: 'Đã sao chép ID ${log.deviceCode}');
                        },
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(4),
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ],
                ),
                Text(
                  log.hostname.isNotEmpty
                      ? '${log.hostname} (${log.subnet}.x)'
                      : (log.subnet.isNotEmpty
                          ? 'Subnet: ${log.subnet}.x'
                          : '—'),
                  style: TextStyle(color: colors.textSecondary, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          },
        ),
        if (!compact)
          DaviColumn<WolLogModel>(
            id: 'relay',
            name: 'Máy trung gian (Relay)',
            grow: 1,
            sortable: true,
            dataComparator: (va, vb, a, b) =>
                a.friendlyRelay.compareTo(b.friendlyRelay),
            cellWidget: (params) {
              final log = params.data;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    log.friendlyRelay,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    log.friendlyMethod,
                    style: TextStyle(color: colors.textMuted, fontSize: 10.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              );
            },
          ),
        DaviColumn<WolLogModel>(
          id: 'magic',
          name: 'Gói Magic Packet',
          width: 120,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.sentCount.compareTo(b.sentCount),
          cellWidget: (params) {
            final log = params.data;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: (log.status == 'sent' ? colors.success : colors.primary)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                log.sentCount > 0
                    ? '${log.sentCount} gói'
                    : (log.status == 'queued' ? 'Chờ gửi' : '0 gói'),
                style: TextStyle(
                  color: log.status == 'sent' ? colors.success : colors.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
            );
          },
        ),
        DaviColumn<WolLogModel>(
          id: 'boot',
          name: 'Kết quả Khởi động',
          width: 160,
          sortable: true,
          cellWidget: (params) {
            final log = params.data;
            Color badgeColor = colors.warning;
            if (log.isBootSuccess) {
              badgeColor = colors.success;
            } else if (log.isBootTimeout || log.isBootFailed) {
              badgeColor = colors.danger;
            }
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    log.isBootSuccess
                        ? Icons.check_circle_rounded
                        : (log.isBootTimeout || log.isBootFailed
                            ? Icons.error_outline_rounded
                            : Icons.hourglass_top_rounded),
                    size: 13,
                    color: badgeColor,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      log.friendlyBootStatusTitle,
                      style: TextStyle(
                        color: badgeColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        DaviColumn<WolLogModel>(
          id: 'actions',
          name: 'Thời điểm & Chi tiết',
          width: 105,
          cellWidget: (params) {
            final log = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.border),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: const Size(28, 26),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  onPressed: () => WolLogDetailDialog.show(context, log),
                  child: const Text('Chi tiết',
                      style:
                          TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                ),
                if (log.createdAt.isNotEmpty)
                  Text(
                    log.createdAt.split(' ').first,
                    style: TextStyle(color: colors.textMuted, fontSize: 9.5),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildMobileCard(
    AppColorPalette colors, {
    required String title,
    required List<String> lines,
    required VoidCallback onTap,
  }) {
    return Card(
      color: colors.surface,
      child: ListTile(
        onTap: onTap,
        title: Text(title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines)
              if (line.isNotEmpty) Text(line),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  // --- 4. TAB 1: CONNECTION AUDITS TABLE ---
  Widget _buildConnectionAuditsTab(AppColorPalette colors, bool isDesktop) {
    if (_isAuditLoading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }

    if (_audits.isEmpty) {
      return _buildEmptyState(
        colors,
        icon: Icons.history_toggle_off_rounded,
        title: 'Chưa có nhật ký kết nối nào',
        description:
            'Khi kỹ thuật viên hoặc người dùng thực hiện kết nối điều khiển từ xa, lịch sử sẽ tự động hiển thị tại đây.',
      );
    }

    return Column(
      children: [
        Expanded(
          child: isDesktop
              ? AppTable(
                  child: Davi<AuditModel>(
                    _buildAuditLogsDaviModel(colors, compact: false),
                    columnWidthBehavior: ColumnWidthBehavior.scrollable,
                    onRowTap: (a) => AuditDetailDialog.show(context, a),
                  ),
                )
              : ListView.builder(
                  itemCount: _audits.length,
                  itemBuilder: (context, index) {
                    final a = _audits[index];
                    return _buildMobileCard(
                      colors,
                      title: a.friendlyActionTitle,
                      lines: [a.friendlySummary, a.networkType, a.createdAt],
                      onTap: () => AuditDetailDialog.show(context, a),
                    );
                  },
                ),
        ),
        // Pagination Footer
        _buildPaginationFooter(
          colors: colors,
          currentPage: _auditCurrentPage,
          pageSize: _auditPageSize,
          total: _auditTotal,
          onPageChanged: (newPage) => _loadAudits(page: newPage),
          onPageSizeChanged: (newSize) => _loadAudits(page: 1, size: newSize),
        ),
      ],
    );
  }

  // --- 5. TAB 2: FILE TRANSFERS TABLE ---
  Widget _buildFileTransfersTab(AppColorPalette colors, bool isDesktop) {
    if (_isTransferLoading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }

    if (_fileTransfers.isEmpty) {
      return _buildEmptyState(
        colors,
        icon: Icons.folder_open_rounded,
        title: 'Chưa có nhật ký truyền tệp tin nào',
        description:
            'Khi có hoạt động gửi tệp tin giữa các máy trạm, thông tin đường dẫn và đối tác truyền nhận sẽ được lưu lại tại đây.',
      );
    }

    return Column(
      children: [
        Expanded(
          child: isDesktop
              ? AppTable(
                  child: Davi<FileTransferModel>(
                    _buildFileTransfersDaviModel(colors, compact: false),
                    columnWidthBehavior: ColumnWidthBehavior.scrollable,
                    onRowTap: (t) => FileTransferDetailDialog.show(context, t),
                  ),
                )
              : ListView.builder(
                  itemCount: _fileTransfers.length,
                  itemBuilder: (context, index) {
                    final t = _fileTransfers[index];
                    return _buildMobileCard(
                      colors,
                      title: t.fileName,
                      lines: [t.friendlySummary, t.directionTitle, t.createdAt],
                      onTap: () => FileTransferDetailDialog.show(context, t),
                    );
                  },
                ),
        ),
        // Pagination Footer
        _buildPaginationFooter(
          colors: colors,
          currentPage: _transferCurrentPage,
          pageSize: _transferPageSize,
          total: _transferTotal,
          onPageChanged: (newPage) => _loadFileTransfers(page: newPage),
          onPageSizeChanged: (newSize) =>
              _loadFileTransfers(page: 1, size: newSize),
        ),
      ],
    );
  }

  // --- 6. TAB 3: WOL LOGS TABLE (Bật nguồn từ xa 4 giai đoạn) ---
  Widget _buildWolLogsTab(AppColorPalette colors, bool isDesktop) {
    if (_isWolLoading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }

    if (_wolLogs.isEmpty) {
      return _buildEmptyState(
        colors,
        icon: Icons.power_settings_new_rounded,
        title: 'Chưa có nhật ký phát lệnh WOL nào',
        description:
            'Khi quản trị viên hoặc kỹ thuật viên phát tín hiệu Bật nguồn từ xa (WOL), toàn bộ tiến trình 4 giai đoạn sẽ được ghi nhận và hiển thị tại đây.',
      );
    }

    return Column(
      children: [
        Expanded(
          child: isDesktop
              ? AppTable(
                  child: Davi<WolLogModel>(
                    _buildWolLogsDaviModel(colors, compact: false),
                    columnWidthBehavior: ColumnWidthBehavior.scrollable,
                    onRowTap: (log) => WolLogDetailDialog.show(context, log),
                  ),
                )
              : ListView.builder(
                  itemCount: _wolLogs.length,
                  itemBuilder: (context, index) {
                    final log = _wolLogs[index];
                    return _buildMobileCard(
                      colors,
                      title: log.friendlyTarget,
                      lines: [
                        log.friendlyCaller,
                        log.friendlyBootStatusTitle,
                        log.createdAt
                      ],
                      onTap: () => WolLogDetailDialog.show(context, log),
                    );
                  },
                ),
        ),
        // Pagination Footer
        _buildPaginationFooter(
          colors: colors,
          currentPage: _wolCurrentPage,
          pageSize: _wolPageSize,
          total: _wolTotal,
          onPageChanged: (newPage) => _loadWolLogs(page: newPage),
          onPageSizeChanged: (newSize) => _loadWolLogs(page: 1, size: newSize),
        ),
      ],
    );
  }

  // --- 7. TAB 4: AUDIT GUIDE TAB (Dành cho người Non-IT) ---
  Widget _buildAuditGuideTab(AppColorPalette colors, bool isDesktop) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner giới thiệu
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.verified_user_rounded,
                      size: 28, color: colors.primary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hệ Thống Kiểm Toán & Giám Sát An Toàn Thông Tin',
                        style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Nhật ký hệ thống được tự động ghi vết và lưu trữ độc lập trên máy chủ Bệnh viện. Mọi phiên hỗ trợ điều khiển máy trạm và truyền gửi tệp tin đều không thể xóa hoặc sửa đổi thủ công nhằm phục vụ thanh tra an toàn thông tin.',
                        style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12.5,
                            height: 1.35),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3 Thẻ Hướng Dẫn
          LayoutBuilder(
            builder: (context, constraints) {
              final width = isDesktop
                  ? (constraints.maxWidth - 24) / 3
                  : constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildGuideCard(
                    width: width,
                    colors: colors,
                    icon: Icons.search_rounded,
                    iconColor: colors.primary,
                    title: '1. Tra cứu khi có nghi vấn',
                    content:
                        'Khi cán bộ y tế báo có người điều khiển máy tính ngoài giờ làm việc hoặc lạ mặt, hãy nhập mã ID máy trạm vào ô tìm kiếm để kiểm tra chính xác thời gian và địa chỉ IP kết nối.',
                  ),
                  _buildGuideCard(
                    width: width,
                    colors: colors,
                    icon: Icons.folder_special_rounded,
                    iconColor: colors.warning,
                    title: '2. Kiểm soát dữ liệu truyền gửi',
                    content:
                        'Tab "Truyền gửi tệp" cho phép lãnh đạo và IT kiểm soát các tài liệu đã được chuyển qua lại giữa máy trạm và kỹ thuật viên, ngăn chặn rò rỉ hồ sơ bệnh án hoặc phát tán mã độc.',
                  ),
                  _buildGuideCard(
                    width: width,
                    colors: colors,
                    icon: Icons.shield_rounded,
                    iconColor: colors.success,
                    title: '3. Phân biệt mạng nội bộ & Internet',
                    content:
                        'Hệ thống tự động gắn nhãn "Nội bộ" cho các kết nối trong bệnh viện và "Internet" cho các kết nối từ xa ngoài viện, giúp dễ dàng nhận diện nguồn gốc truy cập.',
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildGuideCard({
    required double width,
    required AppColorPalette colors,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String content,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            content,
            style: TextStyle(
                color: colors.textSecondary, fontSize: 12.5, height: 1.35),
          ),
        ],
      ),
    );
  }

  // --- 7. EMPTY STATE ---
  Widget _buildEmptyState(
    AppColorPalette colors, {
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: colors.textMuted),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textSecondary, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- 8. PAGINATION FOOTER (Có chọn số lượng dòng) ---
  Widget _buildPaginationFooter({
    required AppColorPalette colors,
    required int currentPage,
    required int pageSize,
    required int total,
    required Function(int newPage) onPageChanged,
    Function(int newPageSize)? onPageSizeChanged,
  }) {
    final totalPages = max(1, (total / pageSize).ceil());
    final startIdx = total == 0 ? 0 : (currentPage - 1) * pageSize + 1;
    final endIdx = min(currentPage * pageSize, total);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Hiển thị $startIdx - $endIdx trên $total bản ghi',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              if (onPageSizeChanged != null) ...[
                AppDropdown<AppDropdownItem<int>>.compact(
                  width: 110,
                  height: 28,
                  items: const [
                    AppDropdownItem<int>(value: 10, label: '10 dòng'),
                    AppDropdownItem<int>(value: 15, label: '15 dòng'),
                    AppDropdownItem<int>(value: 30, label: '30 dòng'),
                    AppDropdownItem<int>(value: 50, label: '50 dòng'),
                  ],
                  initialItem: const [
                    AppDropdownItem<int>(value: 10, label: '10 dòng'),
                    AppDropdownItem<int>(value: 15, label: '15 dòng'),
                    AppDropdownItem<int>(value: 30, label: '30 dòng'),
                    AppDropdownItem<int>(value: 50, label: '50 dòng'),
                  ].firstWhere(
                    (item) => item.value == pageSize,
                    orElse: () =>
                        const AppDropdownItem<int>(value: 15, label: '15 dòng'),
                  ),
                  onChanged: (item) {
                    if (item != null && item.value != pageSize) {
                      onPageSizeChanged(item.value);
                    }
                  },
                ),
              ],
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Trang $currentPage / $totalPages',
                style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12),
              ),
              const SizedBox(width: 10),
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                color: colors.textPrimary,
                disabledColor: colors.textMuted,
                onPressed: currentPage > 1
                    ? () => onPageChanged(currentPage - 1)
                    : null,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                color: colors.textPrimary,
                disabledColor: colors.textMuted,
                onPressed: currentPage < totalPages
                    ? () => onPageChanged(currentPage + 1)
                    : null,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
