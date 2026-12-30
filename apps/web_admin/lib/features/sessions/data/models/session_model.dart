import '../../../../core/utils/os_utils.dart';

class SessionModel {
  final int id;
  final int userId;
  final String username;
  final String deviceCode;
  final String deviceOs;
  final String deviceName;
  final String deviceType;
  final String expired;
  final String createdAt;

  const SessionModel({
    required this.id,
    this.userId = 0,
    required this.username,
    required this.deviceCode,
    this.deviceOs = '',
    this.deviceName = '',
    this.deviceType = '',
    required this.expired,
    required this.createdAt,
  });

  factory SessionModel.fromJson(Map<String, dynamic> json) {
    return SessionModel(
      id: json['id'] as int? ?? 0,
      userId: json['user_id'] as int? ?? 0,
      username: json['username']?.toString() ?? '',
      deviceCode: json['device_code']?.toString() ?? '',
      deviceOs: json['device_os']?.toString() ?? '',
      deviceName: json['device_name']?.toString() ?? '',
      deviceType: json['device_type']?.toString() ?? '',
      expired: json['expired']?.toString() ?? '',
      createdAt: json['created_at']?.toString() ?? '',
    );
  }

  String get displayOs => formatOs(deviceOs, fallback: 'Unknown');
}
