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
        json['list'] as List<dynamic>? ??
        json['items'] as List<dynamic>? ??
        json['data'] as List<dynamic>? ??
        [];
    return PaginatedRecords<T>(
      records: rawList.map((item) => fromJsonT(item)).toList(),
      total: (json['total'] as num?)?.toInt() ??
          (json['totalCount'] as num?)?.toInt() ??
          rawList.length,
      current: (json['current'] as num?)?.toInt() ??
          (json['page'] as num?)?.toInt() ??
          1,
      size: (json['size'] as num?)?.toInt() ??
          (json['page_size'] as num?)?.toInt() ??
          (json['limit'] as num?)?.toInt() ??
          (rawList.isNotEmpty ? rawList.length : 10),
    );
  }

  /// Parses paginated responses across server envelope shapes:
  /// - `{"code": 200, "data": [...]}` (unpaginated list; sliced client-side)
  /// - `{"code": 200, "data": {"records"|"list"|"items"|"data": [...], ...}}`
  /// - bare `[...]` list
  factory PaginatedRecords.fromResponse(
    Object? responseData,
    T Function(Object? json) fromJsonT, {
    int current = 1,
    int size = 10,
  }) {
    PaginatedRecords<T> fromRawList(List<dynamic> rawList, int? totalOverride) {
      final safeCurrent = current < 1 ? 1 : current;
      final safeSize = size < 1 ? 10 : size;
      final start = (safeCurrent - 1) * safeSize;
      final slice = start < rawList.length
          ? rawList.sublist(
              start,
              start + safeSize < rawList.length
                  ? start + safeSize
                  : rawList.length,
            )
          : const <dynamic>[];
      return PaginatedRecords<T>(
        records: slice.map((item) => fromJsonT(item)).toList(),
        total: totalOverride ?? rawList.length,
        current: safeCurrent,
        size: safeSize,
      );
    }

    if (responseData is List<dynamic>) {
      return fromRawList(responseData, null);
    }
    if (responseData is Map<String, dynamic>) {
      final inner = responseData['data'];
      if (inner is List<dynamic>) {
        return fromRawList(inner, (responseData['total'] as num?)?.toInt());
      }
      if (inner is Map<String, dynamic>) {
        return PaginatedRecords<T>.fromJson(inner, fromJsonT);
      }
      return PaginatedRecords<T>.fromJson(responseData, fromJsonT);
    }
    throw FormatException(
      'Unexpected paginated response type: ${responseData.runtimeType}',
    );
  }
}
