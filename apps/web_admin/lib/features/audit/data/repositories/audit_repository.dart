import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
import '../models/audit_model.dart';
import '../models/file_transfer_model.dart';
import '../models/wol_log_model.dart';

class AuditRepository {
  final DioClient _client;

  AuditRepository(this._client);

  /// Lấy danh sách nhật ký kết nối điều khiển
  Future<PaginatedRecords<AuditModel>> getAudits({
    int current = 1,
    int size = 10,
    String? connId,
    String? type,
    String? deviceCode,
    String? ip,
    String? sessionId,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (connId != null && connId.isNotEmpty) params['conn_id'] = connId;
    if (type != null && type.isNotEmpty) params['type'] = type;
    if (deviceCode != null && deviceCode.isNotEmpty) {
      params['device_code'] = deviceCode;
    }
    if (ip != null && ip.isNotEmpty) params['ip'] = ip;
    if (sessionId != null && sessionId.isNotEmpty) {
      params['session_id'] = sessionId;
    }
    if (createdAtStart != null && createdAtStart.isNotEmpty) {
      params['created_at[0]'] = createdAtStart;
    }
    if (createdAtEnd != null && createdAtEnd.isNotEmpty) {
      params['created_at[1]'] = createdAtEnd;
    }

    final response = await _client.dio.get(
      '/admin/audit/list',
      queryParameters: params,
    );
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<AuditModel>.fromJson(
      innerData,
      (json) => AuditModel.fromJson(json as Map<String, dynamic>),
    );
  }

  /// Lấy danh sách nhật ký truyền gửi tệp tin
  Future<PaginatedRecords<FileTransferModel>> getFileTransfers({
    int current = 1,
    int size = 10,
    String? deviceCode,
    String? peerId,
    String? type,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (deviceCode != null && deviceCode.isNotEmpty) {
      params['device_code'] = deviceCode;
    }
    if (peerId != null && peerId.isNotEmpty) params['peer_id'] = peerId;
    if (type != null && type.isNotEmpty) params['type'] = type;
    if (createdAtStart != null && createdAtStart.isNotEmpty) {
      params['created_at[0]'] = createdAtStart;
    }
    if (createdAtEnd != null && createdAtEnd.isNotEmpty) {
      params['created_at[1]'] = createdAtEnd;
    }

    final response = await _client.dio.get(
      '/admin/audit/file-transfer-list',
      queryParameters: params,
    );
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<FileTransferModel>.fromJson(
      innerData,
      (json) => FileTransferModel.fromJson(json as Map<String, dynamic>),
    );
  }

  /// Lấy danh sách nhật ký Bật nguồn (WOL) 4 giai đoạn
  Future<PaginatedRecords<WolLogModel>> getWolLogs({
    int current = 1,
    int size = 15,
    String? keyword,
    String? deviceCode,
    String? senderId,
    String? operator,
    String? status,
    String? bootStatus,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    if (keyword != null && keyword.isNotEmpty) params['keyword'] = keyword;
    if (deviceCode != null && deviceCode.isNotEmpty) {
      params['device_code'] = deviceCode;
    }
    if (senderId != null && senderId.isNotEmpty) params['sender_id'] = senderId;
    if (operator != null && operator.isNotEmpty) params['operator'] = operator;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (bootStatus != null && bootStatus.isNotEmpty) {
      params['boot_status'] = bootStatus;
    }
    if (createdAtStart != null && createdAtStart.isNotEmpty) {
      params['created_at[0]'] = createdAtStart;
    }
    if (createdAtEnd != null && createdAtEnd.isNotEmpty) {
      params['created_at[1]'] = createdAtEnd;
    }

    final response = await _client.dio.get(
      '/admin/devices/wol/logs',
      queryParameters: params,
    );
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;
    return PaginatedRecords<WolLogModel>.fromJson(
      innerData,
      (json) => WolLogModel.fromJson(json as Map<String, dynamic>),
    );
  }
}
