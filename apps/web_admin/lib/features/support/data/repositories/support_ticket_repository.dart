// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:dio/dio.dart';
import '../../../../core/network/dio_client.dart';
import '../models/support_ticket_model.dart';

class SupportTicketRepository {
  final DioClient _client;

  SupportTicketRepository(this._client);

  Future<Map<String, dynamic>> getTickets({
    int page = 1,
    int pageSize = 20,
    String? status,
    String? search,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'pageSize': pageSize,
    };
    if (status != null && status.isNotEmpty && status != 'all') {
      query['status'] = status;
    }
    if (search != null && search.isNotEmpty) {
      query['search'] = search;
    }

    final response = await _client.dio.get('/admin/support/tickets', queryParameters: query);
    final data = response.data as Map<String, dynamic>;
    final innerData = (data['data'] as Map<String, dynamic>?) ?? data;

    final rawList = (innerData['list'] as List<dynamic>? ??
            innerData['items'] as List<dynamic>? ??
            [])
        .map((e) => SupportTicketModel.fromJson(e as Map<String, dynamic>))
        .toList();

    return {
      'list': rawList,
      'total': innerData['total'] as int? ?? rawList.length,
      'open_count': innerData['open_count'] as int? ?? 0,
      'in_progress_count': innerData['in_progress_count'] as int? ?? 0,
    };
  }

  Future<Map<String, dynamic>> getFeed({int? sinceId}) async {
    final response = await _client.dio.get('/admin/support/tickets/feed',
        queryParameters: {if (sinceId != null) 'since_id': sinceId},
        options: Options(receiveTimeout: const Duration(seconds: 4)));
    final feed = response.data as Map<String, dynamic>;
    if (feed['code'] != 200 || feed['data'] is! List ||
        feed['next_since_id'] is! int || feed['open_count'] is! int) {
      throw const FormatException('Invalid support feed');
    }
    return feed;
  }

  Future<bool> claimTicket(int id) async {
    final response = await _client.dio.post('/admin/support/tickets/$id/claim');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> updateStatus(int id, String status, {String? resolutionNote}) async {
    final body = <String, dynamic>{'status': status};
    if (resolutionNote != null && resolutionNote.isNotEmpty) {
      body['resolution_note'] = resolutionNote;
    }
    final response = await _client.dio.post('/admin/support/tickets/$id/status', data: body);
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deleteTicket(int id) async {
    final response = await _client.dio.delete('/admin/support/tickets/$id');
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }
}
