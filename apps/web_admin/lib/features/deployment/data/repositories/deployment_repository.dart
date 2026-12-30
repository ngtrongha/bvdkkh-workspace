import 'dart:typed_data';
import 'package:dio/dio.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
import '../models/job_detail_model.dart';
import '../models/job_model.dart';
import '../models/package_model.dart';

class DeploymentRepository {
  final DioClient _client;

  DeploymentRepository(this._client);

  Future<PaginatedRecords<PackageModel>> getPackages({
    int current = 1,
    int size = 10,
    String? keyword,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (keyword != null && keyword.isNotEmpty) params['keyword'] = keyword;

    final response = await _client.dio
        .get('/admin/deployment/packages', queryParameters: params);
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<PackageModel>.fromJson(
      innerData,
      (json) => PackageModel.fromJson(json as Map<String, dynamic>),
    );
  }

  Future<bool> uploadPackage({
    required String name,
    required String version,
    required String os,
    required String architecture,
    String? installCommand,
    String? uninstallCommand,
    String? description,
    String? samplePath,
    Uint8List? fileBytes,
    String? fileName,
    String? filePath,
    String? scriptContent,
    String? scriptType,
  }) async {
    final formData = FormData();
    formData.fields.addAll([
      MapEntry('name', name),
      MapEntry('version', version),
      MapEntry('os', os),
      MapEntry('architecture', architecture),
      MapEntry('install_command', installCommand ?? ''),
      MapEntry('uninstall_command', uninstallCommand ?? ''),
      MapEntry('description', description ?? ''),
      MapEntry('sample_path', samplePath ?? ''),
      if (scriptContent != null && scriptContent.isNotEmpty)
        MapEntry('script_content', scriptContent),
      if (scriptType != null && scriptType.isNotEmpty)
        MapEntry('script_type', scriptType),
    ]);

    if (fileBytes != null && fileName != null && fileName.isNotEmpty) {
      formData.files.add(
        MapEntry(
          'file',
          MultipartFile.fromBytes(fileBytes, filename: fileName),
        ),
      );
    }

    final response =
        await _client.dio.post('/admin/deployment/packages', data: formData);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deletePackage(int id) async {
    final response = await _client.dio.delete('/admin/deployment/packages/$id');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<PaginatedRecords<JobModel>> getJobs({
    int current = 1,
    int size = 10,
    String? status,
    String? keyword,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (keyword != null && keyword.isNotEmpty) params['keyword'] = keyword;

    final response = await _client.dio
        .get('/admin/deployment/jobs', queryParameters: params);
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<JobModel>.fromJson(
      innerData,
      (json) => JobModel.fromJson(json as Map<String, dynamic>),
    );
  }

  Future<bool> createJob(Map<String, dynamic> body) async {
    final response =
        await _client.dio.post('/admin/deployment/jobs', data: body);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<JobDetailModel> getJobDetail(int id) async {
    final response = await _client.dio.get('/admin/deployment/jobs/$id');
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return JobDetailModel.fromJson(innerData);
  }

  Future<bool> cancelJob(int id) async {
    final response =
        await _client.dio.post('/admin/deployment/jobs/$id/cancel');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> retryJob(int id) async {
    final response = await _client.dio.post('/admin/deployment/jobs/$id/retry');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> retryDevice(int id, String deviceId) async {
    final response = await _client.dio.post(
      '/admin/deployment/jobs/$id/retry-device',
      data: {'device_id': deviceId},
    );
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deleteJob(int id) async {
    final response =
        await _client.dio.delete('/admin/deployment/jobs/$id');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> updatePackage(int id, Map<String, dynamic> data) async {
    final formData = FormData.fromMap(data);
    final response = await _client.dio
        .put('/admin/deployment/packages/$id', data: formData);
    final resData = response.data as Map<String, dynamic>;
    return resData['code'] == 200 || resData['code'] == 0;
  }
}
