class SupportTicketModel {
  final int id;
  final String deviceId;
  final String hostname;
  final String username;
  final String ipAddress;
  final String os;
  final String category;
  final String priority;
  final String description;
  final String contactName;
  final String contactPhone;
  final String logs;
  final String status;
  final String assignedAdmin;
  final DateTime? assignedAt;
  final String? sessionId;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int durationSeconds;
  final String resolutionNote;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SupportTicketModel({
    required this.id,
    required this.deviceId,
    required this.hostname,
    this.username = '',
    this.ipAddress = '',
    this.os = '',
    required this.category,
    this.priority = 'normal',
    required this.description,
    this.contactName = '',
    this.contactPhone = '',
    this.logs = '',
    this.status = 'open',
    this.assignedAdmin = '',
    this.assignedAt,
    this.sessionId,
    this.startedAt,
    this.endedAt,
    this.durationSeconds = 0,
    this.resolutionNote = '',
    required this.createdAt,
    required this.updatedAt,
  });

  factory SupportTicketModel.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic v) {
      if (v == null) return DateTime.now();
      if (v is DateTime) return v;
      return DateTime.tryParse(v.toString()) ?? DateTime.now();
    }

    DateTime? parseNullableDate(dynamic v) {
      if (v == null) return null;
      if (v is DateTime) return v;
      return DateTime.tryParse(v.toString());
    }

    return SupportTicketModel(
      id: json['id'] as int? ?? 0,
      deviceId: json['device_id']?.toString() ?? '',
      hostname: json['hostname']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      ipAddress: json['ip_address']?.toString() ?? '',
      os: json['os']?.toString() ?? '',
      category: json['category']?.toString() ?? 'hardware_other',
      priority: json['priority']?.toString() ?? 'normal',
      description: json['description']?.toString() ?? '',
      contactName: json['contact_name']?.toString() ?? '',
      contactPhone: json['contact_phone']?.toString() ?? '',
      logs: json['logs']?.toString() ?? '',
      status: json['status']?.toString() ?? 'open',
      assignedAdmin: json['assigned_admin']?.toString() ?? '',
      assignedAt: parseNullableDate(json['assigned_at']),
      sessionId: json['session_id']?.toString(),
      startedAt: parseNullableDate(json['started_at']),
      endedAt: parseNullableDate(json['ended_at']),
      durationSeconds: json['duration_seconds'] as int? ?? 0,
      resolutionNote: json['resolution_note']?.toString() ?? '',
      createdAt: parseDate(json['created_at']),
      updatedAt: parseDate(json['updated_at']),
    );
  }

  bool get isOpen => status == 'open';
  bool get isInProgress => status == 'in_progress' || status == 'assigned';
  bool get isResolved => status == 'resolved';
  bool get isClosed => status == 'closed';
  bool get isUrgent => priority == 'urgent';

  String get categoryLabel => supportCategoryLabel(category);

  String get durationFormatted {
    if (durationSeconds <= 0) return '-';
    if (durationSeconds < 60) return '${durationSeconds}s';
    final m = durationSeconds ~/ 60;
    final s = durationSeconds % 60;
    return '${m}m ${s}s';
  }
}

String supportCategoryLabel(String category) => switch (category) {
      'his_lis' => 'Phần mềm Bệnh viện (HIS / LIS / PACS)',
      'printer' => 'Lỗi Máy In / Không in được phiếu',
      'network' => 'Mất mạng / Không kết nối được Internet',
      'slow_pc' => 'Máy tính bị chậm / Treo máy',
      'software_install' => 'Cần cài đặt phần mềm mới',
      'hardware_other' || '' => 'Sự cố phần cứng / Khác',
      _ => category,
    };
