// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/models/support_ticket_model.dart';
import '../data/repositories/support_ticket_repository.dart';

class SupportTicketManager extends ChangeNotifier {
  final SupportTicketRepository _repository;

  List<SupportTicketModel> _tickets = [];
  int _openCount = 0;
  int _inProgressCount = 0;
  int _total = 0;
  bool _isLoading = false;
  String _statusFilter = 'all';
  String _searchQuery = '';
  int _currentPage = 1;
  final int _pageSize = 20;
  Timer? _pollingTimer;
  bool _refreshing = false;
  bool _active = false;
  int _generation = 0;

  SupportTicketManager(this._repository);

  void start() {
    if (_active) return;
    _active = true;
    _startPolling();
  }

  void stop() {
    _active = false;
    _generation++;
    _refreshing = false;
    _pollingTimer?.cancel();
    _tickets = [];
    _openCount = 0;
    _total = 0;
    _inProgressCount = 0;
    _isLoading = false;
    _currentPage = 1;
    _statusFilter = 'all';
    _searchQuery = '';
  }

  void updateOpenCount(int count) {
    if (_openCount == count) return;
    _openCount = count;
    notifyListeners();
  }

  List<SupportTicketModel> get tickets => _tickets;
  int get openCount => _openCount;
  int get inProgressCount => _inProgressCount;
  int get total => _total;
  bool get isLoading => _isLoading;
  String get statusFilter => _statusFilter;
  String get searchQuery => _searchQuery;
  int get currentPage => _currentPage;
  int get totalPages => (_total / _pageSize).ceil() == 0 ? 1 : (_total / _pageSize).ceil();

  void _startPolling() {
    refresh(silent: false);
    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      refresh(silent: true);
    });
  }

  void setFilter(String status) {
    _statusFilter = status;
    _currentPage = 1;
    refresh();
  }

  void setSearch(String query) {
    _searchQuery = query;
    _currentPage = 1;
    refresh();
  }

  void setPage(int page) {
    _currentPage = page;
    refresh();
  }

  Future<void> refresh({bool silent = false}) async {
    if (!_active || _refreshing) return;
    final generation = _generation;
    _refreshing = true;
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }

    try {
      final res = await _repository.getTickets(
        page: _currentPage,
        pageSize: _pageSize,
        status: _statusFilter == 'all' ? null : _statusFilter,
        search: _searchQuery.isEmpty ? null : _searchQuery,
      );

      if (generation != _generation) return;
      _tickets = res['list'] as List<SupportTicketModel>;
      _total = res['total'] as int;
      final newOpenCount = res['open_count'] as int;
      _inProgressCount = res['in_progress_count'] as int;

      _openCount = newOpenCount;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SupportTicketManager] Error refreshing tickets: $e');
      }
    } finally {
      if (generation == _generation) {
        _refreshing = false;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> claimTicket(int id) async {
    await _repository.claimTicket(id);
    await refresh(silent: true);
  }

  Future<void> updateStatus(int id, String status, {String? resolutionNote}) async {
    await _repository.updateStatus(id, status, resolutionNote: resolutionNote);
    await refresh(silent: true);
  }

  Future<void> deleteTicket(int id) async {
    await _repository.deleteTicket(id);
    await refresh(silent: true);
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
