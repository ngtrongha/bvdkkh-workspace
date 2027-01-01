import 'dart:math';
import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/responsive_layouts.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../../shared/widgets/sliver_adaptive_body.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/user_repository.dart';
import '../bloc/user_bloc.dart';
import '../widgets/departments_tab.dart';
import '../widgets/positions_tab.dart';
import '../widgets/user_action_dialogs.dart';
import '../widgets/user_form_dialog.dart';
import '../widgets/user_mobile_card.dart';

class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedRole = ''; // '' = all, '1' = admin, '0' = tech
  String _selectedStatus = ''; // '' = all, '1' = active, '0' = locked, '-1' = pending
  int _pageSize = 10;
  int _activeTab = 0; // 0 = users, 1 = departments, 2 = positions

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _triggerSearch(BuildContext context, {int page = 1}) {
    context.read<UserBloc>().add(UserFetchRequested(
          page: page,
          size: _pageSize,
          keyword: _searchController.text.trim(),
          adminStatus: _selectedRole.isNotEmpty ? _selectedRole : null,
          status: _selectedStatus.isNotEmpty ? _selectedStatus : null,
        ));
  }

  void _resetFilters(BuildContext context) {
    setState(() {
      _searchController.clear();
      _selectedRole = '';
      _selectedStatus = '';
    });
    context.read<UserBloc>().add(UserFetchRequested(
          page: 1,
          size: _pageSize,
          keyword: '',
          adminStatus: null,
          status: null,
        ));
  }

  void _openUserDialog(BuildContext context, [UserModel? user]) {
    final bloc = context.read<UserBloc>();
    showDialog(
      context: context,
      builder: (ctx) => UserFormDialog(
        user: user,
        onSuccess: () {
          final state = bloc.state;
          final currentPage = state is UserLoaded ? state.currentPage : 1;
          bloc.add(UserFetchRequested(
            page: currentPage,
            size: _pageSize,
            keyword: _searchController.text.trim(),
            adminStatus: _selectedRole.isNotEmpty ? _selectedRole : null,
            status: _selectedStatus.isNotEmpty ? _selectedStatus : null,
          ));
        },
      ),
    );
  }

  void _confirmDeleteUser(
      BuildContext context, UserModel user, int currentPage) {
    if (user.id == 1) {
      AppToast.warning(
        context,
        title: 'Thao tác không khả dụng',
        description: 'Không thể xóa tài khoản quản trị viên gốc',
      );
      return;
    }

    final colors = AppColors.of(context);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.warning_amber_rounded,
                  color: AppColors.danger, size: 22),
            ),
            const SizedBox(width: 12),
            Text(
              'Xác nhận xóa tài khoản',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Bạn có chắc chắn muốn xóa tài khoản này khỏi hệ thống?',
              style: TextStyle(color: colors.textPrimary, fontSize: 14),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('Tên đăng nhập: ',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 13)),
                      Text(
                        '@${user.username}',
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  if (user.name.isNotEmpty && user.name != user.username) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text('Họ và tên: ',
                            style: TextStyle(
                                color: colors.textSecondary, fontSize: 13)),
                        Text(
                          user.name,
                          style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('Quyền hạn: ',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 13)),
                      Text(
                        user.roleDisplay,
                        style: TextStyle(
                          color: user.isSuperAdmin
                              ? colors.danger
                              : user.isAdmin
                                  ? colors.warning
                                  : colors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Lưu ý: Mọi phiên đăng nhập của người dùng này sẽ bị hủy ngay lập tức.',
              style: TextStyle(color: AppColors.danger, fontSize: 12),
            ),
          ],
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textSecondary,
              side: BorderSide(color: colors.border),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              context.read<UserBloc>().add(UserDeleteRequested(
                    ids: [user.id],
                    currentPage: currentPage,
                    pageSize: _pageSize,
                    keyword: _searchController.text.trim(),
                    adminStatus:
                        _selectedRole.isNotEmpty ? _selectedRole : null,
                    status: _selectedStatus.isNotEmpty ? _selectedStatus : null,
                  ));
              AppToast.info(
                context,
                title: 'Đã gửi yêu cầu',
                description: 'Đã gửi yêu cầu xóa tài khoản @${user.username}',
              );
            },
            child: const Text('Xác nhận xóa'),
          ),
        ],
      ),
    );
  }

  Future<void> _openBulkImport(BuildContext context) async {
    final repo = getIt<UserRepository>();
    final bloc = context.read<UserBloc>();
    try {
      final results = await Future.wait([
        repo.getDepartments(),
        repo.getPositions(),
      ]);
      if (!context.mounted) return;
      await showBulkImportUsersDialog(
        context,
        departments: results[0] as dynamic,
        positions: results[1] as dynamic,
        repository: repo,
        onImported: () => bloc.add(UserFetchRequested(
          page: 1,
          size: _pageSize,
          keyword: _searchController.text.trim(),
          adminStatus: _selectedRole.isNotEmpty ? _selectedRole : null,
          status: _selectedStatus.isNotEmpty ? _selectedStatus : null,
        )),
      );
    } catch (e) {
      if (!context.mounted) return;
      AppToast.error(
        context,
        title: 'Lỗi tải dữ liệu',
        description: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }

  Future<void> _handleResetActivation(BuildContext context, UserModel user) async {
    if (user.uuid.isEmpty) return;
    final repo = getIt<UserRepository>();
    final bloc = context.read<UserBloc>();
    try {
      final res = await repo.resetActivationCode(user.uuid);
      if (!context.mounted) return;
      await showActivationCodeResultDialog(
        context,
        employeeCode: res.employeeCode.isNotEmpty ? res.employeeCode : user.username,
        activationCode: res.activationCode,
        expiresAt: res.expiresAt,
      );
      if (!context.mounted) return;
      bloc.add(UserFetchRequested(page: 1, size: _pageSize));
    } catch (e) {
      if (!context.mounted) return;
      AppToast.error(
        context,
        title: 'Lỗi cấp mã kích hoạt',
        description: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }

  Future<void> _handleRevokeSessions(BuildContext context, UserModel user) async {
    if (user.uuid.isEmpty) return;
    try {
      await getIt<UserRepository>().revokeUserSessions(user.uuid);
      if (!context.mounted) return;
      AppToast.success(
        context,
        title: 'Đã thu hồi phiên',
        description: 'Đã đăng xuất toàn bộ thiết bị của @${user.username}',
      );
    } catch (e) {
      if (!context.mounted) return;
      AppToast.error(
        context,
        title: 'Lỗi thu hồi phiên',
        description: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }

  Widget _buildHeader(BuildContext context, AppColorPalette colors) {
    return ResponsivePageHeader(
      title: 'Quản lý Người dùng & Phân quyền',
      subtitle:
          'Quản trị tập trung tài khoản Message & Remote, bảo mật 2FA, lưu trữ My Document, khoa/phòng và chức vụ RBAC',
      leadingIcon: Icons.manage_accounts_rounded,
    );
  }

  Widget _buildTabBar(
    BuildContext context,
    AppColorPalette colors, {
    required bool canUsers,
    required bool canDepartments,
    required bool canPositions,
    required int effectiveTab,
  }) {
    final tabs = <(int, IconData, String)>[
      if (canUsers) (0, Icons.people_alt_rounded, 'Tài khoản'),
      if (canDepartments) (1, Icons.apartment_rounded, 'Khoa / Phòng'),
      if (canPositions) (2, Icons.admin_panel_settings_rounded, 'Chức vụ RBAC'),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (idx, icon, label) in tabs)
          ChoiceChip(
            avatar: Icon(
              icon,
              size: 16,
              color: effectiveTab == idx
                  ? colors.primaryButtonText
                  : colors.textSecondary,
            ),
            label: Text(label),
            selected: effectiveTab == idx,
            selectedColor: colors.primary,
            labelStyle: TextStyle(
              color: effectiveTab == idx
                  ? colors.primaryButtonText
                  : colors.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
            onSelected: (_) => setState(() => _activeTab = idx),
          ),
        if (effectiveTab == 0 && canUsers)
          OutlinedButton.icon(
            icon: const Icon(Icons.upload_file_rounded, size: 16),
            label: const Text('Nhập CSV'),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.border),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl)),
            ),
            onPressed: () => _openBulkImport(context),
          ),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context, AppColorPalette colors) {
    final searchField = TextField(
      controller: _searchController,
      style: TextStyle(color: colors.textPrimary),
      decoration: InputDecoration(
        hintText: 'Tìm theo tên đăng nhập, họ tên, email hoặc khoa/đơn vị',
        hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: colors.textMuted),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear_rounded, size: 16),
                onPressed: () {
                  _searchController.clear();
                  _triggerSearch(context);
                },
              )
            : null,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      onSubmitted: (_) => _triggerSearch(context),
    );

    final filterControls = <Widget>[
      IconButton(
        icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
        tooltip: 'Tải lại danh sách',
        onPressed: () => _triggerSearch(context),
      ),
      ElevatedButton.icon(
        icon: const Icon(Icons.person_add_rounded, size: 16),
        label: const Text('Thêm tài khoản'),
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.primaryButtonText,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl)),
        ),
        onPressed: () => _openUserDialog(context),
      ),
      AppDropdown<AppDropdownItem<String>>(
        width: 170,
        items: const [
          AppDropdownItem<String>(value: '', label: 'Tất cả quyền'),
          AppDropdownItem<String>(value: '1', label: 'Quản trị viên (Admin)'),
          AppDropdownItem<String>(value: '0', label: 'Kỹ thuật viên (User)'),
        ],
        initialItem: const [
          AppDropdownItem<String>(value: '', label: 'Tất cả quyền'),
          AppDropdownItem<String>(value: '1', label: 'Quản trị viên (Admin)'),
          AppDropdownItem<String>(value: '0', label: 'Kỹ thuật viên (User)'),
        ].firstWhere(
          (item) => item.value == _selectedRole,
          orElse: () => const AppDropdownItem<String>(value: '', label: 'Tất cả quyền'),
        ),
        onChanged: (item) {
          if (item != null) {
            setState(() => _selectedRole = item.value);
            _triggerSearch(context);
          }
        },
      ),
      const SizedBox(width: 8),
      AppDropdown<AppDropdownItem<String>>(
        width: 165,
        items: const [
          AppDropdownItem<String>(value: '', label: 'Tất cả trạng thái'),
          AppDropdownItem<String>(value: '1', label: 'Hoạt động'),
          AppDropdownItem<String>(value: '-1', label: 'Chờ kích hoạt'),
          AppDropdownItem<String>(value: '0', label: 'Đã khóa'),
        ],
        initialItem: const [
          AppDropdownItem<String>(value: '', label: 'Tất cả trạng thái'),
          AppDropdownItem<String>(value: '1', label: 'Hoạt động'),
          AppDropdownItem<String>(value: '-1', label: 'Chờ kích hoạt'),
          AppDropdownItem<String>(value: '0', label: 'Đã khóa'),
        ].firstWhere(
          (item) => item.value == _selectedStatus,
          orElse: () => const AppDropdownItem<String>(value: '', label: 'Tất cả trạng thái'),
        ),
        onChanged: (item) {
          if (item != null) {
            setState(() => _selectedStatus = item.value);
            _triggerSearch(context);
          }
        },
      ),
      const SizedBox(width: 8),
      ElevatedButton.icon(
        icon: const Icon(Icons.filter_alt_rounded, size: 16),
        label: const Text('Lọc'),
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.primaryButtonText,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl)),
        ),
        onPressed: () => _triggerSearch(context),
      ),
      const SizedBox(width: 6),
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.textSecondary,
          side: BorderSide(color: colors.border),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl)),
        ),
        onPressed: () => _resetFilters(context),
        child: const Text('Đặt lại'),
      ),
    ];

    return ResponsiveFilterBar(
      leading: searchField,
      children: filterControls,
    );
  }

  Widget _buildErrorState(BuildContext context, AppColorPalette colors, String message) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline_rounded, size: 48, color: AppColors.danger),
          const SizedBox(height: 12),
          Text(
            'Đã xảy ra lỗi khi tải danh sách tài khoản',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Thử lại'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.primary,
              foregroundColor: colors.primaryButtonText,
            ),
            onPressed: () => _triggerSearch(context),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, AppColorPalette colors) {
    return Container(
      padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person_off_rounded, size: 48, color: colors.textMuted),
            const SizedBox(height: 12),
            Text(
              'Không tìm thấy tài khoản nào phù hợp',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Hãy thử thay đổi từ khóa hoặc bộ lọc tìm kiếm',
              style: TextStyle(color: colors.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () => _resetFilters(context),
              child: const Text('Đặt lại bộ lọc'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final authState = context.watch<AuthBloc>().state;
    final userInfo = authState is AuthAuthenticated ? authState.userInfo : null;
    final canUsers = userInfo?.hasPermission(AppPermissions.usersManage) ?? false;
    final canDepartments =
        userInfo?.hasPermission(AppPermissions.departmentsManage) ?? false;
    final canPositions =
        userInfo?.hasPermission(AppPermissions.positionsManage) ?? false;
    final allowedTabIds = <int>[
      if (canUsers) 0,
      if (canDepartments) 1,
      if (canPositions) 2,
    ];
    final effectiveTab = allowedTabIds.isEmpty
        ? -1
        : (allowedTabIds.contains(_activeTab)
            ? _activeTab
            : allowedTabIds.first);

    if (allowedTabIds.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Text(
            'Bạn không có quyền truy cập quản lý người dùng.',
            style: TextStyle(color: colors.textSecondary, fontSize: 14),
          ),
        ),
      );
    }

    return BlocProvider(
      create: (context) {
        final bloc = UserBloc(getIt());
        if (canUsers) {
          bloc.add(UserFetchRequested(size: _pageSize));
        }
        return bloc;
      },
      child: Builder(
        builder: (context) {
          final isDesktop = context.isDesktop;

          if (isDesktop) {
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Padding(
                padding: context.pagePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(context, colors),
                    const SizedBox(height: 10),
                    _buildTabBar(
                      context,
                      colors,
                      canUsers: canUsers,
                      canDepartments: canDepartments,
                      canPositions: canPositions,
                      effectiveTab: effectiveTab,
                    ),
                    const SizedBox(height: 12),
                    if (effectiveTab == 1)
                      const Expanded(child: DepartmentsTab())
                    else if (effectiveTab == 2)
                      const Expanded(child: PositionsTab())
                    else ...[
                      _buildToolbar(context, colors),
                      const SizedBox(height: 12),
                      Expanded(
                        child: BlocBuilder<UserBloc, UserState>(
                          builder: (context, state) {
                            if (state is UserLoading) {
                              return Center(
                                child: CircularProgressIndicator(
                                    color: colors.primary),
                              );
                            }
                            if (state is UserError) {
                              return _buildErrorState(
                                  context, colors, state.message);
                            }
                            if (state is UserLoaded) {
                              if (state.users.isEmpty) {
                                return _buildEmptyState(context, colors);
                              }
                              return _buildDesktopTable(context, colors, state);
                            }
                            return const SizedBox.shrink();
                          },
                        ),
                      ),
                      BlocBuilder<UserBloc, UserState>(
                        builder: (context, state) =>
                            _buildPagination(context, colors, state),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }

          if (effectiveTab == 1 || effectiveTab == 2) {
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Padding(
                padding: context.pagePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(context, colors),
                    const SizedBox(height: 10),
                    _buildTabBar(
                      context,
                      colors,
                      canUsers: canUsers,
                      canDepartments: canDepartments,
                      canPositions: canPositions,
                      effectiveTab: effectiveTab,
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: effectiveTab == 1
                          ? const DepartmentsTab()
                          : const PositionsTab(),
                    ),
                  ],
                ),
              ),
            );
          }

          final toolbarExtent =
              context.isCompact ? 132.0 + 24 : 64.0 + 24;

          return BlocBuilder<UserBloc, UserState>(
            builder: (context, state) {
              return Scaffold(
                backgroundColor: Colors.transparent,
                body: SliverAdaptiveBody(
                  header: Padding(
                    padding: context.pagePadding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeader(context, colors),
                        const SizedBox(height: 10),
                        _buildTabBar(
                          context,
                          colors,
                          canUsers: canUsers,
                          canDepartments: canDepartments,
                          canPositions: canPositions,
                          effectiveTab: effectiveTab,
                        ),
                      ],
                    ),
                  ),
                  toolbarExtent: toolbarExtent,
                  toolbarBackground: colors.surface,
                  toolbar: SizedBox(
                    height: toolbarExtent,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        context.pagePadding.left,
                        12,
                        context.pagePadding.right,
                        12,
                      ),
                      child: _buildToolbar(context, colors),
                    ),
                  ),
                  slivers: [
                    if (state is UserLoading)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: CircularProgressIndicator(
                              color: colors.primary),
                        ),
                      )
                    else if (state is UserError)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildErrorState(context, colors, state.message),
                      )
                    else if (state is UserLoaded && state.users.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildEmptyState(context, colors),
                      )
                    else if (state is UserLoaded) ...[
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          context.pagePadding.left,
                          8,
                          context.pagePadding.right,
                          8,
                        ),
                        sliver: SliverList.separated(
                          itemCount: state.users.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (ctx, index) {
                            final u = state.users[index];
                            return UserMobileCard(
                              user: u,
                              onEdit: () => _openUserDialog(ctx, u),
                              onDelete: () => _confirmDeleteUser(
                                ctx,
                                u,
                                state.currentPage,
                              ),
                            );
                          },
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            context.pagePadding.left,
                            0,
                            context.pagePadding.right,
                            16,
                          ),
                          child: _buildPagination(context, colors, state),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  DaviModel<UserModel> _buildDaviModel(
      BuildContext context, AppColorPalette colors, UserLoaded state) {
    return DaviModel<UserModel>(
      rows: state.users,
      columns: [
        DaviColumn<UserModel>(
                      id: 'id',
                      name: 'ID',
                      width: 75,
                      sortable: true,
                      dataComparator: (va, vb, a, b) => a.id.compareTo(b.id),
                      cellWidget: (params) {
                      final u = params.data;
                      return Center(
                      child: Container(
                      padding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                      color: colors.surfaceDark,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: colors.border),
                      ),
                      child: Text(
                      '#${u.id}',
                      style: AppDesignTokens.mono(
                      colors.textSecondary,
                      size: 11,
                      weight: FontWeight.w500,
                      ),
                      ),
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'user',
                      name: 'Tài khoản & Người dùng',
                      width: 220,
                      grow: 2,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.username.compareTo(b.username),
                      cellWidget: (params) {
                      final u = params.data;
                      final uName = u.username.toLowerCase().trim();
                      final isRootAdmin = u.id == 1 ||
                      uName == 'root' ||
                      uName == 'admin';

                      return Row(
                      children: [
                      CircleAvatar(
                      radius: 16,
                      backgroundColor: u.isSuperAdmin
                      ? colors.danger
                      .withValues(alpha: 0.18)
                      : u.isAdmin
                      ? colors.warning
                      .withValues(alpha: 0.18)
                      : colors.primary
                      .withValues(alpha: 0.15),
                      child: Text(
                      u.displayName.isNotEmpty
                      ? u.displayName[0].toUpperCase()
                      : 'U',
                      style: TextStyle(
                      color: u.isSuperAdmin
                      ? colors.danger
                      : u.isAdmin
                      ? colors.warning
                      : colors.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      ),
                      ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                      child: Column(
                      crossAxisAlignment:
                      CrossAxisAlignment.start,
                      mainAxisAlignment:
                      MainAxisAlignment.center,
                      children: [
                      Row(
                      children: [
                      Flexible(
                      child: Text(
                      '@${u.username}',
                      style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight:
                      FontWeight.w500,
                      fontSize: 13,
                      ),
                      overflow:
                      TextOverflow.ellipsis,
                      ),
                      ),
                      if (isRootAdmin) ...[
                      const SizedBox(width: 8),
                      Container(
                      padding:
                      const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2),
                      decoration: BoxDecoration(
                      color: colors.warning
                      .withValues(alpha: 0.15),
                      borderRadius:
                      BorderRadius.circular(4),
                      ),
                      child: Text(
                      'Root',
                      style: TextStyle(
                      color: colors.warning,
                      fontSize: 11,
                      fontWeight:
                      FontWeight.w500,
                      ),
                      ),
                      ),
                      ],
                      if (u.itDutyEligible) ...[
                      const SizedBox(width: 8),
                      Container(
                      padding:
                      const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2),
                      decoration: BoxDecoration(
                      color: colors.primary
                      .withValues(alpha: 0.12),
                      borderRadius:
                      BorderRadius.circular(4),
                      ),
                      child: Text(
                      'Trực IT',
                      style: TextStyle(
                      color: colors.primary,
                      fontSize: 11,
                      fontWeight:
                      FontWeight.w500,
                      ),
                      ),
                      ),
                      ],
                      ],
                      ),
                      if (u.name.isNotEmpty &&
                      u.name != u.username)
                      Text(
                      u.title.isNotEmpty ? '${u.name} · ${u.title}' : u.name,
                      style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      if (u.department.isNotEmpty)
                      Text(
                      u.department,
                      style: TextStyle(
                      color: colors.primary,
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      if (u.email.isNotEmpty)
                      Text(
                      u.email,
                      style: TextStyle(
                      color: colors.textMuted,
                      fontSize: 10,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      ],
                      ),
                      ),
                      ],
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'role',
                      name: 'Vai trò RBAC',
                      width: 170,
                      grow: 1,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.positionLevel.compareTo(b.positionLevel),
                      cellWidget: (params) {
                      final u = params.data;
                      final tint = u.positionLevel == 0
                          ? colors.danger
                          : (u.positionLevel <= 10
                              ? colors.warning
                              : (u.positionLevel <= 20
                                  ? colors.primary
                                  : colors.textSecondary));
                      return Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                      padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                      color: tint.withValues(alpha: 0.3),
                      ),
                      ),
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                      Icon(
                      u.positionLevel == 0
                          ? Icons.verified_user_rounded
                          : (u.positionLevel <= 10
                              ? Icons.admin_panel_settings_rounded
                              : Icons.badge_rounded),
                      size: 13,
                      color: tint,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                      child: Text(
                      u.roleDisplay,
                      style: TextStyle(
                      color: tint,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      ),
                      ],
                      ),
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'security',
                      name: 'Xác thực bảo mật',
                      width: 150,
                      grow: 1,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.loginVerifyDisplay
                      .compareTo(b.loginVerifyDisplay),
                      cellWidget: (params) {
                      final u = params.data;
                      return Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                      padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                      color: (u.isTfaEnabled
                      ? colors.success
                      : colors.textMuted)
                      .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                      Icon(
                      u.isTfaEnabled
                      ? Icons.verified_user_rounded
                      : Icons
                      .lock_outline_rounded,
                      size: 12,
                      color: u.isTfaEnabled
                      ? colors.success
                      : colors.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                      child: Text(
                      u.loginVerifyDisplay,
                      style: TextStyle(
                      color: u.isTfaEnabled
                      ? colors.success
                      : colors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      ),
                      ],
                      ),
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'status',
                      name: 'Trạng thái',
                      width: 120,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.status.compareTo(b.status),
                      cellWidget: (params) {
                      final u = params.data;
                      return Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                      padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                      color: (u.isActive
                      ? colors.success
                      : colors.danger)
                      .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                      color: (u.isActive
                      ? colors.success
                      : colors.danger)
                      .withValues(alpha: 0.3),
                      ),
                      ),
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                      Icon(
                      u.isActive
                      ? Icons.check_circle_rounded
                      : Icons.block_rounded,
                      size: 11,
                      color: u.isActive
                      ? colors.success
                      : colors.danger,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                      child: Text(
                      u.statusDisplay,
                      style: TextStyle(
                      color: u.isActive
                      ? colors.success
                      : colors.danger,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      ),
                      ],
                      ),
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'createdAt',
                      name: 'Ngày tạo',
                      width: 140,
                      grow: 1,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.createdAt.compareTo(b.createdAt),
                      cellWidget: (params) {
                      final u = params.data;
                      return Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                      u.createdAt.isNotEmpty ? u.createdAt : '—',
                      style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'storage',
                      name: 'My Document',
                      width: 135,
                      sortable: true,
                      dataComparator: (va, vb, a, b) =>
                      a.storageUsedBytes.compareTo(b.storageUsedBytes),
                      cellWidget: (params) {
                      final u = params.data;
                      return Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                      u.storageDisplay,
                      style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11,
                      ),
                      overflow: TextOverflow.ellipsis,
                      ),
                      );
                      },
                      ),
                      DaviColumn<UserModel>(
                      id: 'actions',
                      name: 'Thao tác',
                      width: 120,
                      sortable: false,
                      cellWidget: (params) {
                      final u = params.data;
                      final uName = u.username.toLowerCase().trim();
                      final isRootAdmin = u.id == 1 ||
                      uName == 'root' ||
                      uName == 'admin';

                      return Center(
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                      IconButton(
                      icon: Icon(Icons.edit_outlined,
                      size: 16, color: colors.primary),
                      tooltip: 'Chỉnh sửa tài khoản',
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      onPressed: () =>
                      _openUserDialog(context, u),
                      ),
                      const SizedBox(width: 4),
                      PopupMenuButton<String>(
                      tooltip: 'Thao tác khác',
                      icon: Icon(Icons.more_vert_rounded,
                      size: 16, color: colors.textSecondary),
                      iconSize: 16,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onSelected: (value) {
                      if (value == 'quota') {
                      showStorageQuotaDialog(
                      context,
                      user: u,
                      repository: getIt<UserRepository>(),
                      onUpdated: () => _triggerSearch(
                      context, page: state.currentPage),
                      );
                      } else if (value == 'activation') {
                      _handleResetActivation(context, u);
                      } else if (value == 'revoke') {
                      _handleRevokeSessions(context, u);
                      } else if (value == 'delete' && !isRootAdmin) {
                      _confirmDeleteUser(
                      context, u, state.currentPage);
                      }
                      },
                      itemBuilder: (ctx) => [
                      if (u.uuid.isNotEmpty)
                      const PopupMenuItem(
                      value: 'quota',
                      child: Text('Hạn mức My Document'),
                      ),
                      if (u.uuid.isNotEmpty)
                      const PopupMenuItem(
                      value: 'activation',
                      child: Text('Cấp lại mã kích hoạt (24h)'),
                      ),
                      if (u.uuid.isNotEmpty)
                      const PopupMenuItem(
                      value: 'revoke',
                      child: Text('Thu hồi phiên đăng nhập'),
                      ),
                      PopupMenuItem(
                      value: 'delete',
                      enabled: !isRootAdmin,
                      child: Text(
                      'Xóa tài khoản',
                      style: TextStyle(
                      color: isRootAdmin
                      ? colors.textMuted
                      : AppColors.danger,
                      ),
                      ),
                      ),
                      ],
                      ),
                      ],
                      ),
                      );
                      },
                      ),
                      ],
                      );

  }

  Widget _buildDesktopTable(
    BuildContext context,
    AppColorPalette colors,
    UserLoaded state,
  ) {
    final model = _buildDaviModel(context, colors, state);
    return AppTable(
      child: Davi<UserModel>(
        model,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
      ),
    );
  }

  Widget _buildPagination(
      BuildContext context, AppColorPalette colors, UserState state) {
    if (state is! UserLoaded || state.users.isEmpty) {
      return const SizedBox.shrink();
    }

    final startRecord = (state.currentPage - 1) * state.pageSize + 1;
    final endRecord = min(state.currentPage * state.pageSize, state.total);
    final totalPages = state.totalPages;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: context.isCompact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Hiển thị $startRecord - $endRecord trên tổng số ${state.total} tài khoản',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildPageSizePicker(context, state),
                    ),
                    const SizedBox(width: 8),
                    _buildPageNav(context, state, totalPages),
                  ],
                ),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      'Hiển thị $startRecord - $endRecord trên tổng số ${state.total} tài khoản',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 16),
                    _buildPageSizePicker(context, state),
                  ],
                ),
                _buildPageNav(context, state, totalPages),
              ],
            ),
    );
  }

  Widget _buildPageSizePicker(BuildContext context, UserLoaded state) {
    return AppDropdown<AppDropdownItem<int>>.compact(
      width: 125,
      items: const [
        AppDropdownItem<int>(value: 10, label: '10 / trang'),
        AppDropdownItem<int>(value: 20, label: '20 / trang'),
        AppDropdownItem<int>(value: 50, label: '50 / trang'),
        AppDropdownItem<int>(value: 100, label: '100 / trang'),
      ],
      initialItem: const [
        AppDropdownItem<int>(value: 10, label: '10 / trang'),
        AppDropdownItem<int>(value: 20, label: '20 / trang'),
        AppDropdownItem<int>(value: 50, label: '50 / trang'),
        AppDropdownItem<int>(value: 100, label: '100 / trang'),
      ].firstWhere(
        (item) => item.value == _pageSize,
        orElse: () => const AppDropdownItem<int>(
            value: 10, label: '10 / trang'),
      ),
      onChanged: (item) {
        if (item != null && item.value != _pageSize) {
          setState(() => _pageSize = item.value);
          context.read<UserBloc>().add(
                UserFetchRequested(
                  page: 1,
                  size: item.value,
                  keyword: _searchController.text.trim(),
                  adminStatus:
                      _selectedRole.isNotEmpty ? _selectedRole : null,
                  status: _selectedStatus.isNotEmpty ? _selectedStatus : null,
                ),
              );
        }
      },
    );
  }

  Widget _buildPageNav(BuildContext context, UserLoaded state, int totalPages) {
    final colors = AppColors.of(context);

    void go(int page) => context.read<UserBloc>().add(
          UserFetchRequested(
            page: page,
            size: state.pageSize,
            keyword: state.keyword,
            status: state.status,
            adminStatus: state.adminStatus,
          ),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          icon: const Icon(Icons.first_page_rounded, size: 18),
          tooltip: 'Trang đầu',
          onPressed: state.currentPage > 1 ? () => go(1) : null,
        ),
        IconButton(
          icon: const Icon(Icons.chevron_left_rounded, size: 18),
          tooltip: 'Trang trước',
          onPressed: state.currentPage > 1
              ? () => go(state.currentPage - 1)
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0),
          child: Text(
            'Trang ${state.currentPage} / $totalPages',
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_right_rounded, size: 18),
          tooltip: 'Trang sau',
          onPressed: state.currentPage < totalPages
              ? () => go(state.currentPage + 1)
              : null,
        ),
        IconButton(
          icon: const Icon(Icons.last_page_rounded, size: 18),
          tooltip: 'Trang cuối',
          onPressed: state.currentPage < totalPages ? () => go(totalPages) : null,
        ),
      ],
    );
  }
}
