import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/support_ticket_model.dart';

const _text = AppColors.lightTextPrimary;
const _muted = AppColors.lightTextSecondary;
const _teal = Color(0xFF0F766E);
const _amber = Color(0xFF92400E);
const _green = Color(0xFF166534);
const _blue = Color(0xFF075985);
const _urgent = Color(0xFFB91C1C);
const _warningEdge = Color(0xFFD97706);
const _overdueEdge = Color(0xFFDC2626);
const _deadlineWarning = Duration(days: 1);
final _dateFormat = DateFormat('dd/MM/yyyy');
final _timestampFormat = DateFormat('HH:mm, dd/MM/yyyy');

class SupportTvPage extends StatefulWidget {
  const SupportTvPage({super.key, this.fetch, this.now});

  final Future<Map<String, dynamic>> Function(String, CancelToken)? fetch;
  final DateTime Function()? now;

  @override
  State<SupportTvPage> createState() => _SupportTvPageState();
}

class _SupportTvPageState extends State<SupportTvPage> {
  static const _storage = FlutterSecureStorage();
  static const _storageKey = 'support_tv_read_token';
  final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 4),
    followRedirects: false,
  ));
  final _code = TextEditingController();
  final _useStorage = kIsWeb && Uri.base.scheme == 'https';
  Future<void> _storageWork = Future.value();
  late final Timer _poll;
  Timer? _clock;
  CancelToken? _request;
  String? _token;
  String? _storedToken;
  String? _setupError;
  bool _restoring = true;
  bool _offline = false;
  bool _tickerPaused = false;
  Duration _offset = Duration.zero;
  _Snapshot? _snapshot;
  DateTime? _rotationStart;

  DateTime get _wallTime => (widget.now ?? DateTime.now)().toUtc();
  DateTime get _now => _wallTime.add(_offset);

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
    _scheduleClock();
  }

  void _scheduleClock() {
    _clock = Timer(
      Duration(milliseconds: 1000 - _now.millisecond),
      () {
        setState(_expire);
        _scheduleClock();
      },
    );
  }

  Future<void> _restore() async {
    String? saved;
    try {
      if (_useStorage) saved = await _storage.read(key: _storageKey);
    } catch (_) {
      // The screen still works with a credential held in this tab.
    }
    if (!mounted) return;
    setState(() {
      _restoring = false;
      _storedToken = _token = saved;
    });
    unawaited(_refresh());
  }

  void _persist(String? token) {
    if (!_useStorage || _storedToken == token) return;
    _storedToken = token;
    _storageWork = _storageWork.then((_) async {
      try {
        if (token == null) {
          await _storage.delete(key: _storageKey);
        } else {
          await _storage.write(key: _storageKey, value: token);
        }
      } catch (_) {
        // Web storage can be disabled by browser policy.
      }
    });
  }

  void _submit() {
    final token = _code.text.trim();
    if (token.isEmpty) return;
    setState(() {
      _token = token;
      _setupError = null;
    });
    _code.clear();
    unawaited(_refresh());
  }

  void _forget({String? message}) {
    _request?.cancel();
    _request = null;
    _persist(null);
    setState(() {
      _token = null;
      _snapshot = null;
      _offline = false;
      _rotationStart = null;
      _setupError = message;
    });
  }

  void _expire() => _snapshot?.expire(_now);

  Future<Map<String, dynamic>> _fetch(String token, CancelToken cancel) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/support-tv',
      options: Options(headers: {'Authorization': 'Bearer $token'}),
      cancelToken: cancel,
    );
    return response.data!['data'] as Map<String, dynamic>;
  }

  Future<void> _refresh() async {
    final token = _token;
    if (token == null || _request != null) return;
    final cancel = _request = CancelToken();
    final requestedAt = _wallTime;
    try {
      final data = await (widget.fetch ?? _fetch)(token, cancel);
      final snapshot = _Snapshot.fromJson(data);
      if (!mounted || _request != cancel) return;
      setState(() {
        // Age the snapshot from request start so a slow reply cannot revive an old day.
        _offset = snapshot.serverTime.difference(requestedAt);
        _snapshot = snapshot;
        _expire();
        _offline = false;
        _rotationStart ??= _wallTime;
      });
      _clock?.cancel();
      _scheduleClock();
      _persist(token);
    } catch (error) {
      if (!mounted || _request != cancel) return;
      final status = error is DioException ? error.response?.statusCode : null;
      if (status == 401 || status == 403) {
        _forget(message: 'Mã truy cập đã hết hiệu lực. Nhập mã TV mới.');
      } else {
        setState(() {
          _offline = true;
          _expire();
        });
      }
    } finally {
      if (_request == cancel) _request = null;
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _poll.cancel();
    _clock?.cancel();
    _code.dispose();
    _dio.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = _hospitalTime(_now);
    final rotation = _rotationStart == null
        ? 0
        : (_wallTime.difference(_rotationStart!).inSeconds ~/ 12)
            .clamp(0, 1 << 30);
    return Scaffold(
      backgroundColor: AppColors.lightSurfaceDark,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final scale = math
              .min(box.maxWidth / 1280, box.maxHeight / 720)
              .clamp(0.82, 2.0);
          final compact = box.maxWidth < 880 ||
              MediaQuery.textScalerOf(context).scale(16) > 21;
          final header = _header(now, rotation, scale, compact);
          final gap = SizedBox(height: 8 * scale);
          if (compact && _snapshot != null) {
            return SingleChildScrollView(
              padding: EdgeInsets.all(10 * scale),
              child: Column(
                children: [header, gap, _dashboard(scale, true)],
              ),
            );
          }
          return Padding(
            padding: EdgeInsets.all(10 * scale),
            child: Column(
              children: [
                header,
                gap,
                Expanded(
                  child: switch ((_restoring, _token, _snapshot, _offline)) {
                    (true, _, _, _) =>
                      const Center(child: CircularProgressIndicator()),
                    (_, null, _, _) => _setup(),
                    (_, _, null, true) => Center(
                        child: FilledButton.icon(
                          onPressed: _refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Kết nối lại'),
                        ),
                      ),
                    (_, _, null, false) =>
                      const Center(child: CircularProgressIndicator()),
                    _ => _dashboard(scale, false),
                  },
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _header(DateTime now, int rotation, double scale, bool compact) {
    final brand = Row(
      children: [
        Image.asset(
          'assets/images/logo.jpg',
          width: 58 * scale,
          height: 58 * scale,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        SizedBox(width: 12 * scale),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('BỆNH VIỆN ĐA KHOA KHÁNH HÒA', 18 * scale,
                  weight: FontWeight.w600, maxLines: 2),
              SizedBox(height: 3 * scale),
              _label('ĐIỀU PHỐI CNTT', 17 * scale,
                  color: _muted, weight: FontWeight.w600),
            ],
          ),
        ),
      ],
    );
    final schedule =
        _snapshot == null ? null : _todayDuty(now, rotation, scale);
    final clock = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _label(_hour(now), (compact ? 30 : 39) * scale,
            weight: FontWeight.w600),
        _label(_dayLabel(now), 14 * scale,
            color: _muted, weight: FontWeight.w600),
        if (_token != null)
          _label(
            _offline
                ? 'Mất kết nối'
                : _snapshot == null
                    ? 'Đang kết nối'
                    : 'Đang cập nhật',
            10 * scale,
            color: _offline ? _urgent : _green,
            weight: FontWeight.w700,
          ),
      ],
    );
    final options = _token == null
        ? null
        : PopupMenuButton<String>(
            tooltip: 'Tùy chọn TV',
            iconColor: _muted,
            onSelected: (value) {
              if (value == 'toggle-ticker') {
                setState(() => _tickerPaused = !_tickerPaused);
              } else {
                _forget();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                enabled: false,
                child: Text('F11 để bật hoặc thoát toàn màn hình'),
              ),
              if (_snapshot != null)
                PopupMenuItem(
                  value: 'toggle-ticker',
                  child: Text(
                    _tickerPaused ? 'Bật chữ chạy' : 'Tắt chữ chạy',
                  ),
                ),
              const PopupMenuItem(
                value: 'forget',
                child: Text('Xóa mã truy cập trên TV'),
              ),
            ],
          );
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12 * scale,
        vertical: 8 * scale,
      ),
      decoration: BoxDecoration(
        color: AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.lightBorderLight),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(child: brand),
                  if (options != null) options,
                ]),
                if (schedule != null) ...[
                  SizedBox(height: 4 * scale),
                  schedule,
                ],
                Align(alignment: Alignment.centerRight, child: clock),
              ],
            )
          : Row(
              children: [
                Expanded(flex: 43, child: brand),
                if (schedule != null) Expanded(flex: 36, child: schedule),
                SizedBox(width: 18 * scale),
                Expanded(flex: 19, child: clock),
                if (options != null) options,
              ],
            ),
    );
  }

  Widget _todayDuty(DateTime now, int rotation, double scale) {
    final snapshot = _snapshot!;
    final today = _dateKey(now);
    final instant = _now;
    final active =
        snapshot.shifts.where((shift) => shift.isActive(instant)).toList();
    final shifts = active.isNotEmpty
        ? active
        : snapshot.shifts
            .where((shift) => _dateKey(_hospitalTime(shift.starts)) == today)
            .toList();
    shifts.sort((a, b) => a.starts.compareTo(b.starts));
    final shift = shifts.isEmpty ? null : shifts[rotation % shifts.length];
    final name = shift == null
        ? 'Chưa phân lịch'
        : shift.name.isEmpty
            ? 'Chưa ghi nhận tên'
            : shift.name;
    final leaves = snapshot.compensatoryLeaves
        .where((leave) => leave.date == today)
        .map((leave) => leave.name)
        .toSet()
        .toList();
    final leave = 'Nghỉ bù: ${leaves.isEmpty ? 'Không có' : leaves.join(', ')}';
    final displayedLeave =
        leaves.isEmpty ? leave : 'Nghỉ bù: ${leaves[rotation % leaves.length]}';
    return Container(
      padding:
          EdgeInsets.symmetric(horizontal: 12 * scale, vertical: 5 * scale),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('LỊCH TRỰC HÔM NAY', 17 * scale,
              color: _teal, weight: FontWeight.w800, maxLines: 2),
          Tooltip(
            message: '$name · $leave',
            child: _label('$name · $displayedLeave', 14 * scale,
                weight: FontWeight.w600, maxLines: 2),
          ),
          if (shift != null)
            Wrap(
              spacing: 4 * scale,
              children: [
                _label('${_timestamp(shift.starts)} →', 13 * scale,
                    color: _muted),
                _label(_timestamp(shift.ends), 13 * scale, color: _muted),
              ],
            ),
        ],
      ),
    );
  }

  Widget _setup() {
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.tv, color: _teal, size: 56),
              const SizedBox(height: 20),
              const Text(
                'Kết nối màn hình TV',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _text, fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                'Nhập mã TV do quản trị viên cấp. Nhấn F11 trong Chrome hoặc Edge để xem toàn màn hình.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted, fontSize: 16),
              ),
              if (!_useStorage) ...[
                const SizedBox(height: 10),
                const Text(
                  'Nhập lại mã khi tải lại hoặc mở lại trang.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _muted),
                ),
              ],
              const SizedBox(height: 24),
              TextField(
                controller: _code,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                style: const TextStyle(color: _text),
                decoration: InputDecoration(
                  labelText: 'Mã truy cập TV',
                  errorText: _setupError,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _submit,
                child: const Text('Kết nối TV'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dashboard(double scale, bool compact) {
    final snapshot = _snapshot!;
    final active = [
      ...snapshot.active.where((ticket) => ticket.status == 'in_progress'),
      ...snapshot.active.where((ticket) => ticket.status != 'in_progress'),
    ];
    final instant = _now;
    final gap = 8 * scale;
    Widget activeList({bool shrinkWrap = false}) => ListView.separated(
          primary: false,
          shrinkWrap: shrinkWrap,
          physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
          itemCount: active.length,
          separatorBuilder: (_, __) => SizedBox(height: gap),
          itemBuilder: (_, index) =>
              _activeCard(active[index], instant, scale, compact: true),
        );
    final cards = active.isEmpty
        ? Center(
            child: _label('Không có công việc đang xử lý', 17 * scale,
                color: _muted, maxLines: null),
          )
        : compact
            ? activeList(shrinkWrap: true)
            : LayoutBuilder(
                builder: (context, box) {
                  if (box.maxHeight < 305 * scale) return activeList();
                  return _ActiveColumns(
                    key: ValueKey(Object.hashAll(
                        active.map((ticket) => (ticket.kind, ticket.id)))),
                    count: active.length,
                    gap: gap,
                    item: (index) => _activeCard(active[index], instant, scale),
                  );
                },
              );
    final panel = Container(
      padding: EdgeInsets.all(gap),
      decoration: BoxDecoration(
        color: AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.lightBorderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.support_agent_outlined, size: 28 * scale, color: _teal),
            SizedBox(width: gap),
            Flexible(
              child: _label('Đang xử lý', 25 * scale,
                  color: _teal, weight: FontWeight.w800),
            ),
            SizedBox(width: gap),
            _StatusPill(
              text: '${active.length}',
              color: _teal,
              fontSize: 19 * scale,
            ),
          ]),
          SizedBox(height: gap),
          if (compact) cards else Expanded(child: cards),
        ],
      ),
    );
    return Column(
      children: [
        if (compact) panel else Expanded(child: panel),
        SizedBox(height: gap),
        _ticketTicker('Chờ nhận', 'Không có công việc chờ tiếp nhận', _amber,
            snapshot.waiting, instant, scale, compact,
            paused: _tickerPaused),
        SizedBox(height: gap / 2),
        _ticketTicker('Vừa hoàn thành', 'Chưa có công việc hoàn thành hôm nay',
            _green, snapshot.completed, instant, scale, compact,
            paused: _tickerPaused, completed: true),
      ],
    );
  }
}

