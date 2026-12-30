import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
import '../models/session_model.dart';

class SessionRepository {
  final DioClient _client;

  SessionRepository(this._client);

  Future<PaginatedRecords<SessionModel>> getSessions({
    int current = 1,
    int size = 10,
    String? username,
    String? deviceCode,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (username != null && username.isNotEmpty) params['username'] = username;
    if (deviceCode != null && deviceCode.isNotEmpty) {
      params['device_code'] = deviceCode;
    }

    final response =
        await _client.dio.get('/admin/sessions/list', queryParameters: params);
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<SessionModel>.fromJson(
      innerData,
      (json) => SessionModel.fromJson(json as Map<String, dynamic>),
    );
  }

  Future<bool> killSessions(List<int> ids) async {
    final response =
        await _client.dio.post('/admin/sessions/kill', data: {'ids': ids});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }
}
