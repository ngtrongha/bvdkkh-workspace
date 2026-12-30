import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:davi/davi.dart';
import 'package:dio/dio.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/vietnamese_utils.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../support/data/models/support_ticket_model.dart';
import '../../../support/presentation/widgets/ticket_detail_dialog.dart';
import '../../data/task_pdf_extractor.dart';
import '../widgets/task_pdf_analysis_dialog.dart';

const _tasksPath = '/admin/tasks';
const _hospitalOffset = Duration(hours: 7);
final _dateFormat = DateFormat('HH:mm dd/MM/yyyy');

Future<Object?> _request(
  String method,
  String path, {
  Map<String, Object?>? query,
  Object? data,
  CancelToken? cancelToken,
}) async {
  try {
    final response = await getIt<DioClient>().dio.request<Map<String, dynamic>>(
          path,
          data: data,
          queryParameters: query,
          options: Options(
            method: method,
            sendTimeout: data is FormData ? const Duration(minutes: 3) : null,
          ),
          cancelToken: cancelToken,
        );
    final envelope = response.data!;
    final code = envelope['code'] as int;
    if (code < 200 || code >= 300) throw _requestError(code, envelope);
    return envelope['data'];
  } on DioException catch (error) {
    throw _requestError(error.response?.statusCode, error.response?.data);
  }
}

String _requestError(int? code, Object? data) => switch ((code, data)) {
      (400 || 408 || 413 || 415 || 422, {'message': final String message}) =>
        message,
      (413, _) => 'Tệp đính kèm vượt quá giới hạn tải lên.',
      (401 || 403, _) => 'Bạn không có quyền thực hiện thao tác này.',
      (404, _) => 'Công việc không còn tồn tại.',
      (409, _) => 'Công việc đã thay đổi. Hãy tải lại danh sách.',
      _ => 'Không thể kết nối hoặc xử lý yêu cầu. Vui lòng thử lại.',
    };

String _errorMessage(Object error) =>
    error is String ? error : _requestError(null, null);

String _analysisRequestError(int? code, Object? data) {
  if (code == 404) {
    return 'Phân tích PDF đã hết hạn hoặc không còn tồn tại. Vui lòng gửi lại tệp.';
  }
  if (const {408, 413, 415, 429, 503}.contains(code) && data is Map) {
    final message = data['message'];
    if (message is String && message.trim().isNotEmpty) return message;
  }
  return switch (code) {
    401 || 403 => 'Bạn không có quyền thực hiện thao tác này.',
    409 => 'Yêu cầu phân tích PDF đã thay đổi. Vui lòng gửi lại tệp.',
    _ => 'Không thể kết nối hoặc xử lý yêu cầu. Vui lòng thử lại.',
  };
}

Future<Object?> _analysisRequest(
  String method,
  String path, {
  Object? data,
  Dio? client,
  CancelToken? cancelToken,
  int expectedStatus = 200,
  void Function(RequestOptions options)? onResponse,
}) async {
  try {
    final response =
        await (client ?? getIt<DioClient>().dio).request<Map<String, dynamic>>(
      path,
      data: data,
      options: Options(
        method: method,
        followRedirects: false,
        connectTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 60),
        receiveTimeout: const Duration(seconds: 15),
      ),
      cancelToken: cancelToken,
    );
    final envelope = response.data!;
    final code = envelope['code'] as int;
    if (response.statusCode != expectedStatus || code != expectedStatus) {
      throw _analysisRequestError(
          response.statusCode == expectedStatus ? code : response.statusCode,
          envelope);
    }
    onResponse?.call(response.requestOptions);
    return envelope['data'];
  } on DioException catch (error) {
    throw _analysisRequestError(
        error.response?.statusCode, error.response?.data);
  }
}

Future<Map<String, dynamic>> _analyzePdf(
  Uint8List source,
  CancelToken cancel,
  ValueChanged<String> updateStage,
) async {
  final shared = getIt<DioClient>();
  Dio? client;
  String? id;
  try {
    final excerpt = await extractTaskPdfExcerpt(source,
        isCancelled: () => cancel.isCancelled);
    if (cancel.isCancelled) throw cancel.cancelError!;
    updateStage('Đang gửi trang đầu…');
    final created = await _analysisRequest(
      'POST',
      '$_tasksPath/document-analyses',
      data: FormData.fromMap({'file': taskPdfMultipartFile(excerpt.bytes)}),
      cancelToken: cancel,
      expectedStatus: 202,
      onResponse: (options) {
        client = Dio(BaseOptions(
          baseUrl: options.baseUrl,
          headers: Map<String, dynamic>.from(shared.dio.options.headers),
        ))
          ..interceptors.add(shared.authInterceptor);
      },
    ) as Map<String, dynamic>;
    id = created['id'] as String;
    updateStage('Đang đọc trang đầu…');
    while (!cancel.isCancelled) {
      final data = await _analysisRequest(
        'GET',
        '$_tasksPath/document-analyses/$id',
        client: client,
        cancelToken: cancel,
      ) as Map<String, dynamic>;
      switch (data['status']) {
        case 'succeeded':
          return data['result'] as Map<String, dynamic>? ?? {};
        case 'running':
        case 'cancelling':
          updateStage(switch (data['stage']) {
            'ocr' => 'Đang nhận dạng chữ trên trang đầu…',
            'extracting' => 'Đang tạo đề xuất công việc…',
            _ => 'Đang đọc trang đầu…',
          });
        default:
          throw data['error'] as String? ?? 'Không thể phân tích PDF.';
      }
      await Future.any<void>([
        Future<void>.delayed(const Duration(seconds: 2)),
        cancel.whenCancel.then<void>((_) {}),
      ]);
    }
    throw cancel.cancelError!;
  } finally {
    if (id != null) {
      unawaited(_releasePdfAnalysis(id, client));
    } else {
      client?.close();
    }
  }
}