class _ActiveColumns extends StatefulWidget {
  const _ActiveColumns({
    super.key,
    required this.count,
    required this.gap,
    required this.item,
  });

  final int count;
  final double gap;
  final Widget Function(int) item;

  @override
  State<_ActiveColumns> createState() => _ActiveColumnsState();
}

class _ActiveColumnsState extends State<_ActiveColumns> {
  static const _rowsPerColumn = 5;
  final _controller = PageController(viewportFraction: .5, keepPage: false);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.count > 2 * _rowsPerColumn) {
      _timer = Timer.periodic(const Duration(seconds: 8), (_) {
        if (!_controller.hasClients ||
            !_controller.position.hasContentDimensions) {
          return;
        }
        final next = _controller.page!.round() + 1;
        if (MediaQuery.disableAnimationsOf(context)) {
          _controller.jumpToPage(next);
        } else {
          unawaited(_controller.animateToPage(next,
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOut));
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cycles = widget.count > 2 * _rowsPerColumn;
    return PageView.builder(
      controller: _controller,
      padEnds: false,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: cycles ? null : 2,
      itemBuilder: (context, column) => Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.gap / 2),
        child: Column(
          children: [
            for (var row = 0; row < _rowsPerColumn; row++) ...[
              if (row > 0) SizedBox(height: widget.gap),
              Expanded(
                child: cycles || column * _rowsPerColumn + row < widget.count
                    ? widget
                        .item((column * _rowsPerColumn + row) % widget.count)
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _activeCard(_Ticket ticket, DateTime now, double scale,
    {bool compact = false}) {
  final assigned = ticket.status == 'assigned';
  final statusColor = assigned ? _blue : _teal;
  final deadline = ticket.deadline(now);
  final metadata = [
    ticket.assignee,
    if (assigned && ticket.assigned != null)
      'Tiếp nhận ${_timestamp(ticket.assigned!)}',
    if (!assigned)
      ticket.started == null
          ? 'Chưa rõ giờ bắt đầu'
          : 'Bắt đầu ${_timestamp(ticket.started!)}',
  ].join(' · ');
  final accent = deadline?.edge ?? (ticket.urgent ? _overdueEdge : statusColor);
  final fill = ticket.urgent ? _overdueEdge : accent;
  final Widget? due = deadline == null
      ? null
      : deadline.edge == null
          ? _label(deadline.text, 14 * scale, color: _muted)
          : _StatusPill(
              text: deadline.text,
              color: deadline.textColor,
              fontSize: 13 * scale);
  final metadataLabel =
      _label(metadata, 14 * scale, color: _muted, maxLines: compact ? 2 : 1);
  return Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: fill.withValues(alpha: .08),
      border: Border.all(color: accent.withValues(alpha: .24)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Stack(
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          left: 0,
          width: 6 * scale,
          child: ColoredBox(color: accent),
        ),
        Padding(
          padding:
              EdgeInsets.fromLTRB(16 * scale, 4 * scale, 8 * scale, 4 * scale),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                  child: Tooltip(
                    message: ticket.displayTitle,
                    child: _label(ticket.displayTitle, 18 * scale,
                        weight: FontWeight.w800, maxLines: compact ? 3 : 1),
                  ),
                ),
                SizedBox(width: 6 * scale),
                if (ticket.urgent) ...[
                  _StatusPill(
                      text: 'Khẩn', color: _urgent, fontSize: 12 * scale),
                  SizedBox(width: 4 * scale),
                ],
                _StatusPill(
                  text: assigned ? 'Đã nhận' : 'Đang xử lý',
                  color: statusColor,
                  fontSize: 12 * scale,
                ),
              ]),
              SizedBox(height: 3 * scale),
              Tooltip(message: metadata, child: metadataLabel),
              if (due != null) ...[
                SizedBox(height: 2 * scale),
                Align(alignment: Alignment.centerLeft, child: due),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _ticketTicker(String title, String empty, Color color,
    List<_Ticket> tickets, DateTime now, double scale, bool compact,
    {required bool paused, bool completed = false}) {
  final gap = 8 * scale;
  final fontSize = 16 * scale;
  return Container(
    padding: EdgeInsets.all(4 * scale),
    decoration: BoxDecoration(
      color: Color.alphaBlend(
          color.withValues(alpha: .05), AppColors.lightSurface),
      border: Border.all(color: color.withValues(alpha: .18)),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      children: [
        SizedBox(
          width: (compact ? 95 : 170) * scale,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: gap, vertical: 4 * scale),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .13),
              borderRadius: BorderRadius.circular(6),
            ),
            child: _label(title, (compact ? 13 : 17) * scale,
                color: color, weight: FontWeight.w800, maxLines: 2),
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: tickets.isEmpty
              ? _label(empty, fontSize, color: _muted)
              : _Marquee(
                  paused: paused,
                  speed: 52 * scale,
                  gap: 24 * scale,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, ticket) in tickets.indexed) ...[
                        if (index > 0)
                          _label('   •   ', fontSize, color: color),
                        if (!completed && ticket.urgent) ...[
                          _StatusPill(
                              text: 'Khẩn',
                              color: _urgent,
                              fontSize: 12 * scale),
                          SizedBox(width: gap / 2),
                        ],
                        _label(
                            ticket.displayTitle.replaceAll(RegExp(r'\s+'), ' '),
                            fontSize,
                            weight: FontWeight.w600),
                        if (completed)
                          _label(
                              ' · ${ticket.assignee} · ${_timestamp(ticket.ended!)}',
                              fontSize,
                              color: _muted)
                        else if (ticket.deadline(now) case final deadline?) ...[
                          SizedBox(width: gap / 2),
                          _label(deadline.text, fontSize,
                              color: deadline.textColor,
                              weight: FontWeight.w700),
                        ],
                      ],
                    ],
                  ),
                ),
        ),
      ],
    ),
  );
}

class _Marquee extends StatefulWidget {
  const _Marquee({
    required this.child,
    required this.speed,
    required this.gap,
    required this.paused,
  });

  final Widget child;
  final double speed;
  final double gap;
  final bool paused;

  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee>
    with SingleTickerProviderStateMixin {
  final _controller = ScrollController(keepScrollOffset: false);
  final _track = GlobalKey();
  late final Ticker _ticker;
  double _cycle = 0;
  double _trackGap = 0;
  double _distance = 0;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final delta = elapsed - _last;
      _last = elapsed;
      if (!_controller.hasClients || _cycle <= 0) return;
      _distance =
          (_distance + widget.speed * delta.inMicroseconds / 1000000) % _cycle;
      _controller.jumpTo(_distance);
    });
  }

  void _updateMotion() {
    if (!mounted || !_controller.hasClients) return;
    final contentWidth = _track.currentContext?.size?.width;
    if (contentWidth == null) return;
    final running =
        !widget.paused && contentWidth > _controller.position.viewportDimension;
    final gap = math.max(
        widget.gap, _controller.position.viewportDimension - contentWidth);
    _cycle = contentWidth + gap;
    if (running == _ticker.isActive && _trackGap == gap) return;
    setState(() {
      _trackGap = gap;
      if (running && !_ticker.isActive) {
        _last = Duration.zero;
        _distance = 0;
        _ticker.start();
      } else if (!running && _ticker.isActive) {
        _ticker.stop();
        _controller.jumpTo(0);
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateMotion());
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: widget.paused ? null : const NeverScrollableScrollPhysics(),
      child: Row(
        children: [
          KeyedSubtree(key: _track, child: widget.child),
          if (_ticker.isActive) ...[
            SizedBox(width: _trackGap),
            ExcludeSemantics(child: widget.child),
            SizedBox(width: _trackGap),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.text,
    required this.color,
    required this.fontSize,
  });

  final String text;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(
          horizontal: fontSize * .52,
          vertical: fontSize * .22,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(24),
        ),
        child: _label(text, fontSize, color: color, weight: FontWeight.w600),
      );
}

Widget _label(
  String text,
  double size, {
  Color color = _text,
  FontWeight weight = FontWeight.w500,
  int? maxLines = 1,
}) =>
    Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontFamily: 'Inter TV',
        fontSize: size,
        fontWeight: weight,
        fontVariations: [FontVariation('wght', weight.value.toDouble())],
        fontFeatures: AppDesignTokens.tabular,
        height: 1.3,
      ),
    );

// Keep hospital calendar fields independent of the TV's system timezone.
DateTime _hospitalTime(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 7));

