class DeviceGroupModel {
  final String guid;
  final String name;
  final String note;
  final int deviceCount;
  final String createdAt;

  const DeviceGroupModel({
    required this.guid,
    required this.name,
    required this.note,
    required this.deviceCount,
    required this.createdAt,
  });

  factory DeviceGroupModel.fromJson(Map<String, dynamic> json) {
    final count = (json['device_count'] as num?)?.toInt() ??
        (json['devices_count'] as num?)?.toInt() ??
        (json['deviceCount'] as num?)?.toInt() ??
        int.tryParse(json['device_count']?.toString() ?? '') ??
        int.tryParse(json['devices_count']?.toString() ?? '') ??
        int.tryParse(json['deviceCount']?.toString() ?? '') ??
        0;

    return DeviceGroupModel(
      guid: json['guid']?.toString() ?? json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      deviceCount: count,
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}
