import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const platform = MethodChannel('pesa_track/sms');

void main() => runApp(const PesaTrackApp());

class PesaTrackApp extends StatefulWidget {
  const PesaTrackApp({super.key});

  @override
  State<PesaTrackApp> createState() => _PesaTrackAppState();
}

class _PesaTrackAppState extends State<PesaTrackApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    try {
      final saved = await platform.invokeMethod<String>('theme');
      if (mounted) {
        setState(() =>
            _themeMode = saved == 'dark' ? ThemeMode.dark : ThemeMode.light);
      }
    } on PlatformException {
      // Keep the light theme if local settings cannot be read.
    }
  }

  Future<void> _setDarkTheme(bool dark) async {
    final next = dark ? ThemeMode.dark : ThemeMode.light;
    setState(() => _themeMode = next);
    try {
      await platform
          .invokeMethod<bool>('setTheme', {'theme': dark ? 'dark' : 'light'});
    } on PlatformException {
      // The selected theme remains active for this app session.
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'PesaTrack',
        debugShowCheckedModeBanner: false,
        themeMode: _themeMode,
        theme: _makeTheme(Brightness.light),
        darkTheme: _makeTheme(Brightness.dark),
        home: LaunchFlow(onThemeChanged: _setDarkTheme),
      );

  ThemeData _makeTheme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF147D5A),
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? const Color(0xFFF7F8F5)
          : const Color(0xFF111713),
      fontFamily: 'Roboto',
    );
  }
}

enum _LaunchStage { splash, preparing, agreement, range, dashboard }

class LaunchFlow extends StatefulWidget {
  const LaunchFlow({required this.onThemeChanged, super.key});
  final ValueChanged<bool> onThemeChanged;

  @override
  State<LaunchFlow> createState() => _LaunchFlowState();
}

class _LaunchFlowState extends State<LaunchFlow> {
  _LaunchStage _stage = _LaunchStage.splash;
  DateTimeRange? _savedRange;
  String? _error;
  bool _choosingRange = false;

  Future<void> _afterSplash() async {
    setState(() => _stage = _LaunchStage.preparing);
    try {
      final accepted =
          await platform.invokeMethod<bool>('agreementAccepted') ?? false;
      final saved =
          await platform.invokeMapMethod<String, dynamic>('syncRange');
      final startMs = (saved?['start'] as num?)?.toInt();
      final endMs = (saved?['end'] as num?)?.toInt();
      if (!mounted) return;
      if (!accepted) {
        setState(() => _stage = _LaunchStage.agreement);
        await _showAgreement();
        return;
      }
      if (startMs == null || endMs == null) {
        setState(() => _stage = _LaunchStage.range);
        return;
      }
      final storedStart = DateTime.fromMillisecondsSinceEpoch(startMs);
      final storedEnd = DateTime.fromMillisecondsSinceEpoch(endMs);
      setState(() {
        _savedRange = DateTimeRange(
          start: DateTime(storedStart.year, storedStart.month, storedStart.day),
          end: DateTime(storedEnd.year, storedEnd.month, storedEnd.day),
        );
        _stage = _LaunchStage.dashboard;
      });
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Could not load your local setup.';
          _stage = _LaunchStage.range;
        });
      }
    }
  }

  Future<void> _showAgreement() async {
    var agreed = false;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Your privacy comes first'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Before using PesaTrack, please review how it handles your information.',
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '• PesaTrack reads M-Pesa receipt SMS on this phone to build your expense records.\n\n'
                    '• Only transactions dated inside the range you choose are saved. Changing the range removes saved transactions outside it.\n\n'
                    '• SMS and financial records stay in local app storage. PesaTrack has no ads and does not upload or sell your records.\n\n'
                    '• SMS access is required to sync. Notifications are optional. PesaTrack does not send or change payments.',
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: agreed,
                    onChanged: (value) =>
                        setDialogState(() => agreed = value ?? false),
                    title: const Text(
                        'I agree to these terms and privacy conditions.'),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed:
                    agreed ? () => Navigator.of(dialogContext).pop(true) : null,
                child: const Text('Agree and continue'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || accepted != true) return;
    try {
      await platform.invokeMethod<bool>('acceptAgreement');
      if (!mounted) return;
      setState(() => _stage = _LaunchStage.range);
      await _chooseRange();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Could not save consent.';
          _stage = _LaunchStage.agreement;
        });
      }
    }
  }

  Future<void> _chooseRange() async {
    if (_choosingRange) return;
    setState(() {
      _choosingRange = true;
      _error = null;
    });
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: today,
      initialDateRange: DateTimeRange(
        start: DateTime(now.year, now.month),
        end: today,
      ),
      helpText: 'Choose which M-Pesa receipts to sync',
    );
    if (!mounted) return;
    setState(() => _choosingRange = false);
    if (selected == null) return;
    final start = DateTime(
      selected.start.year,
      selected.start.month,
      selected.start.day,
    );
    final end = DateTime(
      selected.end.year,
      selected.end.month,
      selected.end.day,
    );
    try {
      final endInclusive =
          DateTime(end.year, end.month, end.day + 1).millisecondsSinceEpoch - 1;
      final autoUpdate = start.year == now.year &&
          start.month == now.month &&
          start.day == 1 &&
          end == today;
      await platform.invokeMethod<bool>('setSyncRange', {
        'start': start.millisecondsSinceEpoch,
        'end': endInclusive,
        'autoUpdate': autoUpdate,
      });
      if (!mounted) return;
      setState(() {
        _savedRange = DateTimeRange(start: start, end: end);
        _stage = _LaunchStage.dashboard;
      });
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => _error = e.message ?? 'Could not save the date range.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _LaunchStage.splash => _AnimatedSplash(onComplete: _afterSplash),
      _LaunchStage.preparing => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      _LaunchStage.agreement => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      _LaunchStage.range => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.date_range_rounded, size: 48),
                  const SizedBox(height: 16),
                  Text('Choose your first sync range',
                      style: Theme.of(context).textTheme.headlineSmall,
                      textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text(
                    'Only M-Pesa transactions dated inside this range will be imported. You can change it later.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _choosingRange ? null : _chooseRange,
                    icon: const Icon(Icons.date_range),
                    label: const Text('Select dates'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
          ),
        ),
      _LaunchStage.dashboard => DashboardPage(
          initialRange: _savedRange!,
          onThemeChanged: widget.onThemeChanged,
        ),
    };
  }
}

class _AnimatedSplash extends StatefulWidget {
  const _AnimatedSplash({required this.onComplete});
  final VoidCallback onComplete;

