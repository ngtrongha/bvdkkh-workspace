import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';
import 'job_model.dart';
import 'package_model.dart';

class JobDetailModel {
  final JobModel job;
  final PackageModel? package;
  final int totalCount;
  final int successCount;
  final int failedCount;
  final int runningCount;
  final int pendingCount;
  final int cancelledCount;
  final List<JobTargetDetailModel> targets;

  const JobDetailModel({
    required this.job,
    this.package,
    required this.totalCount,
    required this.successCount,
    required this.failedCount,
    required this.runningCount,
    this.pendingCount = 0,
    this.cancelledCount = 0,
    required this.targets,
  });

  factory JobDetailModel.fromJson(Map<String, dynamic> json) {
    final jobMap = (json['job'] as Map<String, dynamic>?) ?? json;
    final pkgMap = json['package'] as Map<String, dynamic>?;

    final targetsList = (json['targets'] as List<dynamic>? ??
            json['items'] as List<dynamic>? ??
            [])
        .map((e) => JobTargetDetailModel.fromJson(e as Map<String, dynamic>))
        .toList();

    final total = json['total_count'] as int? ??
        json['total_devices'] as int? ??
        targetsList.length;
    final success = json['success_count'] as int? ??
        targetsList.where((t) => t.isSuccess).length;
    final failed = json['failed_count'] as int? ??
        targetsList.where((t) => t.isFailed).length;
    final running = json['running_count'] as int? ??
        targetsList.where((t) => t.isRunning).length;
    final cancelled = json['cancelled_count'] as int? ??
        targetsList.where((t) => t.isCancelled).length;
    final pending = json['pending_count'] as int? ??
        (total - success - failed - running - cancelled).clamp(0, total);

    return JobDetailModel(
      job: JobModel.fromJson(jobMap),
      package: pkgMap != null ? PackageModel.fromJson(pkgMap) : null,
      totalCount: total,
      successCount: success,
      failedCount: failed,
      runningCount: running,
      pendingCount: pending,
      cancelledCount: cancelled,
      targets: targetsList,
    );
  }
}

class JobTargetDetailModel {
  final int id;
  final int jobId;
  final String deviceId;
  final String hostname;
  final String username;
  final String os;
  final String status;
  final int? exitCode;
  final int durationSeconds;
  final String log;
  final String message;
  final String duration;
  final String startedAt;
  final String finishedAt;
  final bool isOnline;

  const JobTargetDetailModel({
    required this.id,
    required this.jobId,
    required this.deviceId,
    required this.hostname,
    required this.username,
    required this.os,
    required this.status,
    this.exitCode,
    this.durationSeconds = 0,
    this.log = '',
    this.message = '',
    this.duration = '',
    this.startedAt = '',
    this.finishedAt = '',
    this.isOnline = false,
  });

  factory JobTargetDetailModel.fromJson(Map<String, dynamic> json) {
    final durSec = json['duration_seconds'] as int? ?? 0;
    String formatDuration(int sec) {
      if (sec <= 0) return '—';
      if (sec < 60) return '${sec}s';
      final m = sec ~/ 60;
      final s = sec % 60;
      return '${m}m ${s}s';
    }

    final durStr = json['duration']?.toString() ?? formatDuration(durSec);

    return JobTargetDetailModel(
      id: json['id'] as int? ?? 0,
      jobId: json['job_id'] as int? ?? 0,
      deviceId: json['device_id']?.toString() ?? '',
      hostname: json['hostname']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      os: json['os']?.toString() ?? '',
      status: json['status']?.toString() ?? 'pending',
      exitCode: json['exit_code'] as int?,
      durationSeconds: durSec,
      log: json['log']?.toString() ?? json['output']?.toString() ?? '',
      message: json['message']?.toString() ?? '',
      duration: durStr,
      startedAt: json['started_at']?.toString() ?? '',
      finishedAt: json['finished_at']?.toString() ??
          json['completed_at']?.toString() ??
          '',
      isOnline: json['is_online'] as bool? ?? false,
    );
  }

  bool get isSuccess => status == 'success' || status == 'completed';
  bool get isRunning => status == 'running' || status == 'in_progress';
  bool get isFailed => status == 'failed' || status == 'error';
  bool get isPending => status == 'pending' || status == 'queued';
  bool get isCancelled => status == 'cancelled';

  String get displayOs {
    if (os.isEmpty) return 'Windows';
    final lower = os.toLowerCase();
    if (lower.contains('win')) return 'Windows';
    if (lower.contains('mac') || lower.contains('darwin')) return 'macOS';
    if (lower.contains('linux')) return 'Linux';
    if (lower.contains('android')) return 'Android';
    return os;
  }

  String get statusLabel {
    switch (status) {
      case 'success':
      case 'completed':
        return 'Thành công';
      case 'running':
      case 'in_progress':
        return 'Đang cài đặt';
      case 'failed':
      case 'error':
        return 'Thất bại';
      case 'cancelled':
        return 'Đã hủy';
      case 'pending':
      case 'queued':
      default:
        return 'Chờ xử lý';
    }
  }

  Color statusColor(BuildContext context) {
    if (isSuccess) return AppColors.success;
    if (isRunning) return Theme.of(context).colorScheme.primary;
    if (isFailed) return AppColors.danger;
    if (isCancelled) return AppColors.darkTextMuted;
    return AppColors.warning;
  }
}