Future<void> _releasePdfAnalysis(String id, Dio? client) async {
  try {
    await _analysisRequest(
      'DELETE',
      '$_tasksPath/document-analyses/$id',
      client: client,
    );
  } catch (_) {
    // The server expires jobs when a connection is lost.
  } finally {
    client?.close();
  }
}

class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  String _kind = 'all';
  String _scope = 'all';
  String _status = 'all';
  bool _overdueOnly = false;
  int _page = 1;
  int _pages = 1;
  int _total = 0;
  bool _busy = false;
  bool _loading = false;
  bool _canManage = false;
  bool _documentAnalysisEnabled = false;
  String? _loadError;
  List<_Task> _tasks = [];
  DaviModel<_Task>? _tableModel;
  late final Timer _pollTimer;
  Future<void>? _poll;
  CancelToken? _pollCancel;

  @override
  void initState() {
    super.initState();
    _run(_load);
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_busy || _poll != null) return;
      final cancel = _pollCancel = CancelToken();
      _poll = _load(silent: true, cancelToken: cancel).whenComplete(() {
        _poll = null;
        _pollCancel = null;
      });
    });
  }

  @override
  void dispose() {
    _pollTimer.cancel();
    _pollCancel?.cancel();
    _tableModel?.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _pollCancel?.cancel();
      await _poll;
      if (!mounted) return;
      await operation();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_errorMessage(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load({bool silent = false, CancelToken? cancelToken}) async {
    if (!mounted) return;
    if (!silent) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      var page = _page;
      while (mounted) {
        final data = await _request('GET', _tasksPath,
            query: {
              'page': page,
              'kind': _kind,
              'scope': _scope,
              if (_status != 'all') 'status': _status,
              if (_overdueOnly) 'overdue': true,
            },
            cancelToken: cancelToken) as Map<String, dynamic>;
        if (!mounted || cancelToken?.isCancelled == true) return;
        final total = data['total'] as int;
        final pageSize = data['page_size'] as int;
        final pages = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
        if (page > pages) {
          page = pages;
          continue;
        }
        final tasks = (data['list'] as List).cast<Map<String, dynamic>>();
        setState(() {
          _tasks = tasks.map(_Task.fromJson).toList();
          _tableModel?.replaceRows(_tasks);
          _page = data['page'] as int;
          _pages = pages;
          _total = total;
          _canManage = data['can_manage'] == true;
          _documentAnalysisEnabled = data['document_analysis_enabled'] == true;
          _loadError = null;
        });
        return;
      }
    } catch (error) {
      if (mounted && !silent) setState(() => _loadError = _errorMessage(error));
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  void _filter({String? kind, String? scope, String? status, bool? overdue}) {
    _run(() async {
      setState(() {
        _kind = kind ?? _kind;
        _scope = scope ?? _scope;
        _status = status ?? _status;
        _overdueOnly = overdue ?? _overdueOnly;
        if (kind == 'support') _overdueOnly = false;
        _page = 1;
      });
      await _load();
    });
  }

  void _move(int page) {
    _run(() async {
      setState(() => _page = page);
      await _load();
    });
  }

  void _edit({_Task? task, bool assignmentOnly = false}) {
    _run(() async {
      final staff = task == null || assignmentOnly
          ? await _request('GET', '$_tasksPath/staff') as List
          : const [];
      final attachments = task == null || assignmentOnly
          ? <_TaskAttachment>[]
          : await _readTaskAttachments(task.id);
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TaskEditor(
          task: task,
          attachments: attachments,
          assignmentOnly: assignmentOnly,
          staff: {
            for (final user in staff) user['id'] as int: user['name'] as String
          },
          documentAnalysisEnabled: task == null && _documentAnalysisEnabled,
        ),
      );
      if (!mounted || saved != true) return;
      if (task == null) {
        setState(() {
          _kind = 'manual';
          _scope = 'all';
          _status = 'all';
          _overdueOnly = false;
          _page = 1;
        });
      }
      await _load();
    });
  }

  void _transition(_Task task, String action) {
    _run(() async {
      Object? result;
      try {
        result = await _request('POST', '$_tasksPath/${task.id}/$action');
      } finally {
        await _load();
      }
      if (action == 'complete' &&
          result is Map &&
          result['status'] == 'in_progress' &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Đã xác nhận hoàn thành phần việc của bạn. Đang chờ thành viên khác.',
            ),
          ),
        );
      }
    });
  }

  void _openSupport(_Task task) {
    _run(() async {
      final data = await _request('GET', '/admin/support/tickets/${task.id}')
          as Map<String, dynamic>;
      if (!mounted) return;
      await TicketDetailDialog.show(context, SupportTicketModel.fromJson(data));
      await _load();
    });
  }

  Widget _filterControl(String label, String value, Map<String, String> items,
      ValueChanged<String> onChanged, double width) {
    return SizedBox(
      width: width,
      child: AbsorbPointer(
        absorbing: _busy,
        child: AppDropdown<AppDropdownItem<String>>.search(
          key: ValueKey((label, value)),
          initialItem: AppDropdownItem(value: value, label: items[value]!),
          labelText: label,
          items: [
            for (final item in items.entries)
              AppDropdownItem(value: item.key, label: item.value),
          ],
          onChanged: _busy
              ? null
              : (item) {
                  if (item != null) onChanged(item.value);
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final activeFilters = [
      _kind != 'all',
      _scope != 'all',
      _status != 'all',
      _overdueOnly,
    ].where((active) => active).length;
    return ListView(
      padding: context.pagePadding,
      children: [
        ResponsivePageHeader(
          title: 'Công việc',
          subtitle: 'Điều phối công việc nội bộ và hỗ trợ IT của tổ CNTT',
          actions: [
            IconButton(
              tooltip: 'Tải lại công việc',
              onPressed: _busy ? null : () => _run(_load),
              icon: const Icon(Icons.refresh),
            ),
            if (_canManage)
              FilledButton.icon(
                onPressed: _busy ? null : () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('Tạo công việc'),
              ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Bộ lọc công việc',
                      style: Theme.of(context).textTheme.titleSmall),
                  Text(activeFilters == 0
                      ? 'Tất cả công việc CNTT'
                      : '$activeFilters điều kiện đang áp dụng'),
                  if (activeFilters > 0)
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _filter(
                              kind: 'all',
                              scope: 'all',
                              status: 'all',
                              overdue: false),
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                      label: const Text('Xóa bộ lọc'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(builder: (context, constraints) {
                final width = constraints.maxWidth < 440
                    ? constraints.maxWidth
                    : constraints.maxWidth < 760
                        ? (constraints.maxWidth - 12) / 2
                        : (constraints.maxWidth - 24) / 3;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _filterControl(
                        'Loại công việc',
                        _kind,
                        const {
                          'all': 'Tất cả loại',
                          'manual': 'Nội bộ',
                          'support': 'Hỗ trợ IT',
                        },
                        (kind) => _filter(kind: kind),
                        width),
                    _filterControl(
                        'Phạm vi',
                        _scope,
                        const {
                          'all': 'Tất cả công việc',
                          'mine': 'Việc của tôi',
                          'available': 'Chưa có người nhận',
                        },
                        (scope) => _filter(scope: scope),
                        width),
                    _filterControl(
                        'Trạng thái',
                        _status,
                        const {
                          'all': 'Tất cả trạng thái',
                          'open': 'Chưa tiếp nhận',
                          'assigned': 'Đã giao / tiếp nhận',
                          'in_progress': 'Đang xử lý',
                          'resolved': 'Hoàn thành',
                          'closed': 'Đã đóng',
                        },
                        (status) => _filter(status: status),
                        width),
                  ],
                );
              }),
              const SizedBox(height: 12),
              Tooltip(
                message: 'Áp dụng cho công việc nội bộ có hạn xử lý.',
                child: FilterChip(
                  label: const Text('Chỉ việc quá hạn'),
                  avatar: const Icon(Icons.schedule, size: 18),
                  selected: _overdueOnly,
                  onSelected: _busy || _kind == 'support'
                      ? null
                      : (value) => _filter(overdue: value),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('Danh sách công việc',
                style: Theme.of(context).textTheme.titleMedium),
            Text(_loading ? 'Đang tải…' : '$_total công việc phù hợp',
                style: TextStyle(color: colors.textSecondary)),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_loadError case final error?)
          ListTile(
            title: Text(error),
            trailing: TextButton(
              onPressed: _busy ? null : () => _run(_load),
              child: const Text('Thử lại'),
            ),
          )
        else ...[
          if (_tasks.isEmpty && !_busy)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Column(children: [
                Icon(Icons.assignment_outlined,
                    size: 40, color: colors.textSecondary),
                const SizedBox(height: 12),
                const Text('Không có công việc phù hợp.'),
                const SizedBox(height: 4),
                const Text('Thử thay đổi bộ lọc để xem các công việc khác.'),
              ]),
            ),
          if (context.isDesktop)
            _taskTable()
          else
            for (final task in _tasks) _taskCard(task),
          if (_total > 0)
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.end,
              children: [
                Text('$_total công việc · Trang $_page/$_pages',
                    style: const TextStyle(
                        fontFeatures: AppDesignTokens.tabular)),
                IconButton(
                  tooltip: 'Trang trước',
                  onPressed:
                      _busy || _page <= 1 ? null : () => _move(_page - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                IconButton(
                  tooltip: 'Trang sau',
                  onPressed:
                      _busy || _page >= _pages ? null : () => _move(_page + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
        ],
      ],
    );
  }

  Widget _badge(String label, Color color) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.22 : 0.1),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
      ),
      child: Text(label,
          style: TextStyle(
              color: dark ? Color.lerp(color, Colors.white, 0.45) : color,
              fontSize: 12,
              fontWeight: FontWeight.w500)),
    );
  }

  Widget _taskBadges(_Task task) {
    final colors = AppColors.of(context);
    final support = task.kind == 'support';
    final (label, color) = switch (task.status) {
      'open' => (
          support ? 'Chờ tiếp nhận' : 'Chưa có người nhận',
          colors.danger
        ),
      'assigned' => (
          support ? 'Đã tiếp nhận' : 'Đã giao',
          colors.warning
        ),
      'in_progress' => ('Đang xử lý', colors.info),
      'resolved' => ('Hoàn thành', colors.success),
      'closed' => ('Đã đóng', colors.textMuted),
      _ => ('Không rõ', colors.textMuted),
    };
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _badge(label, color),
        if (task.urgent) _badge('Khẩn', colors.danger),
        if (task.overdue) _badge('Quá hạn', colors.danger),
      ],
    );
  }

  String _assigneeLabel(_Task task) => task.assigneeName.isNotEmpty
      ? 'Phụ trách ${task.assigneeName}'
      : task.status == 'open'
          ? 'Chưa giao'
          : 'Chưa ghi nhận người phụ trách';

  List<Widget> _taskDates(_Task task, {bool compact = false}) => [
        if (task.dueAt case final due?)
          Text(
              'Hạn xử lý${compact ? '\n' : ' '}${_dateFormat.format(due.add(_hospitalOffset))}',
              style: TextStyle(
                color:
                    task.overdue ? Theme.of(context).colorScheme.error : null,
                fontWeight: FontWeight.w600,
              )),
        if (task.createdAt != null)
          Text('Tạo lúc${compact ? '\n' : ' '}${task.createdAt}'),
        if (!compact && task.startedAt != null)
          Text('Bắt đầu ${task.startedAt}'),
        if (!compact && task.endedAt != null) Text('Kết thúc ${task.endedAt}'),
      ];

  void _showDetails(_Task task) {
    final attachments =
        task.kind == 'manual' ? _readTaskAttachments(task.id) : null;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(task.title),
        scrollable: true,
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(task.code),
              const SizedBox(height: 12),
              _taskBadges(task),
              const SizedBox(height: 16),
              SelectableText(task.description.isEmpty
                  ? 'Chưa có mô tả.'
                  : task.description),
              const Divider(height: 32),
              if (task.kind == 'manual' && task.assignees.isNotEmpty) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Người phụ trách (${task.assignees.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontFeatures: AppDesignTokens.tabular),
                    ),
                    if (task.assignees.length > 1 &&
                        (task.status == 'in_progress' ||
                            task.status == 'resolved'))
                      Text(
                        '${task.completedCount}/${task.assigneeCount} hoàn thành',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.of(context).textSecondary,
                          fontFeatures: AppDesignTokens.tabular,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.of(context).border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < task.assignees.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Icon(
                                task.assignees[i].completed
                                    ? Icons.check_circle_outline
                                    : Icons.radio_button_unchecked,
                                size: 18,
                                color: task.assignees[i].completed
                                    ? AppColors.of(context).success
                                    : AppColors.of(context).textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(task.assignees[i].name.isEmpty
                                    ? 'Nhân viên #${task.assignees[i].id}'
                                    : task.assignees[i].name),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                task.assignees[i].completed
                                    ? (task.assignees[i].completedAt != null
                                        ? 'Xong · ${task.assignees[i].completedAt}'
                                        : 'Đã xong')
                                    : (task.status == 'in_progress'
                                        ? 'Đang làm'
                                        : 'Chưa bắt đầu'),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: task.assignees[i].completed
                                      ? AppColors.of(context).success
                                      : AppColors.of(context).textSecondary,
                                  fontFeatures: AppDesignTokens.tabular,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else
                Text(_assigneeLabel(task)),
              const SizedBox(height: 8),
              ..._taskDates(task),
              if (attachments != null)
                FutureBuilder<List<_TaskAttachment>>(
                  future: attachments,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text('Không tải được nội dung đính kèm.');
                    }
                    final items = snapshot.data;
                    if (items == null) return const LinearProgressIndicator();
                    if (items.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Divider(height: 32),
                        const Text('Đính kèm'),
                        for (final item in items)
                          _attachmentTile(
                            item,
                            onOpen: item.kind == 'text'
                                ? null
                                : () => _openAttachment(context, task.id, item),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Widget _taskActions(_Task task) {
    final support = task.kind == 'support';
    final (action, actionLabel) = switch (task) {
      _Task(canClaim: true) => ('claim', 'Nhận việc'),
      _Task(canStart: true) => ('start', 'Bắt đầu'),
      _Task(canComplete: true) => (
          'complete',
          task.assigneeCount > 1 ? 'Hoàn thành phần việc' : 'Hoàn thành',
        ),
      _ => ('', ''),
    };
    final canAssign = _canManage &&
        !support &&
        (task.status == 'open' ||
            task.status == 'assigned' ||
            task.status == 'in_progress');
    final canEdit = _canManage &&
        !support &&
        (task.status == 'open' || task.status == 'assigned');
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (support)
          OutlinedButton(
            onPressed: _busy ? null : () => _openSupport(task),
            child: const Text('Mở yêu cầu hỗ trợ'),
          ),
        if (canAssign)
          OutlinedButton(
            onPressed:
                _busy ? null : () => _edit(task: task, assignmentOnly: true),
            child: Text(
                task.status == 'open' ? 'Giao việc' : 'Chỉnh người phụ trách'),
          ),
        if (canEdit)
          OutlinedButton(
            onPressed: _busy ? null : () => _edit(task: task),
            child: const Text('Sửa công việc'),
          ),
        if (!support && task.userCompleted)
          _badge(
            'Đã xác nhận (${task.completedCount}/${task.assigneeCount})',
            AppColors.of(context).success,
          ),
        if (!support && action.isNotEmpty)
          FilledButton(
            onPressed: _busy ? null : () => _transition(task, action),
            child: Text(actionLabel),
          ),
      ],
    );
  }

  Widget _taskTable() {
    final model = _tableModel ??= DaviModel<_Task>(
      rows: _tasks,
      columns: [
        DaviColumn(
          id: 'kind',
          name: 'Loại / Mã',
          width: 125,
          dataComparator: (_, __, a, b) => a.kind == b.kind
              ? a.id.compareTo(b.id)
              : a.kind.compareTo(b.kind),
          cellWidget: (params) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(params.data.code,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(params.data.kind == 'support' ? 'Hỗ trợ IT' : 'Nội bộ',
                  style: TextStyle(
                      color: AppColors.of(context).textSecondary,
                      fontSize: 12)),
            ],
          ),
        ),
        DaviColumn(
          id: 'title',
          name: 'Công việc',
          width: 280,
          grow: 2,
          cellFocusTraversalEnabled: true,
          dataComparator: (_, __, a, b) => a.title.compareTo(b.title),
          cellWidget: (params) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => params.data.kind == 'support'
                    ? _openSupport(params.data)
                    : _showDetails(params.data),
                child: Text(params.data.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              if (params.data.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(params.data.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(color: AppColors.of(context).textSecondary)),
              ],
            ],
          ),
        ),
        DaviColumn(
          id: 'status',
          name: 'Trạng thái',
          width: 180,
          dataComparator: (_, __, a, b) => a.status.compareTo(b.status),
          cellWidget: (params) => _taskBadges(params.data),
        ),
        DaviColumn(
          id: 'assignee',
          name: 'Người phụ trách',
          width: 220,
          dataComparator: (_, __, a, b) =>
              a.assigneeName.compareTo(b.assigneeName),
          cellWidget: (params) => Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor:
                    AppColors.of(context).primary.withValues(alpha: 0.1),
                child: Icon(
                    params.data.assignees.length > 1
                        ? Icons.groups_outlined
                        : params.data.assigneeName.isEmpty
                            ? Icons.person_outline
                            : Icons.person,
                    size: 16,
                    color: AppColors.of(context).primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _assigneeLabel(params.data),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (params.data.kind == 'manual' &&
                        params.data.assigneeCount > 1 &&
                        params.data.status == 'in_progress')
                      Text(
                        'Đã xác nhận ${params.data.completedCount}/${params.data.assigneeCount}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.of(context).textSecondary,
                          fontFeatures: AppDesignTokens.tabular,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        DaviColumn(
          id: 'dates',
          name: 'Thời gian',
          width: 210,
          sortable: false,
          cellWidget: (params) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _taskDates(params.data, compact: true),
          ),
        ),
        DaviColumn(
          id: 'actions',
          name: 'Thao tác',
          width: 300,
          sortable: false,
          cellFocusTraversalEnabled: true,
          cellWidget: (params) => _taskActions(params.data),
        ),
      ],
    );
    return AppTable(
      child: Davi<_Task>(
        model,
        visibleRowsCount: _tasks.isEmpty ? 1 : _tasks.length,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
        semanticsEnabled: true,
      ),
    );
  }

  Widget _taskCard(_Task task) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Card(
      elevation: 0,
      color: colors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
            color: task.overdue ? theme.colorScheme.error : colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(task.code, style: theme.textTheme.labelMedium),
                _taskBadges(task),
              ],
            ),
            const SizedBox(height: 12),
            Text(task.title, style: theme.textTheme.titleMedium),
            if (task.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(task.description),
            ],
            const Divider(height: 24),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(_assigneeLabel(task)),
                if (task.kind == 'manual' &&
                    task.assigneeCount > 1 &&
                    task.status == 'in_progress')
                  Text(
                    'Đã xác nhận ${task.completedCount}/${task.assigneeCount}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontFeatures: AppDesignTokens.tabular,
                    ),
                  ),
                ..._taskDates(task),
              ],
            ),
            const SizedBox(height: 8),
            _taskActions(task),
          ],
        ),
      ),
    );
  }
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.task,
    required this.attachments,
    required this.staff,
    required this.assignmentOnly,
    required this.documentAnalysisEnabled,
  });

  final _Task? task;
  final List<_TaskAttachment> attachments;
  final Map<int, String> staff;
  final bool assignmentOnly;
  final bool documentAnalysisEnabled;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.task?.title);
  late final _description =
      TextEditingController(text: widget.task?.description);
  late final List<int> _assignees = [...?widget.task?.assigneeIds];
  final _staffSearch = TextEditingController();
  late bool _urgent = widget.task?.urgent ?? false;
  late DateTime? _dueAt = widget.task?.dueAt;
  late final _attachments = [...widget.attachments];
  bool _attachmentsChanged = false;
  bool _saving = false;
  String? _error;
  bool _analyzing = false;
  bool _pickingAttachments = false;
  bool get _busy => _saving || _analyzing || _pickingAttachments;
  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _staffSearch.dispose();
    super.dispose();
  }

  Future<void> _pickAndAnalyzePdf() async {
    if (_busy) return;
    setState(() {
      _analyzing = true;
      _error = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (!mounted || file == null) return;
      final attachment = await _fileAttachment(file);
      if (!mounted) return;
      _checkNewAttachments([attachment]);
      final original = await file.readAsBytes();
      if (original.length != attachment.size) {
        throw 'Tệp đã đổi trong khi đọc. Vui lòng chọn lại.';
      }
      if (!mounted) return;
      final draft = await showDialog<TaskPdfDraft>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TaskPdfAnalysisDialog(
          analyze: (cancel, updateStage) =>
              _analyzePdf(original, cancel, updateStage),
        ),
      );
      if (!mounted || draft == null) return;
      setState(() {
        if (draft.title != null) _title.text = draft.title!;
        if (draft.description != null) _description.text = draft.description!;
        if (draft.dueAt != null) _dueAt = draft.dueAt;
        _attachments.add(_TaskAttachment(
          kind: 'file',
          value: file.name,
          bytes: original,
          size: original.length,
        ));
        _attachmentsChanged = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  Future<void> _pickAttachments() async {
    setState(() => _pickingAttachments = true);
    try {
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (!mounted || files.isEmpty) return;
      final items = await Future.wait(files.map(_fileAttachment));
      if (!mounted) return;
      _checkNewAttachments(items);
      setState(() {
        _attachments.addAll(items);
        _attachmentsChanged = true;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _pickingAttachments = false);
    }
  }

  Future<void> _addAttachment(String kind, String label) async {
    final form = GlobalKey<FormState>();
    var value = '';
    final item = await showDialog<_TaskAttachment>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            decoration: InputDecoration(labelText: label),
            keyboardType: switch (kind) {
              'url' => TextInputType.url,
              'phone' => TextInputType.phone,
              _ => TextInputType.multiline,
            },
            maxLines: kind == 'text' ? 3 : 1,
            onChanged: (text) => value = text.trim(),
            validator: (_) {
              if (value.isEmpty) return 'Nhập nội dung đính kèm.';
              if (kind == 'url' && _webLink(value) == null) {
                return 'Nhập địa chỉ web bắt đầu bằng http:// hoặc https://.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(context, _TaskAttachment(kind: kind, value: value));
            },
            child: const Text('Thêm'),
          ),
        ],
      ),
    );
    if (!mounted || item == null) return;
    if (_attachments.length >= _maxAttachments) {
      setState(() =>
          _error = 'Mỗi công việc có tối đa $_maxAttachments mục đính kèm.');
      return;
    }
    setState(() {
      _attachments.add(item);
      _attachmentsChanged = true;
      _error = null;
    });
  }

  void _checkNewAttachments(List<_TaskAttachment> items) {
    if (_attachments.length + items.length > _maxAttachments) {
      throw 'Mỗi công việc có tối đa $_maxAttachments mục đính kèm.';
    }
    final total = [..._attachments, ...items]
        .fold<int>(0, (total, item) => total + (item.size ?? 0));
    if (total > _maxAttachmentBytes) {
      throw 'Các tệp tải lên cùng lúc vượt quá $_maxAttachmentMiB MB.';
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final task = widget.task;
    try {
      final data = <String, Object?>{
        if (!widget.assignmentOnly) ...{
          'title': _title.text.trim(),
          'description': _description.text.trim(),
          'priority': _urgent ? 'urgent' : 'normal',
          'due_at': _dueAt?.toIso8601String(),
          if (_attachmentsChanged) ...{
            'attachments': _attachments.map((item) => item.toJson()).toList(),
            if (task != null)
              'attachment_ids':
                  widget.attachments.map((item) => item.id!).toList(),
          },
        },
        if (task == null || widget.assignmentOnly) ...{
          'assignee_ids': _assignees,
          'assignee_id': _assignees.isEmpty ? 0 : _assignees.first,
        },
      };
      Object body = data;
      final newFiles =
          _attachments.where((item) => item.kind == 'file' && item.id == null);
      if (newFiles.isNotEmpty) {
        final form = FormData.fromMap({'task': jsonEncode(data)});
        for (final item in newFiles) {
          final bytes = item.bytes;
          form.files.add(MapEntry(
            'files',
            bytes != null
                ? MultipartFile.fromBytes(bytes, filename: item.value)
                : MultipartFile.fromStream(
                    item.file!.readAsByteStream, item.size!,
                    filename: item.value),
          ));
        }
        body = form;
      }
      await _request(
        task == null ? 'POST' : 'PUT',
        task == null
            ? _tasksPath
            : '$_tasksPath/${task.id}${widget.assignmentOnly ? '/assignee' : ''}',
        data: body,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDeadline() async {
    final hospitalNow = DateTime.now().toUtc().add(_hospitalOffset);
    final initial = _dueAt?.add(_hospitalOffset) ?? hospitalNow;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year - 20),
      lastDate: DateTime(initial.year + 20, 12, 31),
      locale: const Locale('vi'),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || time == null) return;
    setState(() {
      _dueAt =
          DateTime.utc(date.year, date.month, date.day, time.hour, time.minute)
              .subtract(_hospitalOffset);
    });
  }

  Widget _section(String title, IconData icon) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 8),
        Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final task = widget.task;
    final currentIds = task?.assigneeIds ?? const <int>[];
    final allStaff = <int, String>{
      if (task != null)
        for (final a in task.assignees)
          a.id: a.name.isEmpty ? 'Nhân viên #${a.id}' : a.name,
      ...widget.staff,
    };
    final completedIds = <int>{
      if (task != null)
        for (final a in task.assignees)
          if (a.completed) a.id,
    };
    final query = _staffSearch.text.trim();
    final filteredStaff = query.isEmpty
        ? allStaff.entries.toList()
        : allStaff.entries
            .where((entry) => VietnameseUtils.match(entry.value, query))
            .toList();
    final dueAt = _dueAt;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        backgroundColor: colors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(task == null
                    ? 'Tạo công việc nội bộ'
                    : widget.assignmentOnly
                        ? 'Giao công việc'
                        : 'Sửa công việc nội bộ'),
                if (widget.documentAnalysisEnabled)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickAndAnalyzePdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Chọn file PDF'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
                widget.assignmentOnly
                    ? (task?.status == 'in_progress'
                        ? 'Thêm hoặc bớt nhân sự phối hợp. Phần việc đã xác nhận của người giữ lại sẽ được bảo toàn.'
                        : 'Chọn một hoặc nhiều nhân viên CNTT cùng thực hiện.')
                    : 'Xác định nội dung, mức ưu tiên và kế hoạch thực hiện.',
                style: TextStyle(fontSize: 13, color: colors.textSecondary)),
          ],
        ),
        scrollable: true,
        content: SizedBox(
          width: 600,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.assignmentOnly) ...[
                  _section('Nội dung công việc', Icons.description_outlined),
                  TextFormField(
                    controller: _title,
                    autofocus: true,
                    enabled: !_saving,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: 'Tên công việc *',
                      hintText: 'Ví dụ: Kiểm tra kết nối máy trạm',
                      filled: true,
                      fillColor: colors.surfaceDark,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Nhập tên công việc.'
                        : null,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _description,
                    enabled: !_saving,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 2000,
                    decoration: InputDecoration(
                      labelText: 'Mô tả (tùy chọn)',
                      hintText:
                          'Nội dung cần làm, vị trí hoặc thiết bị liên quan và kết quả mong muốn…',
                      alignLabelWithHint: true,
                      filled: true,
                      fillColor: colors.surfaceDark,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const Divider(height: 32),
                  _section('Điều phối thực hiện', Icons.tune),
                  AppDropdown<AppDropdownItem<bool>>(
                    initialItem: AppDropdownItem(
                        value: _urgent,
                        label: _urgent ? 'Khẩn' : 'Bình thường'),
                    labelText: 'Mức ưu tiên',
                    prefixIcon: Icon(Icons.flag_outlined,
                        color: _urgent ? colors.danger : colors.primary),
                    items: const [
                      AppDropdownItem(
                          value: false,
                          label: 'Bình thường',
                          subtitle: 'Thực hiện theo kế hoạch'),
                      AppDropdownItem(
                          value: true,
                          label: 'Khẩn',
                          subtitle: 'Cần ưu tiên xử lý sớm'),
                    ],
                    onChanged: _saving
                        ? null
                        : (item) {
                            if (item != null) {
                              setState(() => _urgent = item.value);
                            }
                          },
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colors.surfaceDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Hạn xử lý (giờ bệnh viện)',
                            style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 8),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _saving ? null : _pickDeadline,
                              icon: const Icon(Icons.event),
                              label: Text(dueAt == null
                                  ? 'Chọn hạn xử lý'
                                  : _dateFormat
                                      .format(dueAt.add(_hospitalOffset))),
                            ),
                            if (dueAt != null)
                              TextButton(
                                onPressed: _saving
                                    ? null
                                    : () => setState(() => _dueAt = null),
                                child: const Text('Bỏ hạn'),
                              ),
                          ],
                        ),
                        if (dueAt == null)
                          Text('Chưa đặt hạn xử lý.',
                              style: TextStyle(
                                  fontSize: 12, color: colors.textSecondary)),
                      ],
                    ),
                  ),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(task!.title,
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                if (task == null || widget.assignmentOnly) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colors.surfaceDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              _assignees.isEmpty
                                  ? 'Người phụ trách'
                                  : 'Người phụ trách (${_assignees.length})',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(
                                      fontFeatures: AppDesignTokens.tabular),
                            ),
                            if (_assignees.isNotEmpty &&
                                task?.status != 'in_progress')
                              TextButton(
                                onPressed: _saving
                                    ? null
                                    : () => setState(() => _assignees.clear()),
                                child: const Text('Bỏ chọn tất cả'),
                              ),
                          ],
                        ),
                        if (_assignees.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final id in _assignees)
                                InputChip(
                                  avatar: completedIds.contains(id)
                                      ? Icon(Icons.check_circle_outline,
                                          size: 16, color: colors.success)
                                      : null,
                                  label: Text(allStaff[id] ?? 'Nhân viên #$id'),
                                  onDeleted: _saving
                                      ? null
                                      : () => setState(
                                          () => _assignees.remove(id)),
                                ),
                            ],
                          ),
                        ],
                        if (allStaff.length > 4) ...[
                          const SizedBox(height: 8),
                          TextField(
                            controller: _staffSearch,
                            enabled: !_saving,
                            decoration: const InputDecoration(
                              isDense: true,
                              prefixIcon: Icon(Icons.search, size: 18),
                              hintText: 'Tìm nhân viên…',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 200),
                          child: Material(
                            color: colors.surface,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: colors.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: filteredStaff.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(
                                      'Không có nhân viên phù hợp',
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: colors.textSecondary),
                                    ),
                                  )
                                : SingleChildScrollView(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (var index = 0;
                                            index < filteredStaff.length;
                                            index++) ...[
                                          if (index > 0)
                                            const Divider(height: 1),
                                          CheckboxListTile(
                                            dense: true,
                                            controlAffinity:
                                                ListTileControlAffinity.leading,
                                            value: _assignees.contains(
                                                filteredStaff[index].key),
                                            title: Text(
                                                filteredStaff[index].value),
                                            subtitle: completedIds.contains(
                                                    filteredStaff[index].key)
                                                ? const Text(
                                                    'Đã xác nhận hoàn thành phần việc')
                                                : null,
                                            onChanged: _saving
                                                ? null
                                                : (checked) => setState(() {
                                                      final id =
                                                          filteredStaff[index]
                                                              .key;
                                                      if (checked == true) {
                                                        if (!_assignees
                                                            .contains(id)) {
                                                          _assignees.add(id);
                                                        }
                                                      } else {
                                                        _assignees.remove(id);
                                                      }
                                                    }),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          task?.status == 'in_progress' && _assignees.isEmpty
                              ? 'Công việc đang xử lý cần chọn ít nhất 1 người phụ trách'
                              : _assignees.isEmpty
                                  ? 'Công việc vào hàng chờ để nhân viên CNTT nhận sau.'
                                  : _assignees.length == 1
                                      ? 'Công việc sẽ được giao cho nhân viên đã chọn.'
                                      : 'Cả ${_assignees.length} nhân viên đều phải xác nhận hoàn thành phần việc của mình.',
                          style: TextStyle(
                            fontSize: 12,
                            color: task?.status == 'in_progress' &&
                                    _assignees.isEmpty
                                ? Theme.of(context).colorScheme.error
                                : colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (!widget.assignmentOnly) ...[
                  const Divider(height: 32),
                  _section('Đính kèm', Icons.attach_file),
                  Text(
                    'Mọi định dạng. Tổng dung lượng tối đa $_maxAttachmentMiB MB mỗi lần tải lên.',
                    style: TextStyle(fontSize: 12, color: colors.textSecondary),
                  ),
                  for (final item in _attachments)
                    _attachmentTile(
                      item,
                      onRemove: _busy
                          ? null
                          : () => setState(() {
                                _attachments.remove(item);
                                _attachmentsChanged = true;
                              }),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _pickAttachments,
                        icon: const Icon(Icons.upload_file_outlined),
                        label: const Text('Thêm tệp'),
                      ),
                      for (final (kind, label) in const [
                        ('url', 'Địa chỉ web'),
                        ('phone', 'Số điện thoại'),
                        ('text', 'Nội dung khác'),
                      ])
                        TextButton(
                          onPressed:
                              _busy ? null : () => _addAttachment(kind, label),
                          child: Text(label),
                        ),
                    ],
                  ),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(error,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: _busy ||
                    (widget.assignmentOnly &&
                        (_sameIdSet(_assignees, currentIds) ||
                            (task?.status == 'in_progress' &&
                                _assignees.isEmpty)))
                ? null
                : _save,
            child: Text(_saving ? 'Đang lưu…' : 'Lưu công việc'),
          ),
        ],
      ),
    );
  }
}