DateTime _monday(DateTime hospitalTime) =>
    DateTime.utc(hospitalTime.year, hospitalTime.month, hospitalTime.day)
        .subtract(Duration(days: hospitalTime.weekday - DateTime.monday));

DateTime _dutyWeek(DateTime hospitalTime, String shiftStart) {
  final parts = shiftStart.split(':');
  return _monday(hospitalTime.subtract(
      Duration(hours: int.parse(parts[0]), minutes: int.parse(parts[1]))));
}

String _two(int value) => value.toString().padLeft(2, '0');
String _hour(DateTime time) => '${_two(time.hour)}:${_two(time.minute)}';
String _timestamp(DateTime instant) =>
    _timestampFormat.format(_hospitalTime(instant));
String _dateKey(DateTime time) =>
    '${time.year}-${_two(time.month)}-${_two(time.day)}';
String _dayLabel(DateTime time) {
  final weekday = switch (time.weekday) {
    DateTime.monday => 'Thứ Hai',
    DateTime.tuesday => 'Thứ Ba',
    DateTime.wednesday => 'Thứ Tư',
    DateTime.thursday => 'Thứ Năm',
    DateTime.friday => 'Thứ Sáu',
    DateTime.saturday => 'Thứ Bảy',
    _ => 'Chủ Nhật',
  };
  return '$weekday, ${_dateFormat.format(time)}';
}

