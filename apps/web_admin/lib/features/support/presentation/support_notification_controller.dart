// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../data/models/support_ticket_model.dart';
import '../data/repositories/support_ticket_repository.dart';

class SupportNotificationController extends ChangeNotifier {
  SupportNotificationController(this.repository);
  final SupportTicketRepository repository;
  Timer? _timer;
  int _generation = 0;
  int? _cursor;
  bool _checking = false;
  String? _account;
  String? error;
  int openCount = 0;
  final List<SupportTicketModel> pending = [];
  void Function(List<SupportTicketModel>)? onTickets;

  void start(String account) {
    if (_account == account) return;
    stop();
    _account = account;
    poll();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => poll());
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _account = null;
    _checking = false;
    _cursor = null;
    pending.clear();
    openCount = 0;
    error = null;
  }

  Future<void> poll() async {
    if (_account == null || _checking) return;
    final generation = _generation;
    _checking = true;
    try {
      // Bound each turn so a large backlog cannot monopolize the UI.
      for (var page = 0; page < 10; page++) {
        final feed = await repository.getFeed(sinceId: _cursor);
        if (generation != _generation) return;
        final tickets = (feed['data'] as List)
            .map((e) => SupportTicketModel.fromJson(e as Map<String, dynamic>))
            .where((t) => _cursor != null && t.id > _cursor!)
            .toList();
        final next = feed['next_since_id'] as int;
        if (_cursor != null &&
            (next < _cursor! ||
                (feed['has_more'] == true && next <= _cursor!))) {
          throw const FormatException('Invalid support feed cursor');
        }
        _cursor = next;
        openCount = feed['open_count'] as int;
        error = null;
        pending.addAll(tickets);
        notifyListeners();
        if (tickets.isNotEmpty) onTickets?.call(tickets);
        if (feed['has_more'] != true) break;
      }
    } catch (e) {
      if (generation != _generation) return;
      final status = e is DioException ? e.response?.statusCode : null;
      error = [401, 403, 406].contains(status)
          ? 'Phiên hoặc quyền admin không còn hợp lệ. Vui lòng đăng nhập lại.'
          : 'Mất kết nối nhận thông báo. Đang tự động thử lại…';
      notifyListeners();
    } finally {
      if (generation == _generation) _checking = false;
    }
  }

  void dismiss() {
    if (pending.isNotEmpty) pending.removeAt(0);
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