  @override
  State<_AnimatedSplash> createState() => _AnimatedSplashState();
}

class _AnimatedSplashState extends State<_AnimatedSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) widget.onComplete();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0F3D31),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 190,
                height: 190,
                child: AnimatedBuilder(
                  animation: _animation,
                  builder: (context, child) => CustomPaint(
                    painter: _OrbitPainter(_animation.value),
                    child: child,
                  ),
                  child: Center(
                    child: Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        color: const Color(0xFF176D52),
                        borderRadius: BorderRadius.circular(32),
                      ),
                      child: const Icon(Icons.account_balance_wallet_rounded,
                          color: Colors.white, size: 54),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text('PesaTrack',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              const Text('Your money, in focus',
                  style: TextStyle(color: Colors.white70, fontSize: 15)),
            ],
          ),
        ),
      );
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .43;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white24
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final angle = progress * math.pi * 2 - math.pi / 2;
    final cursor = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    canvas.drawCircle(cursor, 10, Paint()..color = const Color(0xFFFFD166));
    canvas.drawCircle(cursor, 3, Paint()..color = const Color(0xFF0F3D31));
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    required this.initialRange,
    required this.onThemeChanged,
    super.key,
  });
  final DateTimeRange initialRange;
  final ValueChanged<bool> onThemeChanged;

  @override
  State<DashboardPage> createState() => _DashboardState();
}

class _DashboardState extends State<DashboardPage> with WidgetsBindingObserver {
  static const _transactionPageSize = 40;
  List<Map> rows = [];
  bool busy = false, connected = false, alerts = false;
  bool queued = false, queuedRequest = false, queuedSync = false;
  bool updatingAlerts = false;
  int selectedTab = 0;
  int _transactionPage = 0;
  String _transactionSearch = '';
  String _transactionFilter = 'All';
  String _transactionSort = 'Newest';
  String _transferFlow = 'Money in';
  String _feeSearch = '';
  int _transferPage = 0;
  int _feePage = 0;
  bool _feesExpanded = false;
  bool _savingLimit = false;
  int? _dailyLimit;
  final TextEditingController _transactionSearchController =
      TextEditingController();
  final TextEditingController _feeSearchController = TextEditingController();
  final TextEditingController _dailyLimitController = TextEditingController();
  DateTime? rangeStart;
  DateTime? rangeEnd;
  String? error;
  Timer? timer;
  Timer? _midnightTimer;