bool _sameIdSet(List<int> a, List<int> b) {
  final setA = a.toSet();
  final setB = b.toSet();
  return setA.length == setB.length && setA.containsAll(setB);
}

typedef _TaskAssignee = ({
  int id,
  String name,
  bool completed,
  String? completedAt,
});

class _Task {
  factory _Task.fromJson(Map<String, dynamic> json) {
    final assigneeId = json['assignee_id'] as int? ?? 0;
    final assigneeName = json['assignee_name'] as String? ?? '';
    final status = json['status'] as String;
    final rawAssignees = json['assignees'] as List?;
    final assignees = rawAssignees != null
        ? rawAssignees
            .cast<Map<String, dynamic>>()
            .map<_TaskAssignee>((item) => (
                  id: item['id'] as int,
                  name: item['name'] as String? ?? '',
                  completed: item['completed'] == true,
                  completedAt:
                      _Task._formatDate(item['completed_at'] as String?),
                ))
            .toList()
        : assigneeId > 0
            ? <_TaskAssignee>[
                (
                  id: assigneeId,
                  name: assigneeName,
                  completed: status == 'resolved' || status == 'closed',
                  completedAt: _Task._formatDate(json['ended_at'] as String?),
                )
              ]
            : <_TaskAssignee>[];
    final rawIds = json['assignee_ids'] as List?;
    final assigneeIds = rawIds != null
        ? rawIds.cast<int>()
        : assignees.map((item) => item.id).toList();
    final assigneeCount = json['assignee_count'] as int? ?? assignees.length;
    final completedCount = json['completed_count'] as int? ??
        assignees.where((item) => item.completed).length;
    return _Task._(
      id: json['id'] as int,
      kind: json['kind'] as String,
      taskNumber: json['task_number'] as String?,
      title: json['title'] as String,
      description: json['description'] as String? ?? '',
      status: status,
      urgent: json['priority'] == 'urgent',
      assigneeId: assigneeId,
      assigneeName: assigneeName,
      assigneeIds: assigneeIds,
      assignees: assignees,
      assigneeCount: assigneeCount,
      completedCount: completedCount,
      userCompleted: json['user_completed'] == true,
      dueAt: DateTime.tryParse(json['due_at'] as String? ?? '')?.toUtc(),
      overdue: json['overdue'] == true,
      createdAt: _formatDate(json['created_at'] as String?),
      startedAt: _formatDate(json['started_at'] as String?),
      endedAt: _formatDate(json['ended_at'] as String?),
      canClaim: json['can_claim'] == true,
      canStart: json['can_start'] == true,
      canComplete: json['can_complete'] == true,
    );
  }

