// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../users/data/models/user_model.dart';
import '../../../users/data/repositories/user_repository.dart';
import '../../data/models/device_model.dart';
import '../../data/repositories/device_repository.dart';

class VipAccessSection extends StatefulWidget {
  final DeviceModel device;
  final bool isCurrentUserSuperAdmin;
  final VoidCallback onSaved;

  const VipAccessSection({
    super.key,
    required this.device,
    required this.isCurrentUserSuperAdmin,
    required this.onSaved,
  });

  @override
  State<VipAccessSection> createState() => _VipAccessSectionState();
}

class _VipAccessSectionState extends State<VipAccessSection> {
  static const int _pageSize = 10;

  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _requestSeq = 0;

  bool _isInitialLoading = true;
  bool _isPageLoading = false;
  bool _isSaving = false;
  String? _pageError;

  bool _isVip = false;
  final Set<int> _selectedIds = <int>{};
  final Map<int, UserModel> _userCache = <int, UserModel>{};

  List<UserModel> _pageUsers = <UserModel>[];
  int _currentPage = 1;
  int _totalUsers = 0;

  @override
  void initState() {
    super.initState();
    _isVip = widget.device.isVip;
    _selectedIds.addAll(widget.device.authorizedUserIds);
    _loadInitialData();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  bool _isSuperUser(UserModel u) {
    return u.isSuperAdmin || u.hasPermission(AppPermissions.devicesVipOverride);
  }

  int get _totalPages {
    if (_totalUsers <= 0) return 1;
    return (_totalUsers + _pageSize - 1) ~/ _pageSize;
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isInitialLoading = true;
      _pageError = null;
    });

    final deviceRepo = getIt<DeviceRepository>();
    final userRepo = getIt<UserRepository>();

    try {
      final results = await Future.wait([
        deviceRepo.getVipAccess(widget.device.deviceCode),
        userRepo.getUsers(status: '1', current: 1, size: _pageSize),
      ]);

      if (!mounted) return;
      final vipRes = results[0] as Map<String, dynamic>;
      final pageRes = results[1] as dynamic;
      final selectedUsers =
          (vipRes['selected_users'] as List<UserModel>? ?? const <UserModel>[]);
      final rawIds = (vipRes['user_ids'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => int.tryParse(e.toString()) ?? 0)
          .where((e) => e > 0);

      setState(() {
        _isVip = vipRes['is_vip'] == true;
        _selectedIds
          ..clear()
          ..addAll(rawIds);
        for (final u in selectedUsers) {
          _userCache[u.id] = u;
        }
        final records = List<UserModel>.from(pageRes.records as List<UserModel>);
        for (final u in records) {
          _userCache[u.id] = u;
        }
        _pageUsers = records;
        _totalUsers = pageRes.total as int;
        _currentPage = 1;
        _isInitialLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pageError = 'Không thể tải danh sách người dùng.';
        _isInitialLoading = false;
      });
    }
  }

