import 'dart:async';

import 'package:dio/dio.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

typedef TaskPdfDraft = ({String? title, String? description, DateTime? dueAt});

class TaskPdfAnalysisDialog extends StatefulWidget {
  const TaskPdfAnalysisDialog({super.key, required this.analyze});

  final Future<Map<String, dynamic>> Function(
      CancelToken cancel, ValueChanged<String> updateStage) analyze;

  @override
  State<TaskPdfAnalysisDialog> createState() => _TaskPdfAnalysisDialogState();
}

class _TaskPdfAnalysisDialogState extends State<TaskPdfAnalysisDialog> {
  static const _hospitalOffset = Duration(hours: 7);
  final _cancel = CancelToken();
  String _stage = 'Đang chuẩn bị trang đầu…';
  Map<String, dynamic>? _result;
  String? _error;
  DateTime? _dueAt;

  @override
  void initState() {
    super.initState();
    unawaited(_analyze());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _analyze() async {
    try {
      final result = await widget.analyze(_cancel, (stage) {
        if (mounted && !_cancel.isCancelled && stage != _stage) {
          setState(() => _stage = stage);
        }
      });
      if (!mounted || _cancel.isCancelled) return;
      final deadlines = _deadlines(result);
      setState(() {
        _result = result;
        _dueAt = deadlines.length == 1 ? _deadlineDate(deadlines.single) : null;
      });
    } catch (error) {
      if (!mounted || _cancel.isCancelled) return;
      setState(() => _error = switch (error) {
            FormatException(:final message) => message,
            String() => error,
            _ => 'Không thể phân tích PDF. Vui lòng thử lại.',
          });
    }
  }

  List<Map<String, dynamic>> _deadlines(Map<String, dynamic>? result) =>
      (result?['deadline_candidates'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .where((candidate) => _deadlineDate(candidate) != null)
          .toList();

  DateTime? _deadlineDate(Map<String, dynamic> candidate) {
    final date = candidate['date'] as String?;
    if (date == null) return null;
    final before = candidate['relation'] == 'before';
    final time = candidate['time'] as String?;
    final boundary = DateTime.tryParse(
        '${date}T${time ?? (before ? '00:00' : '23:59')}:00Z');
    return boundary
        ?.subtract(_hospitalOffset)
        .subtract(Duration(minutes: before ? 1 : 0));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loading = _result == null && _error == null;
    final title = _result?['title'] as String?;
    final description = _result?['description'] as String?;
    final deadlines = _deadlines(_result);
    final warnings = (_result?['warnings'] as List? ?? []).cast<String>();
    final canApply = title != null || description != null || _dueAt != null;

    return AlertDialog(
      scrollable: true,
      title: Text(switch ((loading, _error)) {
        (true, _) => 'Phân tích công văn PDF',
        (_, String()) => 'Không thể phân tích PDF',
        _ => 'Kết quả phân tích PDF',
      }),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (loading) ...[
              Semantics(
                liveRegion: true,
                child: Text(_stage, style: theme.textTheme.bodyMedium),
              ),
              const SizedBox(height: 16),
              LinearProgressIndicator(
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
                semanticsLabel: 'Tiến độ phân tích PDF',
              ),
            ] else if (_error != null)
              Text(_error!)
            else ...[
              if (title != null) ...[
                Text('Tên công việc', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 16),
              ],
              if (description != null) ...[
                Text('Mô tả', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                Text(description),
                const SizedBox(height: 16),
              ],
              Text('Hạn xử lý', style: theme.textTheme.labelMedium),
              if (deadlines.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Chưa tìm thấy hạn trên trang đầu.'),
                ),
              for (final deadline in deadlines)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(_deadlineLabel(deadline)),
                  trailing: deadlines.length == 1
                      ? null
                      : TextButton(
                          onPressed: () =>
                              setState(() => _dueAt = _deadlineDate(deadline)),
                          child: Text(_dueAt == _deadlineDate(deadline)
                              ? 'Đã chọn'
                              : 'Chọn hạn'),
                        ),
                ),
              if (_dueAt case final dueAt?)
                Text(
                    'Áp dụng hạn ${DateFormat('HH:mm dd/MM/yyyy').format(dueAt.add(_hospitalOffset))}'),
              if (deadlines.length > 1 && _dueAt == null)
                const Text('Chọn mốc cần đưa vào công việc.'),
              for (final warning in warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    warning.replaceFirst(
                        'Đối chiếu câu trích', 'Kiểm tra công văn'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancel.cancel();
            Navigator.of(context).pop();
          },
          child: Text(loading
              ? 'Hủy phân tích'
              : _error != null
                  ? 'Đóng'
                  : 'Bỏ qua'),
        ),
        if (_result != null)
          FilledButton(
            onPressed: canApply && (deadlines.length <= 1 || _dueAt != null)
                ? () => Navigator.of(context).pop(
                    (title: title, description: description, dueAt: _dueAt))
                : null,
            child: const Text('Áp dụng'),
          ),
      ],
    );
  }

  String _deadlineLabel(Map<String, dynamic> candidate) {
    final date = DateTime.tryParse(candidate['date'] as String? ?? '');
    final relation = switch (candidate['relation']) {
      'before' => 'Trước',
      'by' => 'Chậm nhất',
      _ => 'Vào',
    };
    final time = candidate['time'] as String?;
    final dateLabel = date == null ? '' : DateFormat('dd/MM/yyyy').format(date);
    return [relation, if (time != null) time, dateLabel].join(' ');
  }
}
