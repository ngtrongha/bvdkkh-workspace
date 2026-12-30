import 'package:davi/davi.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../shared/widgets/responsive_page_header.dart';

const _dutyPath = '/admin/it-duty';
const _vietnamOffset = Duration(hours: 7);
final _dateFormat = DateFormat('dd/MM/yyyy');
final _timeFormat = DateFormat('HH:mm');
final _dateTimeFormat = DateFormat('dd/MM/yyyy HH:mm');
final _dateKeyFormat = DateFormat('yyyy-MM-dd');

// Keep wall-clock values in UTC containers so browser DST cannot shift a date.
DateTime _vietnamTime(String value) =>
    DateTime.parse(value).toUtc().add(_vietnamOffset);

String _apiTime(DateTime value) =>
    value.subtract(_vietnamOffset).toIso8601String();

DateTime _defaultCompensatoryDate(DateTime start) => DateTime.utc(
    start.year,
    start.month,
    start.day +
        switch (start.weekday) {
          DateTime.friday => 3,
          DateTime.saturday => 2,
          _ => 1,
        });

typedef _Shift = ({
  int id,
  int userId,
  String name,
  DateTime start,
  DateTime end,
  DateTime compensatoryDate,
  bool compensatoryDateAutomatic,
});

typedef _TvToken = ({
  int id,
  String name,
  DateTime createdAt,
  DateTime? lastUsedAt,
});

_TvToken _parseTvToken(Map<String, dynamic> row) {
  final lastUsed = row['last_used_at'] as String?;
  return (
    id: row['id'] as int,
    name: row['name'] as String,
    createdAt: _vietnamTime(row['created_at'] as String),
    lastUsedAt:
        lastUsed == null || lastUsed.isEmpty ? null : _vietnamTime(lastUsed),
  );
}

class ItDutyPage extends StatefulWidget {
  const ItDutyPage({super.key, required this.canConfigure});

  final bool canConfigure;

  @override
  State<ItDutyPage> createState() => _ItDutyPageState();
}

class _ItDutyPageState extends State<ItDutyPage> {
  DateTime? _week;
  DateTime? _requestedWeek;
  List<_Shift> _shifts = [];
  Map<int, String> _staff = {};
  List<_TvToken> _tvTokens = [];
  String _shiftStart = '07:00';
  int _completedLimit = 5;
  bool _busy = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Object?> _request(String method, String path,
      {Object? body, Map<String, dynamic>? query}) async {
    try {
      final response = await getIt<DioClient>().dio.request<dynamic>(
            '$_dutyPath$path',
            data: body,
            queryParameters: query,
            options: Options(method: method),
          );
      if (response.statusCode == 204) return null;
      final result = response.data as Map<String, dynamic>;
      final code = result['code'] as int;
      if (code < 200 || code >= 300) throw _apiError(result, code);
      return result['data'];
    } on DioException catch (error) {
      throw _apiError(error.response?.data, error.response?.statusCode);
    }
  }

  String _apiError(Object? response, int? code) {
    if (code == 409) return 'Nhân viên đã có ca trực trùng giờ.';
    if (code == 401 || code == 403) {
      return 'Bạn không có quyền thực hiện thao tác này.';
    }
    if (response case {'message': final String message} when code == 400) {
      return message;
    }
    return 'Không thể thực hiện thao tác. Vui lòng thử lại.';
  }

