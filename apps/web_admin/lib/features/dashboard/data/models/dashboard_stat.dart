class DashboardStat {
  final int totalDevices;
  final int onlineDevices;
  final int totalUsers;
  final int activeSessions;
  final int todayAudits;
  final int todaySessions;
  final int totalWol;
  final int todayWol;
  final double wolSuccessRate;
  final int onlineRelays;

  const DashboardStat({
    required this.totalDevices,
    required this.onlineDevices,
    required this.totalUsers,
    required this.activeSessions,
    required this.todayAudits,
    this.todaySessions = 0,
    this.totalWol = 0,
    this.todayWol = 0,
    this.wolSuccessRate = 0.0,
    this.onlineRelays = 0,
  });

  factory DashboardStat.fromJson(Map<String, dynamic> json) {
    return DashboardStat(
      totalDevices: json['deviceCount'] as int? ??
          json['totalDevices'] as int? ??
          json['devices'] as int? ??
          0,
      onlineDevices: json['onlineCount'] as int? ??
          json['onlineDevices'] as int? ??
          json['online'] as int? ??
          0,
      totalUsers: json['userCount'] as int? ??
          json['totalUsers'] as int? ??
          json['users'] as int? ??
          0,
      activeSessions:
          json['activeSessions'] as int? ?? json['sessions'] as int? ?? 0,
      todayAudits: json['todayAudits'] as int? ??
          json['todaySessions'] as int? ??
          json['visitsCount'] as int? ??
          0,
      todaySessions: json['todaySessions'] as int? ??
          json['todayAudits'] as int? ??
          json['visitsCount'] as int? ??
          0,
      totalWol: json['totalWol'] as int? ?? json['totalWolCount'] as int? ?? 0,
      todayWol: json['todayWol'] as int? ?? json['todayWolCount'] as int? ?? 0,
      wolSuccessRate: (json['wolSuccessRate'] is num)
          ? (json['wolSuccessRate'] as num).toDouble()
          : 0.0,
      onlineRelays: json['onlineRelays'] as int? ?? 0,
    );
  }
}

class LineChartData {
  final List<String> xAxis;
  final List<int> sessions;
  final List<int> fileTransfers;
  final int totalSessions7d;
  final int totalFileTransfers7d;
  final int totalDurationMin;
  final int avgDurationSec;

  // Backward compatibility getters
  List<int> get users => sessions;
  List<int> get peers => fileTransfers;

  const LineChartData({
    required this.xAxis,
    required this.sessions,
    required this.fileTransfers,
    this.totalSessions7d = 0,
    this.totalFileTransfers7d = 0,
    this.totalDurationMin = 0,
    this.avgDurationSec = 0,
  });