  Future<void> _fetchUsersPage({required int page}) async {
    final seq = ++_requestSeq;
    final keyword = _searchController.text.trim();

    setState(() {
      _isPageLoading = true;
      _pageError = null;
    });

    try {
      final userRepo = getIt<UserRepository>();
      final res = await userRepo.getUsers(
        status: '1',
        current: page,
        size: _pageSize,
        keyword: keyword.isNotEmpty ? keyword : null,
      );
      if (!mounted || seq != _requestSeq) return;

      setState(() {
        for (final u in res.records) {
          _userCache[u.id] = u;
        }
        _pageUsers = res.records;
        _totalUsers = res.total;
        _currentPage = page;
        _isPageLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _isPageLoading = false;
        _pageError = 'Không thể tải trang dữ liệu người dùng.';
      });
    }
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        _fetchUsersPage(page: 1);
      }
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    _fetchUsersPage(page: 1);
  }

  Future<void> _saveVipAccess() async {
    setState(() => _isSaving = true);
    final repo = getIt<DeviceRepository>();
    final ok = await repo.setVipAccess(
      widget.device.deviceCode,
      isVip: _isVip,
      userIds: _selectedIds.toList()..sort(),
    );
    if (!mounted) return;

    setState(() => _isSaving = false);
    if (ok) {
      AppToast.success(
        context,
        title: 'Đã lưu cấu hình',
        description: 'Cập nhật phân quyền bảo mật VIP thành công',
      );
      await _loadInitialData();
      widget.onSaved();
    } else {
      AppToast.error(
        context,
        title: 'Lỗi',
        description: 'Không thể cập nhật cấu hình bảo mật VIP.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    if (_isInitialLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32.0),
          child: CircularProgressIndicator(),
        ),
      );
    }

    final sortedSelectedIds = _selectedIds.toList()..sort();

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner explanation
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _isVip
                  ? colors.warning.withValues(alpha: 0.1)
                  : colors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(
                color: _isVip
                    ? colors.warning.withValues(alpha: 0.4)
                    : colors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _isVip ? Icons.shield_rounded : Icons.info_outline_rounded,
                  color: _isVip ? colors.warning : colors.primary,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isVip
                            ? 'Chế độ bảo mật cao (VIP) đang bật'
                            : 'Thiết bị ở chế độ tiêu chuẩn',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isVip
                            ? 'Chỉ Super Admin và các kỹ thuật viên được cấp quyền bên dưới mới có thể kết nối hoặc xem mật khẩu máy này.'
                            : 'Mọi kỹ thuật viên trong phòng CNTT đều có thể kết nối hỗ trợ bình thường.',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // VIP Switch Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.surfaceDark,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _isVip
                        ? colors.warning.withValues(alpha: 0.15)
                        : colors.surface,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                  child: Icon(
                    Icons.security_rounded,
                    color: _isVip ? colors.warning : colors.textMuted,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kích hoạt khóa bảo mật VIP',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Áp dụng cho máy Ban Giám Đốc, Kế toán, Máy chủ dữ liệu',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isVip,
                  activeThumbColor: colors.warning,
                  onChanged: widget.isCurrentUserSuperAdmin
                      ? (val) => setState(() => _isVip = val)
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (_isVip) ...[
            // Selected users summary across all pages
            _buildSelectedSummary(colors, sortedSelectedIds),
            const SizedBox(height: 12),

            // Search bar & total count
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    onSubmitted: (_) {
                      _debounce?.cancel();
                      _fetchUsersPage(page: 1);
                    },
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText:
                          'Tìm theo tên, @username, email hoặc khoa/đơn vị',
                      hintStyle:
                          TextStyle(color: colors.textMuted, fontSize: 12),
                      prefixIcon: Icon(Icons.search_rounded,
                          size: 18, color: colors.textMuted),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Xóa từ khóa',
                              icon: Icon(Icons.close_rounded,
                                  size: 16, color: colors.textSecondary),
                              onPressed: _clearSearch,
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: colors.surfaceDark,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                            AppDesignTokens.radiusControl),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                            AppDesignTokens.radiusControl),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                            AppDesignTokens.radiusControl),
                        borderSide: BorderSide(color: colors.primary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceDark,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    '$_totalUsers tài khoản',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      fontFeatures: AppDesignTokens.tabular,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Paginated user checklist
            Container(
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  if (_isPageLoading)
                    LinearProgressIndicator(
                      minHeight: 2,
                      color: colors.primary,
                      backgroundColor: Colors.transparent,
                    ),
                  if (_pageError != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded,
                              color: colors.danger, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _pageError!,
                              style: TextStyle(
                                  color: colors.danger, fontSize: 12),
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                _fetchUsersPage(page: _currentPage),
                            child: const Text('Thử lại'),
                          ),
                        ],
                      ),
                    )
                  else if (_pageUsers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Icon(Icons.person_search_rounded,
                              size: 28, color: colors.textMuted),
                          const SizedBox(height: 8),
                          Text(
                            _searchController.text.trim().isNotEmpty
                                ? 'Không tìm thấy người dùng khớp với "${_searchController.text.trim()}"'
                                : 'Không có tài khoản hoạt động',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Material(
                      type: MaterialType.transparency,
                      child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _pageUsers.length,
                      separatorBuilder: (_, __) =>
                          Divider(color: colors.border, height: 1),
                      itemBuilder: (ctx, idx) {
                        final u = _pageUsers[idx];
                        final isSuper = _isSuperUser(u);
                        final isSelected =
                            isSuper || _selectedIds.contains(u.id);

                        return CheckboxListTile(
                          dense: true,
                          value: isSelected,
                          activeColor:
                              isSuper ? colors.textMuted : colors.warning,
                          enabled: widget.isCurrentUserSuperAdmin && !isSuper,
                          secondary: CircleAvatar(
                            radius: 14,
                            backgroundColor:
                                colors.primary.withValues(alpha: 0.14),
                            child: Text(
                              (u.displayName.isNotEmpty
                                      ? u.displayName[0]
                                      : (u.username.isNotEmpty
                                          ? u.username[0]
                                          : 'U'))
                                  .toUpperCase(),
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          title: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              Text(
                                u.displayName,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              Text(
                                '(@${u.username})',
                                style: TextStyle(
                                  color: colors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              if (isSuper)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color:
                                        colors.warning.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(
                                        AppDesignTokens.radiusTag),
                                  ),
                                  child: Text(
                                    'Super Admin',
                                    style: TextStyle(
                                      color: colors.warning,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            u.department.isNotEmpty
                                ? '${u.department} · ${u.roleDisplay}'
                                : u.roleDisplay,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (widget.isCurrentUserSuperAdmin && !isSuper)
                              ? (bool? val) {
                                  setState(() {
                                    _userCache[u.id] = u;
                                    if (val == true) {
                                      _selectedIds.add(u.id);
                                    } else {
                                      _selectedIds.remove(u.id);
                                    }
                                  });
                                }
                              : null,
                        );
                      },
                    ),
                    ),

                  // Pagination footer
                  Divider(color: colors.border, height: 1),
                  _buildPaginationFooter(colors),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (widget.isCurrentUserSuperAdmin)
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.warning,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 18),
                label: Text(_isSaving ? 'Đang lưu...' : 'Lưu phân quyền VIP'),
                onPressed: _isSaving ? null : _saveVipAccess,
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.1),
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                border:
                    Border.all(color: colors.warning.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      color: colors.warning, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền chỉnh sửa phân quyền thiết bị VIP.',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectedSummary(
      AppColorPalette colors, List<int> sortedSelectedIds) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_outlined,
                  size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã cấp quyền (${sortedSelectedIds.length} người được chọn)',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppDesignTokens.tabular,
                  ),
                ),
              ),
              Text(
                'Super Admin luôn có quyền',
                style: TextStyle(color: colors.textMuted, fontSize: 11),
              ),
            ],
          ),
          if (sortedSelectedIds.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Chưa chọn kỹ thuật viên bổ sung nào. Chọn trong danh sách bên dưới để cấp quyền.',
              style: TextStyle(color: colors.textSecondary, fontSize: 11),
            ),
          ] else ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: sortedSelectedIds.map((id) {
                final cached = _userCache[id];
                final label = cached != null
                    ? '${cached.displayName} (@${cached.username})'
                    : 'Tài khoản #$id';
                final isSuper = cached != null && _isSuperUser(cached);

                return Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusTag),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (widget.isCurrentUserSuperAdmin && !isSuper) ...[
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => setState(() => _selectedIds.remove(id)),
                          child: Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(AppColorPalette colors) {
    final start = _totalUsers == 0 ? 0 : (_currentPage - 1) * _pageSize + 1;
    final end = (_currentPage * _pageSize).clamp(0, _totalUsers);
    final totalPages = _totalPages;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text(
            'Hiển thị $start–$end / $_totalUsers',
            style: TextStyle(
              color: colors.textMuted,
              fontSize: 11,
              fontFeatures: AppDesignTokens.tabular,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.border),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 30),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                icon: const Icon(Icons.chevron_left_rounded, size: 16),
                label: const Text('Trước'),
                onPressed: (!_isPageLoading && _currentPage > 1)
                    ? () => _fetchUsersPage(page: _currentPage - 1)
                    : null,
              ),
              const SizedBox(width: 8),
              Text(
                'Trang $_currentPage / $totalPages',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: AppDesignTokens.tabular,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.border),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 30),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: (!_isPageLoading && _currentPage < totalPages)
                    ? () => _fetchUsersPage(page: _currentPage + 1)
                    : null,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Sau'),
                    SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 16),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
