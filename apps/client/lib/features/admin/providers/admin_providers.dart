import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../data/remote/hospital_api_client.dart';
import '../../../domain/models/admin_models.dart';
import '../../../domain/models/department.dart';
import '../../../domain/models/staff_user.dart';
import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';

const String _offlineAdminError =
    'Chưa kết nối máy chủ LAN. Vui lòng đăng nhập trực tuyến để thao tác quản trị.';

({String baseUrl, String accessToken}) _requireLiveAuth(Ref ref) {
  final auth = ref.read(authControllerProvider);
  final token = auth.accessToken;
  if (!auth.isLiveServerMode || token == null || token.isEmpty) {
    throw const HospitalApiException(503, _offlineAdminError);
  }
  final prefs = ref.read(appPreferencesProvider);
  return (baseUrl: prefs.lanServerUrl, accessToken: token);
}

class AdminDepartmentsController extends Notifier<List<Department>> {
  @override
  List<Department> build() {
    ref.watch(authControllerProvider.select((s) => s.isLiveServerMode));
    return const <Department>[];
  }

  Future<void> refreshFromServer() async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (!auth.isLiveServerMode || token == null || token.isEmpty) {
      state = const <Department>[];
      return;
    }
    final prefs = ref.read(appPreferencesProvider);
    final items = await ref
        .read(hospitalApiClientProvider)
        .adminListDepartments(
          baseUrl: prefs.lanServerUrl,
          accessToken: token,
        );
    if (!ref.mounted) return;
    state = items;
    await ref.read(chatRepositoryProvider).replaceLocalDepartments(items);
  }

  Future<Department> createDepartment({
    String? parentId,
    required String code,
    required String name,
    required DepartmentUnitType unitType,
    String description = '',
    int sortOrder = 0,
    bool autoCreateRoom = true,
  }) async {
    final live = _requireLiveAuth(ref);
    final created = await ref
        .read(hospitalApiClientProvider)
        .adminCreateDepartment(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          parentId: parentId,
          code: code,
          name: name,
          unitType: unitType,
          description: description,
          sortOrder: sortOrder,
          autoCreateRoom: autoCreateRoom,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return created;
  }

  Future<Department> updateDepartment({
    required String departmentId,
    String? parentId,
    required String code,
    required String name,
    required DepartmentUnitType unitType,
    String description = '',
    int sortOrder = 0,
    bool isActive = true,
  }) async {
    final live = _requireLiveAuth(ref);
    final updated = await ref
        .read(hospitalApiClientProvider)
        .adminUpdateDepartment(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          departmentId: departmentId,
          parentId: parentId,
          code: code,
          name: name,
          unitType: unitType,
          description: description,
          sortOrder: sortOrder,
          isActive: isActive,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return updated;
  }

  Future<void> deleteDepartment(String departmentId) async {
    final live = _requireLiveAuth(ref);
    await ref
        .read(hospitalApiClientProvider)
        .adminDeleteDepartment(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          departmentId: departmentId,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
  }
}

final adminDepartmentsProvider =
    NotifierProvider<AdminDepartmentsController, List<Department>>(
      AdminDepartmentsController.new,
    );

class AdminPositionsController extends Notifier<List<HospitalPosition>> {
  @override
  List<HospitalPosition> build() {
    ref.watch(authControllerProvider.select((s) => s.isLiveServerMode));
    return const <HospitalPosition>[];
  }

  Future<void> refreshFromServer() async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (!auth.isLiveServerMode || token == null || token.isEmpty) {
      state = const <HospitalPosition>[];
      return;
    }
    final prefs = ref.read(appPreferencesProvider);
    final items = await ref
        .read(hospitalApiClientProvider)
        .adminListPositions(
          baseUrl: prefs.lanServerUrl,
          accessToken: token,
        );
    if (ref.mounted) {
      state = items;
    }
  }

  Future<HospitalPosition> createPosition({
    required String code,
    required String name,
    String description = '',
    int level = 100,
    required List<AppPermission> permissions,
    required VisibilityScope defaultVisibilityScope,
    List<String> defaultVisibleDepartmentIds = const <String>[],
  }) async {
    final live = _requireLiveAuth(ref);
    final created = await ref
        .read(hospitalApiClientProvider)
        .adminCreatePosition(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          code: code,
          name: name,
          description: description,
          level: level,
          permissions: permissions,
          defaultVisibilityScope: defaultVisibilityScope,
          defaultVisibleDepartmentIds: defaultVisibleDepartmentIds,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return created;
  }

  Future<HospitalPosition> updatePosition({
    required String positionId,
    required String code,
    required String name,
    String description = '',
    int level = 100,
    required List<AppPermission> permissions,
    required VisibilityScope defaultVisibilityScope,
    List<String> defaultVisibleDepartmentIds = const <String>[],
  }) async {
    final live = _requireLiveAuth(ref);
    final updated = await ref
        .read(hospitalApiClientProvider)
        .adminUpdatePosition(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          positionId: positionId,
          code: code,
          name: name,
          description: description,
          level: level,
          permissions: permissions,
          defaultVisibilityScope: defaultVisibilityScope,
          defaultVisibleDepartmentIds: defaultVisibleDepartmentIds,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return updated;
  }

  Future<void> deletePosition(String positionId) async {
    final live = _requireLiveAuth(ref);
    await ref
        .read(hospitalApiClientProvider)
        .adminDeletePosition(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          positionId: positionId,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
  }
}

final adminPositionsProvider =
    NotifierProvider<AdminPositionsController, List<HospitalPosition>>(
      AdminPositionsController.new,
    );

class AdminUsersController extends Notifier<List<AdminStaffEntry>> {
  @override
  List<AdminStaffEntry> build() {
    ref.watch(authControllerProvider.select((s) => s.isLiveServerMode));
    return const <AdminStaffEntry>[];
  }

  Future<ProvisionResult> provisionUser({
    required String employeeCode,
    required String fullName,
    required String title,
    required String departmentId,
    required String departmentName,
    required UserRole role,
    String? positionId,
    String positionName = '',
    VisibilityScope? visibilityScopeOverride,
    List<String>? visibleDepartmentIdsOverride,
    int? storageQuotaBytes,
  }) async {
    final live = _requireLiveAuth(ref);
    final res = await ref
        .read(hospitalApiClientProvider)
        .adminProvisionUser(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          employeeCode: employeeCode,
          fullName: fullName,
          title: title,
          departmentId: departmentId,
          role: role,
          positionId: positionId,
          visibilityScopeOverride: visibilityScopeOverride,
          visibleDepartmentIdsOverride: visibleDepartmentIdsOverride,
          storageQuotaBytes: storageQuotaBytes,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return res;
  }

  Future<void> updateUserStorageQuota({
    required String userId,
    required int storageQuotaBytes,
  }) async {
    final live = _requireLiveAuth(ref);
    final res = await ref
        .read(hospitalApiClientProvider)
        .adminUpdateUserStorageQuota(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          userId: userId,
          storageQuotaBytes: storageQuotaBytes,
        );
    if (!ref.mounted) return;
    state = [
      for (final u in state)
        if (u.id == userId)
          u.copyWith(
            storageQuotaBytes: res.storageQuotaBytes,
            storageUsedBytes: res.storageUsedBytes,
          )
        else
          u,
    ];
  }

  Future<void> updateUser({
    required String userId,
    required String fullName,
    required String title,
    required String departmentId,
    required String departmentName,
    required UserRole role,
    String? positionId,
    String positionName = '',
    VisibilityScope? visibilityScopeOverride,
    List<String>? visibleDepartmentIdsOverride,
    VisibilityScope effectiveScope = VisibilityScope.sameDepartment,
  }) async {
    final live = _requireLiveAuth(ref);
    final updated = await ref
        .read(hospitalApiClientProvider)
        .adminUpdateUser(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          userId: userId,
          fullName: fullName,
          title: title,
          departmentId: departmentId,
          role: role,
          positionId: positionId,
          visibilityScopeOverride: visibilityScopeOverride,
          visibleDepartmentIdsOverride: visibleDepartmentIdsOverride,
        );
    if (!ref.mounted) return;
    state = [
      for (final u in state)
        if (u.id == userId) updated else u,
    ];
  }

  Future<ProvisionResult> resetActivationCode(String userId) async {
    final live = _requireLiveAuth(ref);
    final res = await ref
        .read(hospitalApiClientProvider)
        .adminResetActivation(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          userId: userId,
        );
    if (ref.mounted) {
      await refreshFromServer();
    }
    return res;
  }

  Future<void> revokeSessions(String userId) async {
    final live = _requireLiveAuth(ref);
    await ref
        .read(hospitalApiClientProvider)
        .adminRevokeSessions(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          userId: userId,
        );
    if (!ref.mounted) return;
    state = [
      for (final u in state)
        if (u.id == userId)
          u.copyWith(activeDevices: 0, updatedAt: DateTime.now())
        else
          u,
    ];
  }

  Future<void> toggleSuspend(String userId) async {
    final live = _requireLiveAuth(ref);
    final target = state.where((u) => u.id == userId).firstOrNull;
    if (target == null) return;
    final nextStatus = target.status == AccountStatus.suspended
        ? AccountStatus.active
        : AccountStatus.suspended;

    await ref
        .read(hospitalApiClientProvider)
        .adminUpdateUserStatus(
          baseUrl: live.baseUrl,
          accessToken: live.accessToken,
          userId: userId,
          status: nextStatus,
        );
    if (!ref.mounted) return;
    state = [
      for (final u in state)
        if (u.id == userId)
          u.copyWith(
            status: nextStatus,
            activeDevices: nextStatus == AccountStatus.suspended
                ? 0
                : u.activeDevices,
            updatedAt: DateTime.now(),
          )
        else
          u,
    ];
  }

  Future<void> refreshFromServer() async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (!auth.isLiveServerMode || token == null || token.isEmpty) {
      state = const <AdminStaffEntry>[];
      return;
    }
    final prefs = ref.read(appPreferencesProvider);
    final users = await ref
        .read(hospitalApiClientProvider)
        .adminListUsers(
          baseUrl: prefs.lanServerUrl,
          accessToken: token,
        );
    if (ref.mounted) {
      state = users;
    }
  }
}

final adminUsersProvider =
    NotifierProvider<AdminUsersController, List<AdminStaffEntry>>(
      AdminUsersController.new,
    );

final class AuditLogsState {
  const AuditLogsState({
    this.entries = const <AuditLogEntry>[],
    this.total = 0,
    this.hasMore = false,
    this.isLoading = false,
    this.isVerifying = false,
    this.isExporting = false,
    this.errorMessage,
    this.filter = const AuditLogFilter(),
    this.summary = const AuditLogSummary(),
    this.verifyResult,
  });

  final List<AuditLogEntry> entries;
  final int total;
  final bool hasMore;
  final bool isLoading;
  final bool isVerifying;
  final bool isExporting;
  final String? errorMessage;
  final AuditLogFilter filter;
  final AuditLogSummary summary;
  final AuditChainVerifyResult? verifyResult;

  AuditLogsState copyWith({
    List<AuditLogEntry>? entries,
    int? total,
    bool? hasMore,
    bool? isLoading,
    bool? isVerifying,
    bool? isExporting,
    String? errorMessage,
    bool clearError = false,
    AuditLogFilter? filter,
    AuditLogSummary? summary,
    AuditChainVerifyResult? verifyResult,
    bool clearVerify = false,
  }) {
    return AuditLogsState(
      entries: entries ?? this.entries,
      total: total ?? this.total,
      hasMore: hasMore ?? this.hasMore,
      isLoading: isLoading ?? this.isLoading,
      isVerifying: isVerifying ?? this.isVerifying,
      isExporting: isExporting ?? this.isExporting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      filter: filter ?? this.filter,
      summary: summary ?? this.summary,
      verifyResult: clearVerify ? null : (verifyResult ?? this.verifyResult),
    );
  }
}

class AuditLogsController extends Notifier<AuditLogsState> {
  static const int _pageSize = 50;

  @override
  AuditLogsState build() {
    ref.watch(authControllerProvider.select((s) => s.isLiveServerMode));
    return const AuditLogsState();
  }

  Future<void> applyFilter(AuditLogFilter filter) async {
    state = state.copyWith(filter: filter);
    await refreshFromServer(filterOverride: filter);
  }

  Future<void> resetFilters() async {
    const empty = AuditLogFilter();
    state = state.copyWith(filter: empty);
    await refreshFromServer(filterOverride: empty);
  }

  Future<void> refreshFromServer({AuditLogFilter? filterOverride}) async {
    final activeFilter = filterOverride ?? state.filter;
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (!auth.isLiveServerMode || token == null || token.isEmpty) {
      state = AuditLogsState(
        filter: activeFilter,
        errorMessage:
            'Chưa kết nối máy chủ LAN. Vui lòng đăng nhập trực tuyến để xem nhật ký kiểm toán.',
      );
      return;
    }

    state = state.copyWith(
      isLoading: true,
      clearError: true,
      filter: activeFilter,
    );
    try {
      final prefs = ref.read(appPreferencesProvider);
      final page = await ref
          .read(hospitalApiClientProvider)
          .adminSearchAuditLogs(
            baseUrl: prefs.lanServerUrl,
            accessToken: token,
            filter: activeFilter,
            limit: _pageSize,
            offset: 0,
          );
      if (!ref.mounted) return;
      state = state.copyWith(
        entries: page.items,
        total: page.total,
        hasMore: page.hasMore,
        summary: page.summary,
        isLoading: false,
        clearError: true,
      );
    } catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải nhật ký kiểm toán: $err',
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || !state.hasMore) return;
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (!auth.isLiveServerMode || token == null || token.isEmpty) return;

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final page = await ref
          .read(hospitalApiClientProvider)
          .adminSearchAuditLogs(
            baseUrl: prefs.lanServerUrl,
            accessToken: token,
            filter: state.filter,
            limit: _pageSize,
            offset: state.entries.length,
          );
      if (!ref.mounted) return;
      state = state.copyWith(
        entries: [...state.entries, ...page.items],
        total: page.total,
        hasMore: page.hasMore,
        summary: page.summary,
        isLoading: false,
      );
    } catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải thêm nhật ký: $err',
      );
    }
  }

  Future<AuditChainVerifyResult> verifyIntegrity() async {
    final live = _requireLiveAuth(ref);
    state = state.copyWith(isVerifying: true, clearError: true);
    try {
      final res = await ref
          .read(hospitalApiClientProvider)
          .adminVerifyAuditChain(
            baseUrl: live.baseUrl,
            accessToken: live.accessToken,
          );
      if (!ref.mounted) return res;
      state = state.copyWith(isVerifying: false, verifyResult: res);
      await refreshFromServer();
      return res;
    } catch (err) {
      if (!ref.mounted) rethrow;
      state = state.copyWith(
        isVerifying: false,
        errorMessage: 'Không thể kiểm tra toàn vẹn: $err',
      );
      rethrow;
    }
  }

  Future<String> exportLogs({required String format}) async {
    final live = _requireLiveAuth(ref);
    state = state.copyWith(isExporting: true, clearError: true);
    try {
      final data = await ref
          .read(hospitalApiClientProvider)
          .adminExportAuditLogs(
            baseUrl: live.baseUrl,
            accessToken: live.accessToken,
            filter: state.filter,
            format: format,
          );
      if (ref.mounted) {
        state = state.copyWith(isExporting: false);
        await refreshFromServer();
      }
      return data;
    } catch (err) {
      if (ref.mounted) {
        state = state.copyWith(
          isExporting: false,
          errorMessage: 'Không thể xuất nhật ký kiểm toán: $err',
        );
      }
      rethrow;
    }
  }
}

final auditLogsProvider =
    NotifierProvider<AuditLogsController, AuditLogsState>(
      AuditLogsController.new,
    );
