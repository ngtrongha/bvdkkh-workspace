import '../../../../core/network/dio_client.dart';
import '../models/device_group_model.dart';

class DeviceGroupRepository {
  final DioClient _client;

  DeviceGroupRepository(this._client);

  Future<List<DeviceGroupModel>> getGroups() async {
    final response = await _client.dio.get('/admin/device-groups/list');
    final data = response.data as Map<String, dynamic>;
    final list = (data['data'] as List<dynamic>?) ?? [];
    return list
        .map((e) => DeviceGroupModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<bool> createGroup(String name, String note) async {
    final response = await _client.dio
        .post('/admin/device-groups/add', data: {'name': name});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> editGroup(String guid, String name) async {
    final response = await _client.dio
        .post('/admin/device-groups/edit', data: {'guid': guid, 'name': name});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deleteGroup(String guid) async {
    final response = await _client.dio
        .post('/admin/device-groups/delete', data: {'guid': guid});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }
}