  _Task._({
    required this.id,
    required this.kind,
    required this.taskNumber,
    required this.title,
    required this.description,
    required this.status,
    required this.urgent,
    required this.assigneeId,
    required this.assigneeName,
    required this.assigneeIds,
    required this.assignees,
    required this.assigneeCount,
    required this.completedCount,
    required this.userCompleted,
    required this.dueAt,
    required this.overdue,
    required this.createdAt,
    required this.startedAt,
    required this.endedAt,
    required this.canClaim,
    required this.canStart,
    required this.canComplete,
  });

  final int id;
  final String kind;
  final String? taskNumber;
  String get code => kind == 'manual' ? 'CV #${taskNumber ?? id}' : 'IT #$id';
  final String title;
  final String description;
  final String status;
  final bool urgent;
  final int assigneeId;
  final String assigneeName;
  final List<int> assigneeIds;
  final List<_TaskAssignee> assignees;
  final int assigneeCount;
  final int completedCount;
  final bool userCompleted;
  final DateTime? dueAt;
  final bool overdue;
  final String? createdAt;
  final String? startedAt;
  final String? endedAt;
  final bool canClaim;
  final bool canStart;
  final bool canComplete;

  static String? _formatDate(String? value) {
    final timestamp = DateTime.tryParse(value ?? '');
    return timestamp == null
        ? null
        : _dateFormat.format(timestamp.toUtc().add(_hospitalOffset));
  }
}

