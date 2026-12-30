import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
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
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<UserModel>.fromJson(
      innerData,
      (json) => UserModel.fromJson(json as Map<String, dynamic>),
    );
  }

  Future<bool> addUser(Map<String, dynamic> body) async {
    final response = await _client.dio.post('/admin/users/add', data: body);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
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
}