  @override
  void initState() {
    super.initState();
    rangeStart = DateTime(widget.initialRange.start.year,
        widget.initialRange.start.month, widget.initialRange.start.day);
    rangeEnd = DateTime(widget.initialRange.end.year,
        widget.initialRange.end.month, widget.initialRange.end.day);
    WidgetsBinding.instance.addObserver(this);
    platform.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        timer?.cancel();
        timer = Timer(
          const Duration(seconds: 1),
          () => _refreshRangeAndSync(syncInbox: false),
        );
      }
    });
    _loadDailyLimit();
    refresh(syncInbox: true);
    _scheduleMidnightRefresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshRangeAndSync();
  }

  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 2);
    _midnightTimer = Timer(nextMidnight.difference(now), () {
      _refreshRangeAndSync(syncInbox: false);
      _scheduleMidnightRefresh();
    });
  }

  Future<void> _refreshRangeAndSync({bool syncInbox = true}) async {
    try {
      final saved =
          await platform.invokeMapMethod<String, dynamic>('syncRange');
      final startMs = (saved?['start'] as num?)?.toInt();
      final endMs = (saved?['end'] as num?)?.toInt();
      if (mounted && startMs != null && endMs != null) {
        final start = DateTime.fromMillisecondsSinceEpoch(startMs);
        final end = DateTime.fromMillisecondsSinceEpoch(endMs);
        final dayStart = DateTime(start.year, start.month, start.day);
        final dayEnd = DateTime(end.year, end.month, end.day);
        if (dayStart != rangeStart || dayEnd != rangeEnd) {
          setState(() {
            rangeStart = dayStart;
            rangeEnd = dayEnd;
            _transactionPage = 0;
            _transferPage = 0;
            _feePage = 0;
          });
        }
      }
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => error = e.message ?? 'Could not refresh dates.');
    }
    if (mounted) await refresh(syncInbox: syncInbox);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    _midnightTimer?.cancel();
    _transactionSearchController.dispose();
    _feeSearchController.dispose();
    _dailyLimitController.dispose();
    platform.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> refresh({bool request = false, bool syncInbox = false}) async {
    if (busy) {
      queued = true;
      queuedRequest = queuedRequest || request;
      queuedSync = queuedSync || syncInbox;
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final allowed =
          await platform.invokeMethod<bool>(request ? 'connect' : 'status') ??
              false;
      final enabled = await platform.invokeMethod<bool>('alerts') ?? false;
      final data = allowed && syncInbox
          ? await platform.invokeListMethod<dynamic>('readSms')
          : await platform.invokeListMethod<dynamic>('savedReceipts');
      if (mounted) {
        setState(() {
          connected = allowed;
          alerts = enabled;
          rows = data?.whereType<Map>().toList() ?? [];
          if (request && !allowed)
            error =
                'Allow SMS in Android app permissions to read your receipts.';
        });
      }
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => error = e.message ?? 'Could not read messages.');
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (queued) {
          final nextRequest = queuedRequest;
          final nextSync = queuedSync;
          queued = false;
          queuedRequest = false;
          queuedSync = false;
          refresh(request: nextRequest, syncInbox: nextSync);
        }
      }
    }
  }

  Future<void> _setNotifications(bool enabled) async {
    setState(() {
      updatingAlerts = true;
      error = null;
    });
    try {
      final granted = await platform
              .invokeMethod<bool>('setNotifications', {'enabled': enabled}) ??
          false;
      final current = await platform.invokeMethod<bool>('alerts') ?? false;
      if (mounted) {
        setState(() {
          alerts = current;
          if (enabled && !granted)
            error =
                'Allow SMS and notification access to receive M-Pesa alerts.';
        });
      }
    } on PlatformException catch (e) {
      if (mounted)
        setState(() =>
            error = e.message ?? 'Notification settings could not be updated.');
    } finally {
      if (mounted) setState(() => updatingAlerts = false);
    }
  }

  Future<void> _loadDailyLimit() async {
    try {
      final limit = await platform.invokeMethod<int>('dailyLimit');
      if (!mounted) return;
      setState(() {
        _dailyLimit = limit;
        _dailyLimitController.text = limit == null ? '' : _limitInput(limit);
      });
    } on PlatformException {
      // Daily limit settings remain unavailable only if native storage fails.
    }
  }

  String _limitInput(int cents) =>
      '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

  int? _parseLimit(String input) {
    final value = input.replaceAll(',', '').trim();
    if (!RegExp(r'^\d+(?:\.\d{0,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    final whole = int.tryParse(parts[0]);
    final fraction =
        parts.length == 1 ? 0 : int.tryParse(parts[1].padRight(2, '0'));
    if (whole == null || fraction == null) return null;
    final cents = whole * 100 + fraction;
    return cents > 0 ? cents : null;
  }

  Future<void> _saveDailyLimit() async {
    final limit = _parseLimit(_dailyLimitController.text);
    if (limit == null) {
      setState(() => error = 'Enter a daily limit greater than KSh 0.00.');
      return;
    }
    setState(() {
      _savingLimit = true;
      error = null;
    });
    try {
      await platform.invokeMethod<bool>('setDailyLimit', {'limit': limit});
      if (mounted) setState(() => _dailyLimit = limit);
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => error = e.message ?? 'Could not save the limit.');
    } finally {
      if (mounted) setState(() => _savingLimit = false);
    }
  }

  Future<void> _clearDailyLimit() async {
    setState(() => _savingLimit = true);
    try {
      await platform.invokeMethod<bool>('setDailyLimit', {'limit': 0});
      if (mounted) {
        setState(() {
          _dailyLimit = null;
          _dailyLimitController.clear();
        });
      }
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => error = e.message ?? 'Could not clear the limit.');
    } finally {
      if (mounted) setState(() => _savingLimit = false);
    }
  }

  Widget _dailyLimitSettings() => Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Daily spending limit',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text(
                'With notifications enabled, PesaTrack warns when tracked spending reaches this amount. It cannot block M-Pesa payments.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dailyLimitController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  prefixText: 'KSh ',
                  labelText: 'Maximum daily spend',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    onPressed: _savingLimit ? null : _saveDailyLimit,
                    child: Text(_savingLimit ? 'Saving…' : 'Save limit'),
                  ),
                  if (_dailyLimit != null)
                    TextButton(
                      onPressed: _savingLimit ? null : _clearDailyLimit,
                      child: const Text('Remove'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );

  void _showAbout() => showAboutDialog(
        context: context,
        applicationName: 'PesaTrack',
        applicationVersion: '1.0.0',
        applicationIcon: const Icon(Icons.account_balance_wallet_rounded),
        applicationLegalese:
            'M-Pesa receipt data is processed and saved on this phone. PesaTrack has no ads and does not upload your transaction records.',
        children: const [
          SizedBox(height: 12),
          Text(
            'PesaTrack reads matching SMS receipts only within your selected date range. It does not send or change payments. Daily spending limits provide warnings and cannot prevent a payment.',
          ),
        ],
      );

  String money(int cents) {
    final value = (cents.abs() ~/ 100)
        .toString()
        .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return '${cents < 0 ? '−' : ''}KSh $value.${(cents.abs() % 100).toString().padLeft(2, '0')}';
  }

  int _rowFees(Map row) =>
      (row['fee'] as int? ?? 0) + (row['accessFee'] as int? ?? 0);

  int _rowSpending(Map row) {
    final amount = row['amount'] as int? ?? 0;
    if (row['kind'] == 'Payment') return amount + _rowFees(row);
    if (row['kind'] == 'Fuliza') {
      return amount + (row['accessFee'] as int? ?? 0);
    }
    return 0;
  }

  ({int? outstanding, Map<String, int> repayments}) _debtLedger() {
    final chronological = List<Map>.from(rows);
    int eventTime(Map row) => row['debtDate'] as int? ?? row['date'] as int;
    chronological.sort((a, b) => eventTime(a).compareTo(eventTime(b)));

    int? outstanding;
    final repayments = <String, int>{};
    for (final row in chronological) {
      final explicitDebt = row['debt'] as int?;
      final previousDebt = outstanding;
      if (explicitDebt != null) {
        if (row['kind'] == 'Received' &&
            previousDebt != null &&
            explicitDebt < previousDebt) {
          repayments[row['code'] as String] = previousDebt - explicitDebt;
        }
        outstanding = explicitDebt;
      } else if (row['kind'] == 'Received' && outstanding != null) {
        final repaid = math.min(row['amount'] as int, outstanding).toInt();
        if (repaid > 0) {
          repayments[row['code'] as String] = repaid;
          outstanding -= repaid;
        }
      }
    }
    return (outstanding: outstanding, repayments: repayments);
  }

  bool _inRange(DateTime date) {
    final start = rangeStart;
    final end = rangeEnd;
    if (start == null || end == null) return false;
    final day = DateTime(date.year, date.month, date.day);
    final lastDayExclusive = DateTime(end.year, end.month, end.day + 1);
    return !day.isBefore(start) && day.isBefore(lastDayExclusive);
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final end = rangeEnd ?? DateTime(now.year, now.month, now.day);
    final start = rangeStart ?? DateTime(now.year, now.month);
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: DateTimeRange(start: start, end: end),
      helpText: 'Choose receipt dates',
    );
    if (selected != null) {
      final today = DateTime(now.year, now.month, now.day);
      final selectedStart = DateTime(
          selected.start.year, selected.start.month, selected.start.day);
      final selectedEnd =
          DateTime(selected.end.year, selected.end.month, selected.end.day);
      await _applyRange(
        selected,
        autoUpdate: selectedStart == DateTime(now.year, now.month) &&
            selectedEnd == today,
      );
    }
  }

  Future<void> _applyRange(
    DateTimeRange selected, {
    bool autoUpdate = false,
  }) async {
    final start =
        DateTime(selected.start.year, selected.start.month, selected.start.day);
    final end =
        DateTime(selected.end.year, selected.end.month, selected.end.day);
    final endInclusive =
        DateTime(end.year, end.month, end.day + 1).millisecondsSinceEpoch - 1;
    try {
      await platform.invokeMethod<bool>('setSyncRange', {
        'start': start.millisecondsSinceEpoch,
        'end': endInclusive,
        'autoUpdate': autoUpdate,
      });
      if (!mounted) return;
      setState(() {
        rangeStart = start;
        rangeEnd = end;
        _transactionPage = 0;
        _transferPage = 0;
        _feePage = 0;
      });
      await refresh(syncInbox: true);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(
            () => error = e.message ?? 'Could not save the receipt range.');
      }
    }
  }

  Future<void> _resetMonthToDate() async {
    final now = DateTime.now();
    await _applyRange(
      DateTimeRange(
        start: DateTime(now.year, now.month),
        end: DateTime(now.year, now.month, now.day),
      ),
      autoUpdate: true,
    );
  }

  List<_PartySummary> _partyTotals(String kind) {
    final totals = <String, _PartySummary>{};
    for (final row in rows) {
      if (row['kind'] != kind) continue;
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) continue;
      final party = (row['party'] as String?)?.trim();
      final name = party == null || party.isEmpty ? 'Unknown' : party;
      final summary =
          totals.putIfAbsent(name.toLowerCase(), () => _PartySummary(name));
      summary.transactionCount++;
      summary.principal += row['amount'] as int;
      summary.fees += _rowFees(row);
    }
    final summaries = totals.values.toList()
      ..sort((a, b) => kind == 'Payment'
          ? b.totalPaid.compareTo(a.totalPaid)
          : b.principal.compareTo(a.principal));
    return summaries;
  }

  List<_DailyTotals> _dailyTotals(DateTime start, DateTime end) {
    final values = <DateTime, _DailyTotals>{};
    for (var day = start;
        !day.isAfter(end);
        day = day.add(const Duration(days: 1))) {
      final normalized = DateTime(day.year, day.month, day.day);
      values[normalized] = _DailyTotals(normalized);
    }
    for (final row in rows) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) continue;
      final day = DateTime(date.year, date.month, date.day);
      final totals = values[day];
      if (totals == null) continue;
      if (row['kind'] == 'Received') totals.received += row['amount'] as int;
      if (row['kind'] == 'Payment' || row['kind'] == 'Fuliza') {
        totals.spent += _rowSpending(row);
      }
    }
    return values.values.toList();
  }

  Widget _summaryCard(
          {required String title,
          required String value,
          required String detail,
          required Color color,
          required IconData icon}) =>
      Expanded(
        child: Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          child: Container(
            constraints: const BoxConstraints(minHeight: 126),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: color.withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark
                      ? .15
                      : .08),
              border: Border.all(color: color.withValues(alpha: .28)),
              borderRadius: BorderRadius.circular(18),
            ),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 14),
              Text(title,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12)),
              const SizedBox(height: 4),
              FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value,
                      style: TextStyle(
                          color: color,
                          fontSize: 18,
                          fontWeight: FontWeight.w800))),
              const SizedBox(height: 3),
              Text(detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 10)),
            ]),
          ),
        ),
      );

  List<MapEntry<String, int>> _topFeeRecipients() {
    final totals = <String, int>{};
    for (final row in rows) {
      if (row['kind'] != 'Payment') continue;
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) continue;
      final fees = _rowFees(row);
      if (fees == 0) continue;
      final party = (row['party'] as String?)?.trim();
      final name = party == null || party.isEmpty ? 'Unknown' : party;
      totals.update(name, (total) => total + fees, ifAbsent: () => fees);
    }
    final ranked = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ranked.take(3).toList();
  }

  Widget _feeCard(int amount, int transactionCount) {
    final topRecipients = _topFeeRecipients();
    return Card(
      elevation: 0,
      child: Column(
        children: [
          ListTile(
            onTap: () => setState(() => _feesExpanded = !_feesExpanded),
            leading: const Icon(Icons.receipt_long_rounded,
                color: Color(0xFF8F2638)),
            title: const Text('Transaction fees'),
            subtitle: Text(
                '$transactionCount transactions · tap to see top recipients'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(money(amount),
                    style: const TextStyle(
                        color: Color(0xFF8F2638), fontWeight: FontWeight.w800)),
                Icon(_feesExpanded ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
          if (_feesExpanded) ...[
            const Divider(height: 1),
            if (topRecipients.isEmpty)
              const ListTile(
                dense: true,
                title: Text('No recipient fees in this date range.'),
              ),
            for (var i = 0; i < topRecipients.length; i++)
              ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 14,
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
                ),
                title: Text(topRecipients[i].key),
                trailing: Text(money(topRecipients[i].value),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => selectedTab = 2),
                child: const Text('View all transaction fees'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dailyFlowCard({
    required String title,
    required int received,
    required int spent,
  }) =>
      Expanded(
        child: Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                Row(children: [
                  const Icon(Icons.south_west_rounded,
                      size: 16, color: Color(0xFF147D5A)),
                  const SizedBox(width: 6),
                  const Expanded(child: Text('Received')),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(money(received),
                          style: const TextStyle(
                              color: Color(0xFF147D5A),
                              fontWeight: FontWeight.w800)),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.north_east_rounded,
                      size: 16, color: Color(0xFF8F2638)),
                  const SizedBox(width: 6),
                  const Expanded(child: Text('Spent')),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(money(spent),
                          style: const TextStyle(
                              color: Color(0xFF8F2638),
                              fontWeight: FontWeight.w800)),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      );

  Widget _dailyLimitCard(int spent) {
    final limit = _dailyLimit;
    if (limit == null) {
      return Card(
        elevation: 0,
        child: ListTile(
          leading: const Icon(Icons.speed_rounded),
          title: const Text('Daily spending limit'),
          subtitle: const Text('Set a limit to get a spending warning.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => selectedTab = 4),
        ),
      );
    }
    final reached = spent >= limit;
    final fraction = (spent / limit).clamp(0.0, 1.0).toDouble();
    final remaining = math.max(0, limit - spent).toInt();
    final color = reached ? const Color(0xFF8F2638) : const Color(0xFF147D5A);
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.speed_rounded),
              const SizedBox(width: 8),
              const Expanded(child: Text('Daily spending limit')),
              Text('${money(spent)} / ${money(limit)}',
                  style: TextStyle(color: color, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: fraction, color: color),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Text(
                  reached
                      ? 'Limit reached — check your M-Pesa spending.'
                      : '${money(remaining)} remaining today',
                  style: TextStyle(color: color),
                ),
              ),
              TextButton(
                  onPressed: () => setState(() => selectedTab = 4),
                  child: const Text('Edit')),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _balanceCard(int? wallet, int? debt) {
    final balance =
        wallet == null && debt == null ? null : (wallet ?? 0) - (debt ?? 0);
    final inDebt = (balance ?? 0) < 0;
    final tint = inDebt ? const Color(0xFF8F2638) : const Color(0xFF147D5A);
    return Card(
      color: tint,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('M-Pesa balance after Fuliza',
              style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 5),
          Text(balance == null ? 'No balance receipt yet' : money(balance),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Wrap(spacing: 18, runSpacing: 6, children: [
            Text('Wallet  ${wallet == null ? '—' : money(wallet)}',
                style: const TextStyle(color: Colors.white)),
            Text('Fuliza debt  ${debt == null ? '—' : money(debt)}',
                style: const TextStyle(color: Colors.white)),
          ]),
        ]),
      ),
    );
  }

  String _rangeLabel(BuildContext context, DateTime start, DateTime end) {
    final dates = MaterialLocalizations.of(context);
    final now = DateTime.now();
    if (start.year == now.year &&
        start.month == now.month &&
        end.year == now.year &&
        end.month == now.month &&
        end.day == now.day) {
      return 'Month to date · ${dates.formatMonthYear(now)}';
    }
    return '${dates.formatShortDate(start)} – ${dates.formatShortDate(end)}';
  }

  Widget _dashboard(BuildContext context, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final repayments = _debtLedger().repayments;
    final start = rangeStart ?? DateTime(now.year, now.month);
    final end = rangeEnd ?? today;
    int? wallet;
    int? walletTimestamp;
    final debt = _debtLedger().outstanding;
    var rangeIncome = 0, rangeSpent = 0, rangeFees = 0;
    var todayReceived = 0, yesterdayReceived = 0;
    var todaySpent = 0, yesterdaySpent = 0;
    var incomeCount = 0, outgoingCount = 0, feeTransactionCount = 0;
    for (final row in rows) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (date.isAfter(now)) continue;
      if (walletTimestamp == null && row['wallet'] is int) {
        wallet = row['wallet'] as int;
        walletTimestamp = row['date'] as int;
      }
      final day = DateTime(date.year, date.month, date.day);
      final inSelectedRange = _inRange(date);
      if (inSelectedRange) {
        final fees = _rowFees(row);
        rangeFees += fees;
        if (fees > 0) feeTransactionCount++;
      }
      if (row['kind'] == 'Received' && inSelectedRange) {
        rangeIncome += row['amount'] as int;
        incomeCount++;
      }
      if (row['kind'] == 'Received') {
        if (day == today) todayReceived += row['amount'] as int;
        if (day == yesterday) yesterdayReceived += row['amount'] as int;
      }
      if (row['kind'] == 'Payment' || row['kind'] == 'Fuliza') {
        final total = _rowSpending(row);
        if (inSelectedRange) {
          rangeSpent += total;
          outgoingCount++;
        }
        if (day == today) todaySpent += total;
        if (day == yesterday) yesterdaySpent += total;
      }
    }
    // Some reversal receipts omit the updated wallet balance. In that case,
    // subtract the reversal from the most recent SMS balance snapshot.
    if (wallet != null && walletTimestamp != null) {
      for (final row in rows) {
        if (row['kind'] != 'Reversal' || row['wallet'] is int) continue;
        final timestamp = row['date'] as int;
        if (timestamp > walletTimestamp &&
            timestamp <= now.millisecondsSinceEpoch) {
          wallet = wallet! - (row['amount'] as int? ?? 0) - _rowFees(row);
        }
      }
    }
    final daily = _dailyTotals(start, end);
    final maroon = const Color(0xFF8F2638);
    final green = const Color(0xFF147D5A);
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (busy)
            const LinearProgressIndicator(
                semanticsLabel: 'Syncing M-Pesa receipts'),
          _balanceCard(wallet, debt),
          Row(children: [
            Expanded(
                child: Text(_rangeLabel(context, start, end),
                    style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(
                onPressed: _pickRange,
                icon: const Icon(Icons.date_range),
                label: const Text('Dates')),
            if (start.month != now.month ||
                start.year != now.year ||
                end.day != now.day)
              IconButton(
                  onPressed: _resetMonthToDate,
                  tooltip: 'Month to date',
                  icon: const Icon(Icons.restart_alt)),
          ]),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: busy
                  ? null
                  : () => refresh(request: !connected, syncInbox: true),
              icon: const Icon(Icons.sync_rounded),
              label: const Text('Sync selected dates'),
            ),
          ),
          Row(children: [
            _dailyFlowCard(
                title: 'Today', received: todayReceived, spent: todaySpent),
            _dailyFlowCard(
                title: 'Yesterday',
                received: yesterdayReceived,
                spent: yesterdaySpent),
          ]),
          Row(children: [
            _summaryCard(
                title: 'Received',
                value: money(rangeIncome),
                detail:
                    '${_rangeLabel(context, start, end)} · $incomeCount receipts',
                color: green,
                icon: Icons.south_west_rounded),
            _summaryCard(
                title: 'Spent',
                value: money(rangeSpent),
                detail:
                    '${_rangeLabel(context, start, end)} · $outgoingCount outgoing transactions · fees included',
                color: maroon,
                icon: Icons.payments_outlined),
          ]),
          _dailyLimitCard(todaySpent),
          _feeCard(rangeFees, feeTransactionCount),
          if (rangeIncome > 0)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2, bottom: 12),
              child: Text(
                  'Spent ${((rangeSpent / rangeIncome) * 100).toStringAsFixed(1)}% of received income',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          Card(
              elevation: 0,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Daily cash flow',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Row(children: [
                        _legend(green, 'Received'),
                        const SizedBox(width: 18),
                        _legend(maroon, 'Spent'),
                      ]),
                      const SizedBox(height: 10),
                      SizedBox(
                          height: 220,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _CashFlowPainter(
                              daily,
                              spentColor: maroon,
                              receivedColor: green,
                              gridColor: Theme.of(context).dividerColor,
                              labelColor: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          )),
                    ],
                  ))),
          if (error != null) Text(error!),
          if (!connected || !alerts)
            FilledButton.icon(
                onPressed:
                    busy ? null : () => refresh(request: true, syncInbox: true),
                icon: const Icon(Icons.sms_outlined),
                label: Text(connected
                    ? 'Enable M-Pesa notifications'
                    : 'Connect SMS and notifications')),
          const SizedBox(height: 8),
          Text('Recent activity',
              style: Theme.of(context).textTheme.titleLarge),
          if (rows.isEmpty && !busy)
            const Text('No saved M-Pesa receipts yet.'),
          for (final row in rows
              .where((row) => _inRange(
                  DateTime.fromMillisecondsSinceEpoch(row['date'] as int)))
              .take(5))
            _activityTile(row, repayments),
          if (rows.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                  onPressed: () => setState(() => selectedTab = 3),
                  child: const Text('See all transactions')),
            ),
        ]);
  }

  Widget _legend(Color color, String label) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ]);

  Widget _activityTile(Map row, Map<String, int> repayments) {
    final kind = row['kind'] as String? ?? 'M-Pesa activity';
    final party = (row['party'] as String?)?.trim();
    final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
    final localizations = MaterialLocalizations.of(context);
    final title = switch (kind) {
      'Received' => party == null || party.isEmpty
          ? 'M-Pesa received'
          : 'Received from $party',
      'Payment' => party == null || party.isEmpty ? 'M-Pesa payment' : party,
      'Fuliza' => 'Fuliza used',
      'Reversal' => party == null || party.isEmpty
          ? 'M-Pesa reversal'
          : 'Reversal · $party',
      'Balance update' => 'Balance updated',
      _ => kind,
    };
    final details = <String>[
      row['code'] as String? ?? '',
      '${localizations.formatShortDate(date)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
    ];
    if (kind == 'Payment' && row['paidByFuliza'] == true) {
      details.add('Paid by Fuliza');
      final financedAmount = row['fulizaAmount'] as int?;
      if (financedAmount != null && financedAmount > 0) {
        details.add('Fuliza financed ${money(financedAmount)}');
      }
    }
    final transactionFee = row['fee'] as int? ?? 0;
    final accessFee = row['accessFee'] as int? ?? 0;
    if (kind == 'Reversal')
      details.add('Reversed amount ${money(row['amount'] as int? ?? 0)}');
    if (transactionFee > 0)
      details.add('Transaction fee ${money(transactionFee)}');
    if (accessFee > 0) details.add('Fuliza fee ${money(accessFee)}');
    final repayment = repayments[row['code'] as String?];
    if (kind == 'Received' && repayment != null && repayment > 0) {
      details.add('Fuliza repaid ${money(repayment)}');
    }
    final amount = row['amount'] as int? ?? 0;
    final outgoing =
        kind == 'Payment' || kind == 'Fuliza' || kind == 'Reversal';
    final value = kind == 'Balance update'
        ? null
        : kind == 'Reversal'
            ? -(amount + _rowFees(row))
            : outgoing
                ? -_rowSpending(row)
                : amount;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(details.where((item) => item.isNotEmpty).join(' · ')),
      trailing: value == null
          ? const Text('—')
          : Text(money(value),
              style: TextStyle(
                  color: outgoing
                      ? const Color(0xFF8F2638)
                      : kind == 'Received'
                          ? const Color(0xFF147D5A)
                          : null,
                  fontWeight: FontWeight.w700)),
    );
  }

  Widget _transactions() {
    final query = _transactionSearch.trim().toLowerCase();
    final selected = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) return false;
      if (_transactionFilter == 'Received' && row['kind'] != 'Received') {
        return false;
      }
      if (_transactionFilter == 'Sent / paid' &&
          row['kind'] != 'Payment' &&
          row['kind'] != 'Fuliza' &&
          row['kind'] != 'Reversal') {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        row['party'],
        row['code'],
        row['kind'],
        row['paidByFuliza'] == true ? 'paid by fuliza' : '',
      ]
          .whereType<Object>()
          .any((value) => value.toString().toLowerCase().contains(query));
    }).toList();
    int sortAmount(Map row) => row['kind'] == 'Reversal'
        ? (row['amount'] as int? ?? 0) + _rowFees(row)
        : row['kind'] == 'Payment' || row['kind'] == 'Fuliza'
            ? _rowSpending(row)
            : row['amount'] as int? ?? 0;
    int byDate(Map a, Map b) => (a['date'] as int).compareTo(b['date'] as int);
    int byAmount(Map a, Map b) => sortAmount(a).compareTo(sortAmount(b));
    selected.sort((a, b) {
      switch (_transactionSort) {
        case 'Oldest':
          return byDate(a, b);
        case 'Highest amount':
          return byAmount(b, a);
        case 'Lowest amount':
          return byAmount(a, b);
        case 'Received first':
          int receivedRank(Map row) => row['kind'] == 'Received'
              ? 0
              : row['kind'] == 'Payment' ||
                      row['kind'] == 'Fuliza' ||
                      row['kind'] == 'Reversal'
                  ? 1
                  : 2;
          final kindOrder = receivedRank(a) - receivedRank(b);
          return kindOrder == 0 ? byDate(b, a) : kindOrder;
        case 'Sent / paid first':
          int outgoingRank(Map row) => row['kind'] == 'Payment' ||
                  row['kind'] == 'Fuliza' ||
                  row['kind'] == 'Reversal'
              ? 0
              : row['kind'] == 'Received'
                  ? 1
                  : 2;
          final kindOrder = outgoingRank(a) - outgoingRank(b);
          return kindOrder == 0 ? byDate(b, a) : kindOrder;
        default:
          return byDate(b, a);
      }
    });
    final repayments = _debtLedger().repayments;
    final pageCount = math
        .max(
            1,
            (selected.length + _transactionPageSize - 1) ~/
                _transactionPageSize)
        .toInt();
    final page = _transactionPage.clamp(0, pageCount - 1).toInt();
    final first = page * _transactionPageSize;
    final pageItems = selected.skip(first).take(_transactionPageSize).toList();
    final last = math.min(first + pageItems.length, selected.length).toInt();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('Transactions', style: Theme.of(context).textTheme.headlineSmall),
        Row(children: [
          Expanded(
              child: Text(_rangeLabel(context, rangeStart!, rangeEnd!),
                  style: Theme.of(context).textTheme.titleMedium)),
          TextButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range),
              label: const Text('Dates')),
        ]),
        TextField(
          controller: _transactionSearchController,
          onChanged: (value) => setState(() {
            _transactionSearch = value;
            _transactionPage = 0;
          }),
          decoration: InputDecoration(
            hintText: 'Search person, business, or code',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _transactionSearch.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _transactionSearchController.clear();
                      setState(() {
                        _transactionSearch = '';
                        _transactionPage = 0;
                      });
                    },
                    icon: const Icon(Icons.clear),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'All', label: Text('All')),
            ButtonSegment(value: 'Received', label: Text('Received')),
            ButtonSegment(value: 'Sent / paid', label: Text('Sent / paid')),
          ],
          selected: {_transactionFilter},
          onSelectionChanged: (selection) => setState(() {
            _transactionFilter = selection.first;
            _transactionPage = 0;
          }),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _transactionSort,
          decoration: const InputDecoration(
            labelText: 'Sort transactions',
            border: OutlineInputBorder(),
          ),
          items: const [
            'Newest',
            'Oldest',
            'Highest amount',
            'Lowest amount',
            'Received first',
            'Sent / paid first',
          ]
              .map(
                  (value) => DropdownMenuItem(value: value, child: Text(value)))
              .toList(),
          onChanged: (value) => setState(() {
            _transactionSort = value ?? 'Newest';
            _transactionPage = 0;
          }),
        ),
        Text('${selected.length} matching transactions',
            style: Theme.of(context).textTheme.labelLarge),
        if (pageItems.isEmpty)
          const Padding(
              padding: EdgeInsets.only(top: 20),
              child: Text('No transactions match this search and date range.')),
        for (final row in pageItems) _activityTile(row, repayments),
        if (selected.isNotEmpty)
          Row(
            children: [
              Text('${first + 1}–$last of ${selected.length}'),
              const Spacer(),
              IconButton(
                tooltip: 'Previous page',
                onPressed: page > 0
                    ? () => setState(() => _transactionPage = page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${page + 1} / $pageCount'),
              IconButton(
                tooltip: 'Next page',
                onPressed: page + 1 < pageCount
                    ? () => setState(() => _transactionPage = page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  Widget _transfers() {
    final incoming = _transferFlow == 'Money in';
    final selected = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) return false;
      return incoming
          ? row['kind'] == 'Received'
          : row['kind'] == 'Payment' ||
              row['kind'] == 'Fuliza' ||
              row['kind'] == 'Reversal';
    }).toList()
      ..sort((a, b) => (b['date'] as int).compareTo(a['date'] as int));
    const pageSize = 40;
    final pageCount =
        math.max(1, (selected.length + pageSize - 1) ~/ pageSize).toInt();
    final page = _transferPage.clamp(0, pageCount - 1).toInt();
    final first = page * pageSize;
    final pageItems = selected.skip(first).take(pageSize).toList();
    final last = math.min(first + pageItems.length, selected.length).toInt();
    final repayments = _debtLedger().repayments;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('Transfers', style: Theme.of(context).textTheme.headlineSmall),
        Row(children: [
          Expanded(
              child: Text(_rangeLabel(context, rangeStart!, rangeEnd!),
                  style: Theme.of(context).textTheme.titleMedium)),
          TextButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range),
              label: const Text('Dates')),
        ]),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'Money in', label: Text('Money in')),
            ButtonSegment(value: 'Money out', label: Text('Money out')),
          ],
          selected: {_transferFlow},
          onSelectionChanged: (selection) => setState(() {
            _transferFlow = selection.first;
            _transferPage = 0;
          }),
        ),
        const SizedBox(height: 10),
        Text('${selected.length} transactions',
            style: Theme.of(context).textTheme.labelLarge),
        if (pageItems.isEmpty)
          const Padding(
              padding: EdgeInsets.only(top: 18),
              child: Text('No transfers in this date range.')),
        for (final row in pageItems) _activityTile(row, repayments),
        if (selected.isNotEmpty)
          Row(children: [
            Text('${first + 1}–$last of ${selected.length}'),
            const Spacer(),
            IconButton(
              tooltip: 'Previous page',
              onPressed: page > 0
                  ? () => setState(() => _transferPage = page - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${page + 1} / $pageCount'),
            IconButton(
              tooltip: 'Next page',
              onPressed: page + 1 < pageCount
                  ? () => setState(() => _transferPage = page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ]),
      ],
    );
  }

  Widget _fees() {
    final query = _feeSearch.trim().toLowerCase();
    final summaries = _partyTotals('Payment')
        .where((summary) =>
            summary.fees > 0 &&
            (query.isEmpty || summary.name.toLowerCase().contains(query)))
        .toList()
      ..sort((a, b) => b.fees.compareTo(a.fees));
    final payments = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      return row['kind'] == 'Payment' &&
          _inRange(date) &&
          !date.isAfter(DateTime.now());
    });
    final totalFees = payments.fold<int>(0, (sum, row) => sum + _rowFees(row));
    final feeTransactions = payments.where((row) => _rowFees(row) > 0).length;
    const pageSize = 30;
    final pageCount =
        math.max(1, (summaries.length + pageSize - 1) ~/ pageSize).toInt();
    final page = _feePage.clamp(0, pageCount - 1).toInt();
    final first = page * pageSize;
    final pageItems = summaries.skip(first).take(pageSize).toList();
    final last = math.min(first + pageItems.length, summaries.length).toInt();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('Transaction fees',
            style: Theme.of(context).textTheme.headlineSmall),
        Row(children: [
          Expanded(
              child: Text(_rangeLabel(context, rangeStart!, rangeEnd!),
                  style: Theme.of(context).textTheme.titleMedium)),
          TextButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range),
              label: const Text('Dates')),
        ]),
        Card(
          elevation: 0,
          child: ListTile(
            title: const Text('Fees in selected range'),
            subtitle: Text('$feeTransactions fee-bearing transactions'),
            trailing: Text(money(totalFees),
                style: const TextStyle(
                    color: Color(0xFF8F2638), fontWeight: FontWeight.w800)),
          ),
        ),
        const Text('Fees grouped by person, business, or account.'),
        const SizedBox(height: 12),
        TextField(
          controller: _feeSearchController,
          onChanged: (value) => setState(() {
            _feeSearch = value;
            _feePage = 0;
          }),
          decoration: InputDecoration(
            hintText: 'Search a person, business, or account',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _feeSearch.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _feeSearchController.clear();
                      setState(() {
                        _feeSearch = '';
                        _feePage = 0;
                      });
                    },
                    icon: const Icon(Icons.clear),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        Text('${summaries.length} accounts with fees',
            style: Theme.of(context).textTheme.labelLarge),
        if (pageItems.isEmpty)
          const Padding(
              padding: EdgeInsets.only(top: 18),
              child: Text(
                  'No transaction fees match this search and date range.')),
        for (final summary in pageItems)
          Card(
            elevation: 0,
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.storefront)),
              title: Text(summary.name),
              subtitle: Text(
                  '${summary.transactionCount} transactions · Total paid ${money(summary.totalPaid)}'),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Fees', style: Theme.of(context).textTheme.labelSmall),
                  Text(money(summary.fees),
                      style: const TextStyle(
                          color: Color(0xFF8F2638),
                          fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
        if (summaries.isNotEmpty)
          Row(children: [
            Text('${first + 1}–$last of ${summaries.length}'),
            const Spacer(),
            IconButton(
              tooltip: 'Previous page',
              onPressed:
                  page > 0 ? () => setState(() => _feePage = page - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${page + 1} / $pageCount'),
            IconButton(
              tooltip: 'Next page',
              onPressed: page + 1 < pageCount
                  ? () => setState(() => _feePage = page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ]),
      ],
    );
  }

  Widget _settings(BuildContext context) =>
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
        RadioGroup<bool>(
          groupValue: Theme.of(context).brightness == Brightness.dark,
          onChanged: (value) {
            if (value != null) widget.onThemeChanged(value);
          },
          child: const Column(
            children: [
              RadioListTile<bool>(title: Text('Light theme'), value: false),
              RadioListTile<bool>(title: Text('Dark theme'), value: true),
            ],
          ),
        ),
        const Divider(height: 28),
        Text('Notifications', style: Theme.of(context).textTheme.titleLarge),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: alerts,
          onChanged: updatingAlerts ? null : _setNotifications,
          title: const Text('M-Pesa receipt alerts'),
          subtitle: Text(alerts
              ? 'On-device alerts are enabled.'
              : 'Alerts are off or missing Android permission.'),
        ),
        const Divider(height: 28),
        Text('Spending safety', style: Theme.of(context).textTheme.titleLarge),
        _dailyLimitSettings(),
        const Divider(height: 28),
        Text('Data and sync', style: Theme.of(context).textTheme.titleLarge),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.date_range),
          title: const Text('Sync date range'),
          subtitle: Text(_rangeLabel(context, rangeStart!, rangeEnd!)),
          trailing: const Icon(Icons.chevron_right),
          onTap: _pickRange,
        ),
        if (!connected)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sms_outlined),
            title: const Text('Sync SMS receipts'),
            subtitle:
                const Text('Read your existing M-Pesa history on this device.'),
            trailing: IconButton(
                onPressed:
                    busy ? null : () => refresh(request: true, syncInbox: true),
                icon: const Icon(Icons.chevron_right)),
          ),
        const Divider(height: 28),
        Text('About', style: Theme.of(context).textTheme.titleLarge),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.info_outline),
          title: const Text('About PesaTrack'),
          subtitle: const Text('Privacy, app information, and limits'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _showAbout,
        ),
        if (error != null) Text(error!),
        if (busy) const LinearProgressIndicator(),
      ]);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('PesaTrack'), actions: [
        IconButton(
            onPressed: busy ? null : () => refresh(syncInbox: true),
            icon: const Icon(Icons.refresh),
            tooltip: 'Sync M-Pesa receipts'),
      ]),
      body: selectedTab == 0
          ? _dashboard(context, now)
          : selectedTab == 1
              ? _transfers()
              : selectedTab == 2
                  ? _fees()
                  : selectedTab == 3
                      ? _transactions()
                      : _settings(context),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedTab,
        onDestinationSelected: (index) => setState(() => selectedTab = index),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Dashboard'),
          NavigationDestination(
              icon: Icon(Icons.swap_horiz_rounded),
              selectedIcon: Icon(Icons.swap_horiz),
              label: 'Transfers'),
          NavigationDestination(
              icon: Icon(Icons.receipt_outlined),
              selectedIcon: Icon(Icons.receipt),
              label: 'Fees'),
          NavigationDestination(
              icon: Icon(Icons.list_alt_outlined),
              selectedIcon: Icon(Icons.list_alt),
              label: 'Transactions'),
          NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings'),
        ],
      ),
    );
  }
}