const _maxAttachments = 20;
const _maxAttachmentMiB = 100;
const _maxAttachmentBytes = _maxAttachmentMiB * 1024 * 1024;

class _TaskAttachment {
  const _TaskAttachment({
    required this.kind,
    required this.value,
    this.id,
    this.file,
    this.bytes,
    this.size,
  });

  factory _TaskAttachment.fromJson(Map<String, dynamic> json) =>
      _TaskAttachment(
        id: json['id'] as int,
        kind: json['kind'] as String,
        value: (json['kind'] == 'file' ? json['file_name'] : json['value'])
            as String,
      );

  final int? id;
  final String kind;
  final String value;
  final PlatformFile? file;
  final Uint8List? bytes;
  final int? size;

  Map<String, Object> toJson() => id != null
      ? {'id': id!}
      : {'kind': kind, if (kind != 'file') 'value': value};
}

Future<_TaskAttachment> _fileAttachment(PlatformFile file) async {
  final size = await file.length();
  if (size == null || size == 0) throw 'Không đọc được tệp ${file.name}.';
  if (size > _maxAttachmentBytes) {
    throw 'Tệp ${file.name} vượt quá $_maxAttachmentMiB MB.';
  }
  return _TaskAttachment(
      kind: 'file', value: file.name, file: file, size: size);
}