class _Snapshot {
  _Snapshot.fromJson(Map<String, dynamic> data)
      : serverTime = DateTime.parse(data['server_time'] as String),
        day = data['day'] as String,
        week = data['week_start'] as String,
        shiftStart = data['shift_start'] as String? ?? '07:00',
        waiting = _rows(data['waiting'], _Ticket.fromJson),
        active = _rows(data['active'], _Ticket.fromJson),
        completed = _rows(data['completed'], _Ticket.fromJson),
        shifts = _rows(data['shifts'], _Shift.fromJson),
        compensatoryLeaves =
            _rows(data['compensatory_leaves'], _CompensatoryLeave.fromJson);

  final DateTime serverTime;
  final String day;
  final String week;
  final String shiftStart;
  List<_Ticket> waiting;
  List<_Ticket> active;
  List<_Ticket> completed;
  List<_Shift> shifts;
  List<_CompensatoryLeave> compensatoryLeaves;

  void expire(DateTime now) {
    final time = _hospitalTime(now);
    if (day != _dateKey(time)) {
      completed = const [];
    }
    final monday = _dutyWeek(time, shiftStart);
    if (week != _dateKey(monday)) {
      final weekStart = monday.subtract(const Duration(hours: 7));
      final weekEnd = weekStart.add(const Duration(days: 7));
      shifts = shifts
          .where((shift) =>
              shift.starts.isBefore(weekEnd) && shift.ends.isAfter(weekStart))
          .toList();
      compensatoryLeaves = compensatoryLeaves
          .where((leave) =>
              leave.date.compareTo(_dateKey(monday)) >= 0 &&
              leave.date.compareTo(
                      _dateKey(monday.add(const Duration(days: 7)))) <
                  0)
          .toList();
    }
  }
}