class _PartySummary {
  _PartySummary(this.name);

  final String name;
  int transactionCount = 0;
  int principal = 0;
  int fees = 0;

  int get totalPaid => principal + fees;
}

class _DailyTotals {
  _DailyTotals(this.date);
  final DateTime date;
  int received = 0;
  int spent = 0;
}

class _CashFlowPainter extends CustomPainter {
  _CashFlowPainter(this.days,
      {required this.spentColor,
      required this.receivedColor,
      required this.gridColor,
      required this.labelColor});
  final List<_DailyTotals> days;
  final Color spentColor, receivedColor, gridColor, labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (days.isEmpty) return;
    const left = 42.0, right = 8.0, top = 14.0, bottom = 29.0;
    final chart =
        Rect.fromLTRB(left, top, size.width - right, size.height - bottom);
    final maxValue = math.max(
        1,
        days.fold<int>(
            0, (max, day) => math.max(max, math.max(day.spent, day.received))));
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .6)
      ..strokeWidth = 1;
    final labels = TextStyle(color: labelColor, fontSize: 10);
    for (var i = 0; i <= 3; i++) {
      final y = chart.bottom - chart.height * i / 3;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
      final amount = (maxValue * i / 3).round();
      final text = amount >= 100000
          ? '${(amount / 100000).round()}k'
          : '${(amount / 100).round()}';
      _drawText(canvas, text, Offset(0, y - 6), labels, maxWidth: left - 5);
    }
    void drawLine(bool incoming, Color color) {
      final path = Path();
      final points = <Offset>[];
      for (var i = 0; i < days.length; i++) {
        final x = days.length == 1
            ? chart.center.dx
            : chart.left + chart.width * i / (days.length - 1);
        final value = incoming ? days[i].received : days[i].spent;
        final y = chart.bottom - chart.height * value / maxValue;
        points.add(Offset(x, y));
      }
      for (var i = 0; i < points.length; i++) {
        if (i == 0)
          path.moveTo(points[i].dx, points[i].dy);
        else
          path.lineTo(points[i].dx, points[i].dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round);
      for (final point in points)
        canvas.drawCircle(point, 2, Paint()..color = color);
    }

    drawLine(true, receivedColor);
    drawLine(false, spentColor);
    final labelCount = math.min(5, days.length);
    for (var i = 0; i < labelCount; i++) {
      final index = labelCount == 1
          ? 0
          : (i * (days.length - 1) / (labelCount - 1)).round();
      final day = days[index].date;
      final text = '${day.day}/${day.month}';
      final x = days.length == 1
          ? chart.center.dx
          : chart.left + chart.width * index / (days.length - 1);
      _drawText(canvas, text, Offset(x - 18, chart.bottom + 8), labels,
          maxWidth: 38);
    }
  }

  void _drawText(Canvas canvas, String value, Offset point, TextStyle style,
      {required double maxWidth}) {
    final painter = TextPainter(
        text: TextSpan(text: value, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1);
    painter.layout(maxWidth: maxWidth);
    painter.paint(canvas, point);
  }

  @override
  bool shouldRepaint(covariant _CashFlowPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.spentColor != spentColor ||
      oldDelegate.receivedColor != receivedColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor;
}
