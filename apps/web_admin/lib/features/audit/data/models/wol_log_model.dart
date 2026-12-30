class WolLogModel {
  final int id;
  final String senderId;
  final String senderHostname;
  final String senderIp;
  final String deviceCode;
  final String targetHostname;
  final String macs;
  final String subnet;
  final String relayDeviceId;
  final String relayIp;
  final String method;
  final int sentCount;
  final String status;
  final String jobStatus;
  final String detail;
  final int bootDurationSec;
  final String wokenAt;
  final String createdAt;

  const WolLogModel({
    required this.id,
    this.senderId = '',
    this.senderHostname = '',
    this.senderIp = '',
    this.deviceCode = '',
    this.targetHostname = '',
    this.macs = '',
    this.subnet = '',
    this.relayDeviceId = '',
    this.relayIp = '',
    this.method = 'broadcast',
    this.sentCount = 0,
    this.status = 'sent',
    this.jobStatus = 'success',
    this.detail = '',
    this.bootDurationSec = 0,
    this.wokenAt = '',
    this.createdAt = '',
  });

  factory WolLogModel.fromJson(Map<String, dynamic> json) {
    return WolLogModel(
      id: json['id'] as int? ?? 0,
      senderId: json['sender_id']?.toString() ?? '',
      senderHostname: json['sender_hostname']?.toString() ?? '',
      senderIp: json['sender_ip']?.toString() ?? '',
      deviceCode: json['device_code']?.toString() ?? '',
      targetHostname: json['target_hostname']?.toString() ?? '',
      macs: json['macs']?.toString() ?? json['mac']?.toString() ?? '',
      subnet: json['subnet']?.toString() ?? '',
      relayDeviceId: json['relay_device_id']?.toString() ?? '',
      relayIp: json['relay_ip']?.toString() ?? '',
      method: json['method']?.toString() ?? 'broadcast',
      sentCount: json['sent_count'] as int? ?? 0,
      status: json['status']?.toString() ?? 'sent',
      jobStatus: json['job_status']?.toString() ?? '',
      detail: json['detail']?.toString() ?? '',
      bootDurationSec: json['boot_duration_sec'] as int? ?? 0,
      wokenAt: json['woken_at']?.toString() ?? '',
      createdAt: json['created_at']?.toString() ?? '',
    );
  }

  String get hostname =>
      targetHostname.isNotEmpty ? targetHostname : (senderHostname.isNotEmpty ? senderHostname : deviceCode);

  bool get isBootSuccess => status == 'woken' || status == 'success' || wokenAt.isNotEmpty;
  bool get isBootTimeout => status == 'timeout';
  bool get isBootFailed => status == 'failed';

  String get friendlyCaller =>
      senderHostname.isNotEmpty ? '$senderHostname ($senderId)' : (senderId.isNotEmpty ? senderId : 'Admin / Hệ thống');

  String get friendlyTarget =>
      targetHostname.isNotEmpty ? '$targetHostname ($deviceCode)' : (deviceCode.isNotEmpty ? deviceCode : 'Máy đích');

  String get friendlyRelay {
    if (relayDeviceId == 'SERVER_DIRECT' || relayDeviceId.isEmpty) {
      return 'Máy chủ phát trực tiếp (Server Direct)';
    }
    return relayDeviceId;
  }

  String get friendlyMethod {
    if (method.toLowerCase().contains('relay')) return 'Chuyển tiếp qua Agent nội mạng (Relay)';
    if (method.toLowerCase().contains('broadcast')) return 'Broadcast UDP subnet';
    return method;
  }

  String get friendlyBootStatusTitle {
    if (isBootSuccess) return 'Đã khởi động thành công';
    if (isBootTimeout) return 'Hết thời gian chờ';
    if (isBootFailed) return 'Khởi động thất bại';
    return 'Đang chờ máy đích online';
  }
}