List<T> _rows<T>(Object? raw, T Function(Map<String, dynamic>) parse) =>
    (raw as List<dynamic>? ?? const [])
        .map((row) => parse(row as Map<String, dynamic>))
        .toList();

class _Ticket {
  _Ticket.fromJson(Map<String, dynamic> data)
      : id = data['id'] as int,
        kind = data['kind'] as String? ?? 'support',
        taskNumber = data['task_number'] as String?,
        title = (data['title'] as String? ?? '').trim(),
        status = data['status'] as String,
        name = data['name'] as String? ?? '',
        category = data['category'] as String? ?? '',
        urgent = data['priority'] == 'urgent',
        created = _date(data['created_at']),
        due = _date(data['due_at']),
        assigned = _date(data['assigned_at']),
        started = _date(data['started_at']),
        ended = _date(data['ended_at']) {
    if ((status == 'open' && created == null) ||
        ((status == 'resolved' || status == 'closed') && ended == null)) {
      throw const FormatException('Missing ticket timestamp');
    }
  }

  final int id;
  final String kind;
  final String? taskNumber;
  String get code => kind == 'manual' ? 'CV #${taskNumber ?? id}' : 'IT #$id';
  String get assignee => name.isEmpty ? 'Chưa ghi nhận' : name;
  String get displayTitle {
    final categoryLabel = category.isEmpty && status != 'open'
        ? 'Yêu cầu hỗ trợ IT'
        : supportCategoryLabel(category);
    return '$code   ${title.isEmpty ? categoryLabel : title}';
  }