  factory LineChartData.fromJson(Map<String, dynamic> json) {
    final xList = (json['xAxis'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final sessList = (json['sessions'] as List<dynamic>? ??
            json['users'] as List<dynamic>?)
        ?.map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
        .toList() ??
        [];

    final fileList = (json['fileTransfers'] as List<dynamic>? ??
            json['peer'] as List<dynamic>? ??
            json['peers'] as List<dynamic>?)
        ?.map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
        .toList() ??
        [];

    return LineChartData(
      xAxis: xList,
      sessions: sessList,
      fileTransfers: fileList,
      totalSessions7d: json['totalSessions7d'] as int? ??
          sessList.fold(0, (sum, val) => sum + val),
      totalFileTransfers7d: json['totalFileTransfers7d'] as int? ??
          fileList.fold(0, (sum, val) => sum + val),
      totalDurationMin: json['totalDurationMin'] as int? ?? 0,
      avgDurationSec: json['avgDurationSec'] as int? ?? 0,
    );
  }
}

class WolQuickLogItem {
  final int id;
  final String deviceCode;
  final String hostname;
  final String relayHostname;
  final String method;
  final String status;
  final String bootStatus;
  final String createdAt;
  final String detail;

  const WolQuickLogItem({
    required this.id,
    required this.deviceCode,
    required this.hostname,
    required this.relayHostname,
    required this.method,
    required this.status,
    required this.bootStatus,
    required this.createdAt,
    required this.detail,
  });

  factory WolQuickLogItem.fromJson(Map<String, dynamic> json) {
    return WolQuickLogItem(
      id: json['id'] is int ? json['id'] as int : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      deviceCode: json['device_code']?.toString() ?? '',
      hostname: json['hostname']?.toString() ?? '',
      relayHostname: json['relay_hostname']?.toString() ?? '',
      method: json['method']?.toString() ?? 'direct',
      status: json['status']?.toString() ?? '',
      bootStatus: json['boot_status']?.toString() ?? '',
      createdAt: json['created_at']?.toString() ?? '',
      detail: json['detail']?.toString() ?? '',
    );
  }
}

class WolDashboardStat {
  final int totalRequests;
  final int todayRequests;
  final int successCount;
  final int failedCount;
  final int pendingCount;
  final double successRate;
  final int activeRelays;
  final int coveredSubnets;
  final List<WolQuickLogItem> recentLogs;

  const WolDashboardStat({
    required this.totalRequests,
    required this.todayRequests,
    required this.successCount,
    required this.failedCount,
    required this.pendingCount,
    required this.successRate,
    required this.activeRelays,
    required this.coveredSubnets,
    required this.recentLogs,
  });

  factory WolDashboardStat.fromJson(Map<String, dynamic> json) {
    final rawLogs = json['recentLogs'] as List<dynamic>? ?? [];
    final logs = rawLogs
        .map((e) => WolQuickLogItem.fromJson(e as Map<String, dynamic>))
        .toList();

    return WolDashboardStat(
      totalRequests: json['totalRequests'] as int? ?? 0,
      todayRequests: json['todayRequests'] as int? ?? 0,
      successCount: json['successCount'] as int? ?? 0,
      failedCount: json['failedCount'] as int? ?? 0,
      pendingCount: json['pendingCount'] as int? ?? 0,
      successRate: (json['successRate'] is num)
          ? (json['successRate'] as num).toDouble()
          : 0.0,
      activeRelays: json['activeRelays'] as int? ?? 0,
      coveredSubnets: json['coveredSubnets'] as int? ?? 0,
      recentLogs: logs,
    );
  }
}

class RecentSessionItem {
  final int id;
  final String fromId;
  final String fromName;
  final String toId;
  final String toName;
  final String ip;
  final int type;
  final String createdAt;
  final String closedAt;
  final int durationSec;
  final String status;

  const RecentSessionItem({
    required this.id,
    required this.fromId,
    required this.fromName,
    required this.toId,
    required this.toName,
    required this.ip,
    required this.type,
    required this.createdAt,
    required this.closedAt,
    required this.durationSec,
    required this.status,
  });

  String get durationFormatted {
    if (durationSec <= 0) {
      return status == 'active' ? 'Đang kết nối...' : '< 1 phút';
    }
    final mins = durationSec ~/ 60;
    final secs = durationSec % 60;
    if (mins == 0) return '$secs giây';
    if (mins < 60) return '$mins phút $secs s';
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    return '$hrs h $remMins p';
  }

  factory RecentSessionItem.fromJson(Map<String, dynamic> json) {
    return RecentSessionItem(
      id: json['id'] is int ? json['id'] as int : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      fromId: json['from_id']?.toString() ?? '',
      fromName: json['from_name']?.toString() ?? '',
      toId: json['to_id']?.toString() ?? '',
      toName: json['to_name']?.toString() ?? '',
      ip: json['ip']?.toString() ?? '',
      type: json['type'] as int? ?? 0,
      createdAt: json['created_at']?.toString() ?? '',
      closedAt: json['closed_at']?.toString() ?? '',
      durationSec: json['duration_sec'] as int? ?? 0,
      status: json['status']?.toString() ?? 'active',
    );
  }
}

class PieChartItem {
  final String name;
  final int value;

  const PieChartItem({
    required this.name,
    required this.value,
  });

  factory PieChartItem.fromJson(Map<String, dynamic> json) {
    return PieChartItem(
      name: json['name']?.toString() ?? 'unknown',
      value: json['value'] as int? ??
          int.tryParse(json['value']?.toString() ?? '0') ??
          0,
    );
  }
}

class ConnectivityTarget {
  final String status;
  final String message;
  final String target;
  final int durationMs;

  const ConnectivityTarget({
    required this.status,
    required this.message,
    required this.target,
    required this.durationMs,
  });

  bool get isOk => status == 'ok';

  factory ConnectivityTarget.fromJson(Map<String, dynamic> json) {
    return ConnectivityTarget(
      status: json['status']?.toString() ?? 'unknown',
      message: json['message']?.toString() ?? '',
      target: json['target']?.toString() ?? '',
      durationMs: json['durationMs'] as int? ?? 0,
    );
  }
}

class ServerConnectivity {
  final ConnectivityTarget idServer;
  final ConnectivityTarget relayServer;
  final ConnectivityTarget apiServer;
  final ConnectivityTarget key;

  const ServerConnectivity({
    required this.idServer,
    required this.relayServer,
    required this.apiServer,
    required this.key,
  });

  factory ServerConnectivity.fromJson(Map<String, dynamic> json) {
    return ServerConnectivity(
      idServer: ConnectivityTarget.fromJson(
          (json['idServer'] as Map<String, dynamic>?) ?? {}),
      relayServer: ConnectivityTarget.fromJson(
          (json['relayServer'] as Map<String, dynamic>?) ?? {}),
      apiServer: ConnectivityTarget.fromJson(
          (json['apiServer'] as Map<String, dynamic>?) ?? {}),
      key: ConnectivityTarget.fromJson(
          (json['key'] as Map<String, dynamic>?) ?? {}),
    );
  }
}
