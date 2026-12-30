// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_notification_controller.dart';

class FeedRepository extends SupportTicketRepository {
  FeedRepository() : super(DioClient());
  final calls = <int?>[];
  Future<Map<String, dynamic>> Function(int?) respond =
      (cursor) async => feed(0);
  @override
  Future<Map<String, dynamic>> getFeed({int? sinceId}) {
    calls.add(sinceId);
    return respond(sinceId);
  }
}

Map<String, dynamic> feed(int cursor,
        {List<int> ids = const [], bool more = false}) =>
    {
      'code': 200,
      'data': ids.map((id) => {'id': id}).toList(),
      'next_since_id': cursor,
      'has_more': more,
      'open_count': ids.length,
    };

void main() {
  test('empty baseline still notifies the first ticket exactly once', () async {
    final repo = FeedRepository();
    final controller = SupportNotificationController(repo);
    addTearDown(controller.dispose);
    final notified = <int>[];
    controller.onTickets =
        (tickets) => notified.addAll(tickets.map((t) => t.id));
    controller.start('admin');
    await Future<void>.delayed(Duration.zero);
    expect(repo.calls, [null]);
    repo.respond = (cursor) async => feed(1, ids: [1]);
    await controller.poll();
    await controller.poll();
    expect(repo.calls, [null, 0, 1]);
    expect(notified, [1]);
    expect(controller.pending.length, 1);
  });

  test('drains more than twenty tickets and keeps cursor across network errors',
      () async {
    final repo = FeedRepository();
    final controller = SupportNotificationController(repo);
    addTearDown(controller.dispose);
    controller.start('admin');
    await Future<void>.delayed(Duration.zero);
    repo.respond = (_) async => throw StateError('offline');
    await controller.poll();
    expect(controller.error, isNotNull);
    repo.respond = (cursor) async {
      final end = (cursor! + 20).clamp(0, 45);
      return feed(end,
          ids: [for (var i = cursor + 1; i <= end; i++) i], more: end < 45);
    };
    await controller.poll();
    expect(controller.error, isNull);
    expect(
        controller.pending.map((t) => t.id), List.generate(45, (i) => i + 1));
    expect(repo.calls, [null, 0, 0, 20, 40]);
  });

  test(
      'existing tickets are a silent baseline and logout discards stale responses',
      () async {
    final repo = FeedRepository()..respond = (_) async => feed(72);
    final controller = SupportNotificationController(repo);
    addTearDown(controller.dispose);
    controller.start('admin-A');
    await Future<void>.delayed(Duration.zero);
    expect(controller.pending, isEmpty);
    final old = Completer<Map<String, dynamic>>();
    repo.respond = (_) => old.future;
    final checking = controller.poll();
    await controller.poll();
    expect(repo.calls, [null, 72]);
    controller.stop();
    repo.respond = (_) async => feed(100);
    controller.start('admin-B');
    await Future<void>.delayed(Duration.zero);
    old.complete(feed(73, ids: [73]));
    await checking;
    expect(controller.pending, isEmpty);
    await controller.poll();
    expect(repo.calls.last, 100);
  });
}