  Future<void> _load([DateTime? day]) async {
    setState(() {
      _busy = true;
      _requestedWeek = day;
      _loadError = null;
    });
    try {
      final data = await _request('GET', '', query: {
        if (day != null) 'week': _dateKeyFormat.format(day),
      }) as Map<String, dynamic>;
      final week = DateTime.parse('${data['week_start']}T00:00:00Z');
      final staff = <int, String>{
        for (final user in data['staff'] as List)
          user['id'] as int: user['name'] as String,
      };
      final shifts = (data['shifts'] as List).map<_Shift>((row) {
        final userId = row['user_id'] as int;
        final name = row['name'] as String;
        final compensatoryDate = row['compensatory_date'] as String?;
        return (
          id: row['id'] as int,
          userId: userId,
          name: name.isEmpty ? staff[userId] ?? 'Tài khoản #$userId' : name,
          start: _vietnamTime(row['starts_at'] as String),
          end: _vietnamTime(row['ends_at'] as String),
          compensatoryDate: compensatoryDate == null || compensatoryDate.isEmpty
              ? _defaultCompensatoryDate(
                  _vietnamTime(row['starts_at'] as String))
              : DateTime.parse('${compensatoryDate}T00:00:00Z'),
          compensatoryDateAutomatic:
              row['compensatory_date_automatic'] as bool? ??
                  (compensatoryDate == null || compensatoryDate.isEmpty),
        );
      }).toList();
      final tvTokens = ((data['tv_tokens'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(_parseTvToken)
          .toList();
      if (!mounted) return;
      setState(() {
        _week = week;
        _shifts = shifts;
        _staff = staff;
        _tvTokens = tvTokens;
        _shiftStart = data['shift_start'] as String;
        _completedLimit = data['completed_limit'] as int;
      });
    } catch (error) {
      if (mounted) setState(() => _loadError = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) => error is String
      ? error
      : 'Dữ liệu lịch trực không khả dụng. Vui lòng thử lại.';

  void _notice(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Hủy')),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Xác nhận'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _editShift([_Shift? shift]) async {
    final week = _week!;
    final now = DateTime.now().toUtc().add(_vietnamOffset);
    final day =
        now.isBefore(week) || !now.isBefore(week.add(const Duration(days: 7)))
            ? week
            : now;
    final clock = _shiftStart.split(':').map(int.parse).toList();
    final start = shift?.start ??
        DateTime.utc(day.year, day.month, day.day, clock[0], clock[1]);
    final staff = {..._staff};
    if (shift != null) staff.putIfAbsent(shift.userId, () => shift.name);
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ShiftDialog(
        staff: staff,
        userId: shift?.userId,
        start: start,
        end: shift?.end ?? start.add(const Duration(days: 1)),
        compensatoryDate: shift == null || shift.compensatoryDateAutomatic
            ? null
            : shift.compensatoryDate,
        save: (userId, start, end, compensatoryDate) async {
          await _request(
            shift == null ? 'POST' : 'PUT',
            shift == null ? '/shifts' : '/shifts/${shift.id}',
            body: {
              'user_id': userId,
              'starts_at': _apiTime(start),
              'ends_at': _apiTime(end),
              'compensatory_date': compensatoryDate == null
                  ? ''
                  : _dateKeyFormat.format(compensatoryDate),
            },
          );
        },
      ),
    );
    if (saved == true && mounted) await _load(week);
  }

  Future<void> _deleteShift(_Shift shift) async {
    if (!await _confirm('Xóa ca trực?',
        '${shift.name} · ${_dateTimeFormat.format(shift.start)} – ${_dateTimeFormat.format(shift.end)}')) {
      return;
    }
    if (!mounted) return;
    await _change(() async {
      await _request('DELETE', '/shifts/${shift.id}');
      if (mounted) await _load(_week);
    });
  }

  Future<void> _change(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) _notice(_message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectWeek() async {
    final day = await _pickDate(context, _week!);
    if (day != null && mounted) await _load(day);
  }

  Future<void> _saveSettings(String start, int limit) => _change(() async {
        await _request('PUT', '/settings', body: {
          'shift_start': start,
          'completed_limit': limit,
        });
        if (!mounted) return;
        setState(() {
          _shiftStart = start;
          _completedLimit = limit;
        });
        _notice('Đã lưu cấu hình.');
      });

  Future<void> _createTvToken() async {
    final name = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CreateTvTokenDialog(),
    );
    if (name == null || !mounted) return;
    Map<String, dynamic>? result;
    await _change(() async {
      result = await _request('POST', '/tv-tokens', body: {
        'name': name.trim(),
      }) as Map<String, dynamic>;
    });
    if (!mounted || result == null) return;
    final created = _parseTvToken(result!);
    final token = result!['token'] as String;
    setState(() => _tvTokens = [..._tvTokens, created]);
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Mã truy cập TV · ${created.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Mã chỉ hiện một lần. Thêm mã này không ảnh hưởng các TV đang hoạt động.'),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: Theme.of(dialog).colorScheme.outlineVariant),
              ),
              child: SelectableText(
                token,
                style: AppDesignTokens.mono(
                  Theme.of(dialog).colorScheme.onSurface,
                  size: 13,
                  weight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Đóng')),
          FilledButton.icon(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: token));
                if (mounted) _notice('Đã sao chép mã TV.');
              } catch (_) {
                if (mounted) _notice('Chọn và sao chép mã trong hộp thoại.');
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Sao chép'),
          ),
        ],
      ),
    );
  }

  Future<void> _revokeTvToken(_TvToken item) async {
    if (!await _confirm(
      'Thu hồi mã TV?',
      'Màn hình "${item.name}" sẽ mất quyền xem dữ liệu. Các TV khác vẫn hoạt động bình thường.',
    )) {
      return;
    }
    if (!mounted) return;
    await _change(() async {
      await _request('DELETE', '/tv-tokens/${item.id}');
      if (!mounted) return;
      setState(() {
        _tvTokens = _tvTokens.where((row) => row.id != item.id).toList();
      });
      _notice('Đã thu hồi mã TV ${item.name}.');
    });
  }

  Future<void> _revokeAllTvTokens() async {
    if (!await _confirm(
      'Thu hồi tất cả mã TV?',
      'Toàn bộ ${_tvTokens.length} TV đang kết nối sẽ mất quyền xem dữ liệu.',
    )) {
      return;
    }
    if (!mounted) return;
    await _change(() async {
      await _request('DELETE', '/tv-token');
      if (!mounted) return;
      setState(() => _tvTokens = []);
      _notice('Đã thu hồi tất cả mã truy cập TV.');
    });
  }

  Future<void> _openTv() async {
    try {
      if (await launchUrl(Uri.base.resolve('/support-tv'),
          webOnlyWindowName: '_blank')) {
        return;
      }
    } catch (_) {
      // A browser may block opening another window.
    }
    if (mounted) _notice('Mở đường dẫn /support-tv để xem TV.');
  }

  Widget _shiftActions(_Shift shift) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Sửa ca của ${shift.name}',
            onPressed: _busy ? null : () => _editShift(shift),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Xóa ca của ${shift.name}',
            onPressed: _busy ? null : () => _deleteShift(shift),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      );

  Widget _shiftTable() => AppTable(
        child: Davi<_Shift>(
          DaviModel<_Shift>(
            rows: _shifts,
            columns: [
              DaviColumn(
                id: 'staff',
                name: 'Nhân viên',
                width: 250,
                grow: 1,
                dataComparator: (_, __, a, b) => a.name.compareTo(b.name),
                cellWidget: (params) => Text(params.data.name),
              ),
              DaviColumn(
                id: 'start',
                name: 'Bắt đầu · UTC+7',
                width: 210,
                cellWidget: (params) => Text(
                  _dateTimeFormat.format(params.data.start),
                  style: const TextStyle(fontFeatures: AppDesignTokens.tabular),
                ),
                dataComparator: (_, __, a, b) => a.start.compareTo(b.start),
              ),
              DaviColumn(
                id: 'end',
                name: 'Kết thúc · UTC+7',
                width: 210,
                cellWidget: (params) => Text(
                  _dateTimeFormat.format(params.data.end),
                  style: const TextStyle(fontFeatures: AppDesignTokens.tabular),
                ),
                dataComparator: (_, __, a, b) => a.end.compareTo(b.end),
              ),
              DaviColumn(
                id: 'compensatory_date',
                name: 'Nghỉ bù trực',
                width: 160,
                cellWidget: (params) => Text(
                  _dateFormat.format(params.data.compensatoryDate),
                  style: const TextStyle(fontFeatures: AppDesignTokens.tabular),
                ),
                dataComparator: (_, __, a, b) =>
                    a.compensatoryDate.compareTo(b.compensatoryDate),
              ),
              DaviColumn(
                id: 'actions',
                name: 'Thao tác',
                width: 125,
                sortable: false,
                cellFocusTraversalEnabled: true,
                cellWidget: (params) => _shiftActions(params.data),
              ),
            ],
          ),
          visibleRowsCount: _shifts.isEmpty ? 1 : _shifts.length,
          columnWidthBehavior: ColumnWidthBehavior.scrollable,
          semanticsEnabled: true,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final week = _week;
    final loadError = _loadError;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: context.pagePadding,
        children: [
          const ResponsivePageHeader(
            title: 'Lịch trực IT',
            subtitle: 'Thứ Hai đến Chủ nhật · Giờ Việt Nam (UTC+7)',
          ),
          if (_busy) const LinearProgressIndicator(),
          if (loadError != null)
            ListTile(
              title: Text(loadError),
              trailing: TextButton(
                  onPressed: _busy ? null : () => _load(_requestedWeek),
                  child: const Text('Thử lại')),
            ),
          if (week != null) ...[
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                IconButton(
                  tooltip: 'Tuần trước',
                  onPressed: _busy
                      ? null
                      : () => _load(week.subtract(const Duration(days: 7))),
                  icon: const Icon(Icons.chevron_left),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _selectWeek,
                  icon: const Icon(Icons.date_range_rounded),
                  label: Text(
                    '${_dateFormat.format(week)} – ${_dateFormat.format(week.add(const Duration(days: 6)))}',
                    style:
                        const TextStyle(fontFeatures: AppDesignTokens.tabular),
                  ),
                ),
                IconButton(
                  tooltip: 'Tuần sau',
                  onPressed: _busy
                      ? null
                      : () => _load(week.add(const Duration(days: 7))),
                  icon: const Icon(Icons.chevron_right),
                ),
                TextButton(
                    onPressed: _busy ? null : () => _load(),
                    child: const Text('Tuần này')),
                FilledButton.icon(
                  onPressed:
                      _busy || _staff.isEmpty ? null : () => _editShift(),
                  icon: const Icon(Icons.add),
                  label: const Text('Thêm ca'),
                ),
                OutlinedButton.icon(
                  onPressed: _openTv,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Mở TV Hỗ trợ IT'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_staff.isEmpty)
              const Text(
                  'Chưa có nhân viên nào được bật tùy chọn tham gia trực IT trong quản lý người dùng.'),
            if (_shifts.isEmpty) const ListTile(title: Text('Chưa phân lịch')),
            if (context.isDesktop)
              _shiftTable()
            else
              for (final shift in _shifts)
                Card(
                  child: ListTile(
                    title: Text(shift.name),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '${_dateTimeFormat.format(shift.start)} → ${_dateTimeFormat.format(shift.end)}'),
                        Text(
                            'Nghỉ bù trực: ${_dateFormat.format(shift.compensatoryDate)}'),
                      ],
                    ),
                    trailing: _shiftActions(shift),
                  ),
                ),
            if (widget.canConfigure) ...[
              const SizedBox(height: 20),
              Card(
                child: ExpansionTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('Cấu hình ca trực và màn hình TV'),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  childrenPadding: const EdgeInsets.all(16),
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final parts = _shiftStart
                                      .split(':')
                                      .map(int.parse)
                                      .toList();
                                  final time = await _pickTime(
                                      context,
                                      TimeOfDay(
                                          hour: parts[0], minute: parts[1]));
                                  if (time != null && mounted) {
                                    await _saveSettings(
                                        _timeFormat.format(DateTime.utc(2000, 1,
                                            1, time.hour, time.minute)),
                                        _completedLimit);
                                  }
                                },
                          icon: const Icon(Icons.schedule),
                          label: Text('Giờ vào ca mặc định · $_shiftStart'),
                        ),
                        AppDropdown<AppDropdownItem<int>>(
                          key: ValueKey(_completedLimit),
                          width: 220,
                          initialItem: AppDropdownItem(
                              value: _completedLimit,
                              label: '$_completedLimit dòng hoàn thành'),
                          items: [
                            for (var limit = 5; limit <= 10; limit++)
                              AppDropdownItem(
                                  value: limit,
                                  label: '$limit dòng hoàn thành'),
                          ],
                          onChanged: _busy
                              ? null
                              : (item) {
                                  if (item != null &&
                                      item.value != _completedLimit) {
                                    _saveSettings(_shiftStart, item.value);
                                  }
                                },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Màn hình TV đã cấp quyền (${_tvTokens.length})',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                        fontFeatures: AppDesignTokens.tabular),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Không giới hạn số lượng TV. Cấp thêm mã không ngắt kết nối các TV hiện tại',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _busy ? null : _createTvToken,
                                icon: const Icon(Icons.add),
                                label: const Text('Thêm mã TV'),
                              ),
                              if (_tvTokens.isNotEmpty)
                                TextButton(
                                  onPressed:
                                      _busy ? null : _revokeAllTvTokens,
                                  child: const Text('Thu hồi tất cả'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_tvTokens.isEmpty)
                      Text(
                        'Chưa có mã TV nào đang hoạt động',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      )
                    else
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color:
                                Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < _tvTokens.length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              ListTile(
                                leading: const Icon(Icons.tv_outlined, size: 18),
                                title: Text(_tvTokens[i].name),
                                subtitle: Text(
                                  'Tạo lúc ${_dateTimeFormat.format(_tvTokens[i].createdAt)} · ${_tvTokens[i].lastUsedAt == null ? 'Chưa kết nối' : 'Kết nối gần nhất ${_dateTimeFormat.format(_tvTokens[i].lastUsedAt!)}'}',
                                  style: const TextStyle(
                                      fontFeatures: AppDesignTokens.tabular),
                                ),
                                trailing: IconButton(
                                  tooltip: 'Thu hồi ${_tvTokens[i].name}',
                                  onPressed: _busy
                                      ? null
                                      : () => _revokeTvToken(_tvTokens[i]),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

Future<DateTime?> _pickDate(BuildContext context, DateTime value) =>
    showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(value.year - 20),
      lastDate: DateTime(value.year + 20, 12, 31),
      locale: const Locale('vi'),
    );

Future<TimeOfDay?> _pickTime(BuildContext context, TimeOfDay value) =>
    showTimePicker(
      context: context,
      initialTime: value,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );

class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog(
      {required this.staff,
      required this.userId,
      required this.start,
      required this.end,
      required this.compensatoryDate,
      required this.save});

  final Map<int, String> staff;
  final int? userId;
  final DateTime start;
  final DateTime end;
  final DateTime? compensatoryDate;
  final Future<void> Function(int, DateTime, DateTime, DateTime?) save;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  late int? _userId = widget.userId;
  late DateTime _start = widget.start;
  late DateTime _end = widget.end;
  late DateTime? _compensatoryDate = widget.compensatoryDate;
  String? _error;
  bool _saving = false;

  Future<void> _save() async {
    if (!_end.isAfter(_start)) {
      setState(() => _error = 'Giờ kết thúc phải sau giờ bắt đầu.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_userId!, _start, _end, _compensatoryDate);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is String ? error : 'Không thể lưu ca trực.';
          _saving = false;
        });
      }
    }
  }

  void _changeStartDate(DateTime value) {
    _start = value;
    if (widget.userId == null) {
      _end = DateTime.utc(
          value.year, value.month, value.day + 1, _end.hour, _end.minute);
    }
  }

  Widget _dateAndTime(
    String label,
    DateTime value,
    ValueChanged<DateTime> update, {
    ValueChanged<DateTime>? updateDate,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () async {
                        final date = await _pickDate(context, value);
                        if (date != null && mounted) {
                          setState(() => (updateDate ?? update)(DateTime.utc(
                              date.year,
                              date.month,
                              date.day,
                              value.hour,
                              value.minute)));
                        }
                      },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(_dateFormat.format(value)),
              ),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () async {
                        final time = await _pickTime(
                            context, TimeOfDay.fromDateTime(value));
                        if (time != null && mounted) {
                          setState(() => update(DateTime.utc(value.year,
                              value.month, value.day, time.hour, time.minute)));
                        }
                      },
                icon: const Icon(Icons.schedule),
                label: Text(_timeFormat.format(value)),
              ),
            ],
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          scrollable: true,
          title: Text(widget.userId == null ? 'Thêm ca trực' : 'Sửa ca trực'),
          content: SizedBox(
            width: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppDropdown<AppDropdownItem<int>>.search(
                  initialItem: _userId == null
                      ? null
                      : AppDropdownItem(
                          value: _userId!, label: widget.staff[_userId]!),
                  hintText: 'Nhân viên',
                  items: [
                    for (final person in widget.staff.entries)
                      AppDropdownItem(value: person.key, label: person.value),
                  ],
                  onChanged: _saving
                      ? null
                      : (item) => setState(() => _userId = item?.value),
                ),
                const SizedBox(height: 16),
                _dateAndTime(
                  'Bắt đầu · UTC+7',
                  _start,
                  (value) => _start = value,
                  updateDate: _changeStartDate,
                ),
                const SizedBox(height: 8),
                _dateAndTime('Kết thúc · UTC+7', _end, (value) => _end = value),
                const SizedBox(height: 16),
                Text('Ngày nghỉ bù',
                    style: Theme.of(context).textTheme.titleSmall),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('compensatory-date'),
                      onPressed: _saving
                          ? null
                          : () async {
                              final date = await _pickDate(
                                  context,
                                  _compensatoryDate ??
                                      _defaultCompensatoryDate(_start));
                              if (date != null && mounted) {
                                setState(() => _compensatoryDate = DateTime.utc(
                                    date.year, date.month, date.day));
                              }
                            },
                      icon: const Icon(Icons.event_available_outlined),
                      label: Text(_dateFormat.format(_compensatoryDate ??
                          _defaultCompensatoryDate(_start))),
                    ),
                    TextButton(
                      onPressed: _saving || _compensatoryDate == null
                          ? null
                          : () => setState(() => _compensatoryDate = null),
                      child: const Text('Dùng ngày mặc định'),
                    ),
                  ],
                ),
                Text(_compensatoryDate == null
                    ? 'Tự động: trực T6, T7 nghỉ bù Thứ 2; các ngày khác nghỉ bù hôm sau.'
                    : 'Ngày nghỉ bù đã điều chỉnh.'),
                if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(error,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('Hủy')),
            FilledButton(
              onPressed: _saving || _userId == null ? null : _save,
              child: Text(_saving ? 'Đang lưu…' : 'Lưu ca'),
            ),
          ],
        ),
      );
}

class _CreateTvTokenDialog extends StatefulWidget {
  const _CreateTvTokenDialog();

  @override
  State<_CreateTvTokenDialog> createState() => _CreateTvTokenDialogState();
}

class _CreateTvTokenDialogState extends State<_CreateTvTokenDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Thêm mã truy cập TV'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'Tên màn hình TV',
              hintText: 'Ví dụ: TV Phòng CNTT, TV Sảnh',
              helperText: 'Để trống để hệ thống tự đặt tên',
            ),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text),
            child: const Text('Cấp mã'),
          ),
        ],
      );
}