Future<List<_TaskAttachment>> _readTaskAttachments(int taskId) async {
  final data = await _request('GET', '$_tasksPath/$taskId/attachments') as List;
  return data
      .cast<Map<String, dynamic>>()
      .map(_TaskAttachment.fromJson)
      .toList();
}

Uri? _webLink(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

Future<void> _openAttachment(
    BuildContext context, int taskId, _TaskAttachment item) async {
  try {
    if (item.kind == 'file') {
      final response = await getIt<DioClient>().dio.get<Uint8List>(
            '$_tasksPath/$taskId/attachments/${item.id}/download',
            options: Options(responseType: ResponseType.bytes),
          );
      await FilePicker.saveFile(fileName: item.value, bytes: response.data!);
      return;
    }
    final uri = item.kind == 'url'
        ? _webLink(item.value)
        : Uri(scheme: 'tel', path: item.value);
    if (uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {
    // The details dialog remains open so the user can retry.
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Không mở được nội dung đính kèm.')),
    );
  }
}

Widget _attachmentTile(
  _TaskAttachment item, {
  VoidCallback? onRemove,
  VoidCallback? onOpen,
}) =>
    ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(switch (item.kind) {
        'file' => Icons.attach_file,
        'url' => Icons.link,
        'phone' => Icons.phone_outlined,
        _ => Icons.notes,
      }),
      title: SelectableText(item.value),
      trailing: onRemove != null
          ? IconButton(
              onPressed: onRemove,
              tooltip: 'Gỡ đính kèm',
              icon: const Icon(Icons.close),
            )
          : onOpen == null
              ? null
              : IconButton(
                  onPressed: onOpen,
                  tooltip: switch (item.kind) {
                    'file' => 'Tải xuống',
                    'phone' => 'Gọi điện',
                    _ => 'Mở địa chỉ web',
                  },
                  icon: Icon(switch (item.kind) {
                    'file' => Icons.download_outlined,
                    'phone' => Icons.call_outlined,
                    _ => Icons.open_in_new,
                  }),
                ),
    );
