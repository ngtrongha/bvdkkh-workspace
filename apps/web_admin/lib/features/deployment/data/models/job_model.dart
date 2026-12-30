class JobModel {
  final int id;
  final String jobUuid;
  final String name;
  final int packageId;
  final String packageName;
  final String targetType;
  final int targetCount;
  final int successCount;
  final int failedCount;
  final int runningCount;
  final int pendingCount;
  final String status;
  final int timeoutSeconds;
  final int retryCount;
  final String rebootPolicy;
  final String scheduledAt;
  final String createdAt;

  const JobModel({
    required this.id,
    required this.jobUuid,
    required this.name,
    required this.packageId,
    required this.packageName,
    required this.targetType,
    required this.targetCount,
    required this.successCount,
    required this.failedCount,
    required this.runningCount,
    this.pendingCount = 0,
    required this.status,
    this.timeoutSeconds = 3600,
    this.retryCount = 3,
    this.rebootPolicy = 'none',
    required this.scheduledAt,
    required this.createdAt,
  });

  factory JobModel.fromJson(Map<String, dynamic> json) {
    final targetCount =
        json['target_count'] as int? ?? json['total_devices'] as int? ?? 0;
    final successCount =
        json['success_count'] as int? ?? json['success_devices'] as int? ?? 0;
    final failedCount =
        json['failed_count'] as int? ?? json['failed_devices'] as int? ?? 0;
    final runningCount =
        json['running_count'] as int? ?? json['running_devices'] as int? ?? 0;
    final pendingCount = json['pending_count'] as int? ??
        json['pending_devices'] as int? ??
        (targetCount - successCount - failedCount - runningCount)
            .clamp(0, targetCount);

    return JobModel(
      id: json['id'] as int? ?? 0,
      jobUuid: json['job_uuid']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      packageId: json['package_id'] as int? ?? 0,
      packageName: json['package_name']?.toString() ?? '',
      targetType: json['target_type']?.toString() ?? 'all',
      targetCount: targetCount,
      successCount: successCount,
      failedCount: failedCount,
      runningCount: runningCount,
      pendingCount: pendingCount,
      status: json['status']?.toString() ?? 'pending',
      timeoutSeconds: json['timeout_seconds'] as int? ?? 3600,
      retryCount: json['retry_count'] as int? ?? 3,
      rebootPolicy: json['reboot_policy']?.toString() ?? 'none',
      scheduledAt: json['scheduled_at']?.toString() ?? '',
      createdAt: json['created_at']?.toString() ?? '',
    );
  }

  bool get isRunning => status == 'running';
  bool get isPending => status == 'pending';
  bool get isCompleted => status == 'completed';
  bool get isCancelled => status == 'cancelled';
  bool get hasErrors => failedCount > 0 || status == 'failed';

  /// Completion progress from 0.0 to 1.0 (success + failed) / target
  double get progressFraction {
    if (targetCount <= 0) return isCompleted ? 1.0 : 0.0;
    return ((successCount + failedCount) / targetCount).clamp(0.0, 1.0);
  }

  /// Percentage of success
  int get successPercent {
    if (targetCount <= 0) return isCompleted ? 100 : 0;
    return ((successCount / targetCount) * 100).round().clamp(0, 100);
  }
}
