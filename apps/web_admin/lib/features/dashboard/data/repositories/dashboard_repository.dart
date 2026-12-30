import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../models/dashboard_stat.dart';

class DashboardRepository {
  final DioClient _client;

  DashboardRepository(this._client);

  Future<DashboardStat> getStats() async {
    final response = await _client.dio.get('/admin/dashboard/stat');
    final apiResp = ApiResponse<DashboardStat>.fromJson(
      response.data as Map<String, dynamic>,
      (json) => DashboardStat.fromJson(json as Map<String, dynamic>),
    );
    return apiResp.data ??
        const DashboardStat(
          totalDevices: 0,
          onlineDevices: 0,
          totalUsers: 0,
          activeSessions: 0,
          todayAudits: 0,
        );
  }

  Future<LineChartData> getLineCharts() async {
    try {
      final response = await _client.dio.get('/admin/dashboard/line/charts');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      return LineChartData.fromJson(inner);
    } catch (_) {
      return const LineChartData(
        xAxis: [],
        sessions: [],
        fileTransfers: [],
      );
    }
  }

  Future<WolDashboardStat> getWolStats() async {
    try {
      final response = await _client.dio.get('/admin/dashboard/wol/stat');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      return WolDashboardStat.fromJson(inner);
    } catch (_) {
      return const WolDashboardStat(
        totalRequests: 0,
        todayRequests: 0,
        successCount: 0,
        failedCount: 0,
        pendingCount: 0,
        successRate: 0.0,
        activeRelays: 0,
        coveredSubnets: 0,
        recentLogs: [],
      );
    }
  }

  Future<List<RecentSessionItem>> getRecentSessions() async {
    try {
      final response =
          await _client.dio.get('/admin/dashboard/sessions/recent');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      final rawRecords = (inner['records'] as List<dynamic>?) ?? [];
      return rawRecords
          .map((e) => RecentSessionItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<PieChartItem>> getPieCharts() async {
    try {
      final response = await _client.dio.get('/admin/dashboard/pie/charts');
      final data = response.data as Map<String, dynamic>;
      final list = (data['data'] as List<dynamic>?) ?? [];
      return list
          .map((e) => PieChartItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<ServerConnectivity> getConnectivity() async {
    try {
      final response =
          await _client.dio.get('/admin/dashboard/server/connectivity');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      return ServerConnectivity.fromJson(inner);
    } catch (_) {
      return const ServerConnectivity(
        idServer: ConnectivityTarget(
            status: 'unknown', message: '', target: '', durationMs: 0),
        relayServer: ConnectivityTarget(
            status: 'unknown', message: '', target: '', durationMs: 0),
        apiServer: ConnectivityTarget(
            status: 'unknown', message: '', target: '', durationMs: 0),
        key: ConnectivityTarget(
            status: 'unknown', message: '', target: '', durationMs: 0),
      );
    }
  }
}