  ({String text, Color? edge, Color textColor})? deadline(DateTime now) {
    final due = this.due;
    if (due == null) return null;
    final time = _timestamp(due);
    if (!now.isBefore(due)) {
      return (text: 'Quá hạn · $time', edge: _overdueEdge, textColor: _urgent);
    }
    if (due.difference(now) <= _deadlineWarning) {
      return (
        text: 'Sắp hết hạn · $time',
        edge: _warningEdge,
        textColor: _amber
      );
    }
    return (text: 'Hạn $time', edge: null, textColor: _muted);
  }

  final String title;
  final String status;
  final String name;
  final String category;
  final bool urgent;
  final DateTime? created;
  final DateTime? due;
  final DateTime? assigned;
  final DateTime? started;
  final DateTime? ended;
}

class _Shift {
  _Shift.fromJson(Map<String, dynamic> data)
      : name = data['name'] as String,
        starts = DateTime.parse(data['starts_at'] as String),
        ends = DateTime.parse(data['ends_at'] as String);

  final String name;
  final DateTime starts;
  final DateTime ends;

  bool isActive(DateTime now) => !now.isBefore(starts) && now.isBefore(ends);
}

class _CompensatoryLeave {
  _CompensatoryLeave.fromJson(Map<String, dynamic> data)
      : name = (data['name'] as String).trim().isEmpty
            ? 'Chưa ghi nhận tên'
            : (data['name'] as String).trim(),
        date = data['date'] as String;

  final String name;
  final String date;
}

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.parse(value as String);
