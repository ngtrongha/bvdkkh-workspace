class PaginatedRecords<T> {
  final List<T> records;
  final int total;
  final int current;
  final int size;

  const PaginatedRecords({
    required this.records,
    required this.total,
    required this.current,
    required this.size,
  });

  factory PaginatedRecords.fromJson(
    Map<String, dynamic> json,
    T Function(Object? json) fromJsonT,
  ) {
    final rawList = json['records'] as List<dynamic>? ??
        json['data'] as List<dynamic>? ??
        [];
    return PaginatedRecords<T>(
      records: rawList.map((item) => fromJsonT(item)).toList(),
      total: json['total'] is int
          ? json['total'] as int
          : (json['totalCount'] as int? ?? rawList.length),
      current: json['current'] as int? ?? 1,
      size: json['size'] as int? ?? (rawList.isNotEmpty ? rawList.length : 10),
    );
  }
}
