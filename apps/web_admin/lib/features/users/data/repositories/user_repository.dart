import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
import '../models/org_rbac_models.dart';
import '../models/user_model.dart';

class UserRepository {
  final DioClient _client;

  UserRepository(this._client);

  Future<PaginatedRecords<UserModel>> getUsers({
    int current = 1,
    int size = 10,
    String? keyword,
    String? username,
    String? name,
    String? email,
    String? status,
    String? adminStatus,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (keyword != null && keyword.isNotEmpty) params['keyword'] = keyword;
    if (username != null && username.isNotEmpty) params['username'] = username;
    if (name != null && name.isNotEmpty) params['name'] = name;
    if (email != null && email.isNotEmpty) params['email'] = email;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (adminStatus != null && adminStatus.isNotEmpty) {
      params['admin_status'] = adminStatus;
    }

    final response =
        await _client.dio.get('/admin/users/list', queryParameters: params);
    return PaginatedRecords<UserModel>.fromResponse(
      response.data,
      (json) => UserModel.fromJson(json as Map<String, dynamic>),
      current: current,
      size: size,
    );
  }

  Future<bool> addUser(Map<String, dynamic> body) async {
    final response = await _client.dio.post('/admin/users/add', data: body);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<Map<String, dynamic>> addUserWithResult(
      Map<String, dynamic> body) async {
    final response = await _client.dio.post('/admin/users/add', data: body);
    final data = response.data as Map<String, dynamic>;
    return (data['data'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  }

  Future<bool> editUser(Map<String, dynamic> body) async {
    final response = await _client.dio.post('/admin/users/edit', data: body);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deleteUsers(List<int> ids) async {
    final response =
        await _client.dio.post('/admin/users/delete', data: {'ids': ids});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<Map<String, dynamic>> generateTotp(String username) async {
    final response = await _client.dio
        .post('/admin/users/totp', data: {'username': username});
    final data = response.data as Map<String, dynamic>;
    return (data['data'] as Map<String, dynamic>?) ?? {};
  }

  // --- Unified Message, Storage, Session, Org & RBAC APIs ---

  Future<void> updateStorageQuota(String userUuid, int quotaBytes) async {
    await _client.dio.put(
      '/api/v1/admin/users/$userUuid/storage-quota',
      data: {'storage_quota_bytes': quotaBytes},
    );
  }

  Future<ActivationCodeResult> resetActivationCode(String userUuid) async {
    final response = await _client.dio
        .post('/api/v1/admin/users/$userUuid/reset-activation');
    return ActivationCodeResult.fromJson(
      response.data as Map<String, dynamic>,
    );
  }

  Future<Map<String, dynamic>> revokeUserSessions(String userUuid) async {
    final response = await _client.dio
        .post('/api/v1/admin/users/$userUuid/revoke-sessions');
    return (response.data as Map<String, dynamic>?) ?? <String, dynamic>{};
  }

  Future<BulkImportResult> bulkImportUsers(
    List<Map<String, dynamic>> users,
  ) async {
    final response = await _client.dio.post(
      '/api/v1/admin/users/import',
      data: {'users': users},
    );
    return BulkImportResult.fromJson(response.data as Map<String, dynamic>);
  }

  Future<List<DepartmentModel>> getDepartments() async {
    final response = await _client.dio.get('/api/v1/admin/departments');
    final list = response.data as List<dynamic>? ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(DepartmentModel.fromJson)
        .toList();
  }

  Future<DepartmentModel> createDepartment(Map<String, dynamic> body) async {
    final response =
        await _client.dio.post('/api/v1/admin/departments', data: body);
    return DepartmentModel.fromJson(response.data as Map<String, dynamic>);
  }

  Future<DepartmentModel> updateDepartment(
    String id,
    Map<String, dynamic> body,
  ) async {
    final response =
        await _client.dio.put('/api/v1/admin/departments/$id', data: body);
    return DepartmentModel.fromJson(response.data as Map<String, dynamic>);
  }

  Future<void> deleteDepartment(String id) async {
    await _client.dio.delete('/api/v1/admin/departments/$id');
  }

  Future<List<PositionModel>> getPositions() async {
    final response = await _client.dio.get('/api/v1/admin/positions');
    final list = response.data as List<dynamic>? ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PositionModel.fromJson)
        .toList();
  }

  Future<PositionModel> createPosition(Map<String, dynamic> body) async {
    final response =
        await _client.dio.post('/api/v1/admin/positions', data: body);
    return PositionModel.fromJson(response.data as Map<String, dynamic>);
  }

  Future<PositionModel> updatePosition(
    String id,
    Map<String, dynamic> body,
  ) async {
    final response =
        await _client.dio.put('/api/v1/admin/positions/$id', data: body);
    return PositionModel.fromJson(response.data as Map<String, dynamic>);
  }

  Future<void> deletePosition(String id) async {
    await _client.dio.delete('/api/v1/admin/positions/$id');
  }
}
