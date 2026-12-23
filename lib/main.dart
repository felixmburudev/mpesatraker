import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const platform = MethodChannel('pesa_track/sms');
const _defaultExpenseCategories = [
  'Food',
  'Transport',
  'Rent',
  'Bills & utilities',
  'Shopping',
  'Entertainment & leisure',
  'Health & medication',
  'Education',
  'Other',
  'Friends to repay',
];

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
        title: 'M-Pesa Tracker',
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
                    'Before using M-Pesa Tracker, please review how it handles your information.',
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '• M-Pesa Tracker reads matching M-Pesa receipt SMS available on this phone, including older messages, to build your records and analytics.\n\n'
                    '• The date range you choose controls the dashboard and selected-range views. It does not limit the message history used by analytics.\n\n'
                    '• The app works offline. Messages and financial records stay on this phone. No SMS or other information is sent off the phone. M-Pesa Tracker has no ads.\n\n'
                    '• SMS access is required to sync. Notifications are optional. M-Pesa Tracker does not send or change payments.',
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
      helpText: 'Choose the dashboard date range',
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
                  Text('Choose your dashboard date range',
                      style: Theme.of(context).textTheme.headlineSmall,
                      textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text(
                    'All matching M-Pesa messages will be saved on this phone for analytics. This date range sets the dashboard’s starting view and can be changed later.',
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
        backgroundColor: const Color(0xFFF4F8F9),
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
                    foregroundPainter: _OrbitPainter(_animation.value),
                    child: child,
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(23),
                      child: Image.asset(
                        'assets/images/mpesa_tracker_splash.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text('M-Pesa Tracker',
                  style: TextStyle(
                      color: Color(0xFF0F3D31),
                      fontSize: 30,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              const Text('Your money, in focus',
                  style: TextStyle(color: Color(0xFF48645D), fontSize: 15)),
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
        ..color = const Color(0x240F3D31)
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
  Map<int, Map> _dailySummaries = {};
  int? _lastFulizaDebt;
  int? _lastMpesaBalance;
  int? _lastMpesaBalanceAt;
  int? _lastShwariBalance;
  int? _lastShwariBalanceAt;
  int? _lastPochiBalance;
  int? _lastPochiBalanceAt;
  bool busy = false, connected = false, alerts = false;
  bool trackingEnabled = true, updatingTracking = false;
  bool queued = false,
      queuedRequest = false,
      queuedSync = false,
      queuedFullResync = false;
  bool updatingAlerts = false;
  bool _balancesHidden = false;
  int selectedTab = 0;
  int _transactionPage = 0;
  String _transactionSearch = '';
  String _transactionFilter = 'All';
  String _transactionSort = 'Newest';
  String _transferFlow = 'Money in';
  String _feeSearch = '';
  String _analyticsPeriod = 'Selected dates';
  DateTimeRange? _customAnalyticsRange;
  int _transferPage = 0;
  int _feePage = 0;
  bool _savingLimit = false;
  int? _dailyLimit;
  List<String> _expenseCategories = _defaultExpenseCategories;
  String _friendCategory = 'Friends to repay';
  bool _savingCategory = false;
  Map<String, String> _partyExpenseCategories = {};
  bool _categoryPromptsEnabled = true;
  bool _categoryPromptSettingsReady = false;
  bool _categoryPromptRunning = false;
  bool _checkPromptsOnNextRefresh = true;
  int _categoryPromptCutoff = 0;
  final Set<String> _categoryPromptsDismissedThisLaunch = {};
  final TextEditingController _transactionSearchController =
      TextEditingController();
  final TextEditingController _feeSearchController = TextEditingController();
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
    _loadBalanceVisibility();
    _loadTrackingState();
    _prepareDashboard();
    _scheduleMidnightRefresh();
  }

  Future<void> _prepareDashboard() async {
    await _loadExpenseCategories();
    try {
      final promptSettings = await platform
          .invokeMapMethod<String, dynamic>('categoryPromptSettings');
      if (!mounted) return;
      setState(() {
        _categoryPromptsEnabled = promptSettings?['enabled'] as bool? ?? true;
        _categoryPromptCutoff =
            (promptSettings?['cutoff'] as num?)?.toInt() ?? 0;
        _categoryPromptSettingsReady = true;
      });
    } on PlatformException {
      _categoryPromptsEnabled = false;
      _categoryPromptCutoff = DateTime.now().millisecondsSinceEpoch;
      _categoryPromptSettingsReady = true;
    }
    if (mounted) await refresh(syncInbox: true);
  }

  Future<void> _loadBalanceVisibility() async {
    try {
      final hidden =
          await platform.invokeMethod<bool>('balancesHidden') ?? false;
      if (mounted) setState(() => _balancesHidden = hidden);
    } on PlatformException {
      // Keep balances visible if this preference cannot be loaded.
    }
  }

  Future<void> _toggleBalanceVisibility() async {
    final hidden = !_balancesHidden;
    setState(() => _balancesHidden = hidden);
    try {
      await platform
          .invokeMethod<bool>('setBalancesHidden', {'hidden': hidden});
    } on PlatformException {
      // The visibility change remains active for this app session.
    }
  }

  Future<void> _loadTrackingState() async {
    try {
      final enabled =
          await platform.invokeMethod<bool>('trackingEnabled') ?? true;
      if (mounted) setState(() => trackingEnabled = enabled);
    } on PlatformException {
      // Leave tracking enabled if the saved preference cannot be read.
    }
  }

  Future<void> _setTrackingEnabled(bool enabled) async {
    setState(() {
      updatingTracking = true;
      error = null;
    });
    try {
      final saved = await platform
              .invokeMethod<bool>('setTrackingEnabled', {'enabled': enabled}) ??
          false;
      if (!mounted) return;
      setState(() => trackingEnabled = saved);
      await refresh(syncInbox: saved);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => error = e.message ?? 'Tracking could not be updated.');
      }
    } finally {
      if (mounted) setState(() => updatingTracking = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPromptsOnNextRefresh = true;
      _loadExpenseCategories();
      _refreshRangeAndSync();
    }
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
    platform.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> refresh({
    bool request = false,
    bool syncInbox = false,
    bool fullResync = false,
  }) async {
    if (busy) {
      queued = true;
      queuedRequest = queuedRequest || request;
      queuedSync = queuedSync || syncInbox;
      queuedFullResync = queuedFullResync || fullResync;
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
      final tracking =
          await platform.invokeMethod<bool>('trackingEnabled') ?? true;
      final data = allowed && syncInbox
          ? await platform.invokeListMethod<dynamic>(
              fullResync ? 'resyncSms' : 'readLatestSms')
          : await platform.invokeListMethod<dynamic>('savedReceipts');
      final accountBalances =
          await platform.invokeMapMethod<String, dynamic>('accountBalances');
      final today = DateTime.now();
      final todayStart = DateTime(today.year, today.month, today.day);
      final recentStart = todayStart.subtract(const Duration(days: 29));
      final selectedStart = rangeStart ?? todayStart;
      final selectedEnd = rangeEnd ?? todayStart;
      final summaryRanges = await Future.wait([
        platform.invokeListMethod<dynamic>('dailySummaries', {
          'start': selectedStart.millisecondsSinceEpoch,
          'end': selectedEnd.millisecondsSinceEpoch,
        }),
        platform.invokeListMethod<dynamic>('dailySummaries', {
          'start': recentStart.millisecondsSinceEpoch,
          'end': todayStart.millisecondsSinceEpoch,
        }),
      ]);
      if (mounted) {
        setState(() {
          connected = allowed;
          alerts = enabled;
          trackingEnabled = tracking;
          rows = data?.whereType<Map>().toList() ?? [];
          _dailySummaries = {
            for (final summary in summaryRanges
                .expand((summaries) => summaries ?? const <dynamic>[])
                .whereType<Map>())
              summary['day'] as int: summary,
          };
          _lastFulizaDebt = (accountBalances?['fulizaDebt'] as num?)?.toInt();
          _lastMpesaBalance =
              (accountBalances?['mpesaBalance'] as num?)?.toInt();
          _lastMpesaBalanceAt =
              (accountBalances?['mpesaBalanceAt'] as num?)?.toInt();
          _lastShwariBalance =
              (accountBalances?['shwariBalance'] as num?)?.toInt();
          _lastShwariBalanceAt =
              (accountBalances?['shwariBalanceAt'] as num?)?.toInt();
          _lastPochiBalance =
              (accountBalances?['pochiBalance'] as num?)?.toInt();
          _lastPochiBalanceAt =
              (accountBalances?['pochiBalanceAt'] as num?)?.toInt();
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
        unawaited(_maybePromptUncategorizedPayments());
        if (queued) {
          final nextRequest = queuedRequest;
          final nextSync = queuedSync;
          final nextFullResync = queuedFullResync;
          queued = false;
          queuedRequest = false;
          queuedSync = false;
          queuedFullResync = false;
          refresh(
            request: nextRequest,
            syncInbox: nextSync,
            fullResync: nextFullResync,
          );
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
      });
    } on PlatformException {
      // Daily limit settings remain unavailable only if native storage fails.
    }
  }

  Future<void> _loadExpenseCategories() async {
    try {
      final data = await platform
          .invokeMapMethod<String, dynamic>('expenseCategoryData');
      if (!mounted || data == null) return;
      final categories =
          (data['categories'] as List<dynamic>?)?.whereType<String>().toList();
      final rawAssignments = data['assignments'];
      final assignments = rawAssignments is Map
          ? rawAssignments.map<String, String>(
              (key, value) => MapEntry(key.toString(), value.toString()))
          : <String, String>{};
      setState(() {
        if (categories != null) {
          _expenseCategories = categories;
        }
        _friendCategory =
            data['friendCategory'] as String? ?? 'Friends to repay';
        _partyExpenseCategories = assignments;
      });
    } on PlatformException {
      // Default categories and automatic suggestions still work offline.
    }
  }

  String _partyCategoryKey(String party) =>
      party.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  String? _suggestExpenseCategory(String? party) {
    if (party == null || party.trim().isEmpty) return null;
    final name = party.toLowerCase();
    bool hasAny(List<String> words) => words.any(
          (word) => RegExp('\\b${RegExp.escape(word)}\\b').hasMatch(name),
        );
    if (hasAny([
      'food',
      'hotel',
      'restaurant',
      'cafe',
      'eatery',
      'kitchen',
      'pizza',
      'chicken',
      'butchery',
      'grocery',
      'groceries',
      'supermarket',
    ])) {
      return 'Food';
    }
    if (hasAny([
      'transport',
      'logistics',
      'travel',
      'taxi',
      'uber',
      'bolt',
      'matatu',
      'bus',
      'fuel',
      'petrol',
      'airline',
      'express',
      'courier',
    ])) {
      return 'Transport';
    }
    if (hasAny(['rent', 'landlord', 'housing', 'apartment', 'property'])) {
      return 'Rent';
    }
    if (hasAny([
      'bet',
      'betika',
      'sportybet',
      'odibets',
      'sportpesa',
      'casino',
      'netflix',
      'showmax',
      'cinema',
      'leisure',
      'entertainment',
      'gaming',
    ])) {
      return 'Entertainment & leisure';
    }
    if (hasAny([
      'pharmacy',
      'chemist',
      'hospital',
      'clinic',
      'medical',
      'health',
      'medicine',
    ])) {
      return 'Health & medication';
    }
    if (hasAny([
      'water',
      'electricity',
      'power',
      'kplc',
      'internet',
      'airtime',
      'safaricom',
      'utility',
    ])) {
      return 'Bills & utilities';
    }
    if (hasAny(['school', 'college', 'university', 'tuition', 'education'])) {
      return 'Education';
    }
    if (hasAny(['shop', 'store', 'mall', 'market'])) return 'Shopping';
    return null;
  }

  String? _expenseCategory(Map row) {
    if (row['kind'] != 'Payment') return null;
    final party = (row['party'] as String?)?.trim();
    if (party == null || party.isEmpty) return null;
    final category = _partyExpenseCategories[_partyCategoryKey(party)] ??
        _suggestExpenseCategory(party);
    return _expenseCategories.contains(category) ? category : null;
  }

  Future<bool> _setPartyExpenseCategory(
    String party,
    String? category, {
    bool showFeedback = true,
  }) async {
    try {
      final saved =
          await platform.invokeMethod<bool>('setPartyExpenseCategory', {
        'party': party,
        'category': category ?? '',
      });
      if (saved != true) return false;
      if (!mounted) return false;
      setState(() {
        final key = _partyCategoryKey(party);
        if (category == null) {
          _partyExpenseCategories.remove(key);
        } else {
          _partyExpenseCategories[key] = category;
        }
      });
      if (showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Spending type saved')),
        );
      }
      return true;
    } on PlatformException catch (e) {
      if (mounted && showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save expense type.')),
        );
      }
      return false;
    }
  }

  List<Map> _uncategorizedPromptCandidates() {
    if (!_categoryPromptsEnabled || !_categoryPromptSettingsReady) return [];
    final candidates = rows.where((row) {
      if (row['kind'] != 'Payment' || _expenseCategory(row) != null) {
        return false;
      }
      final party = (row['party'] as String?)?.trim();
      if (party == null || party.isEmpty) return false;
      final receivedAt = row['messageDate'] as int? ?? row['date'] as int? ?? 0;
      final receiptId = row['receiptId']?.toString() ?? row['code'].toString();
      return receivedAt > _categoryPromptCutoff &&
          !_categoryPromptsDismissedThisLaunch.contains(receiptId);
    }).toList()
      ..sort((a, b) => (a['messageDate'] as int? ?? a['date'] as int? ?? 0)
          .compareTo(b['messageDate'] as int? ?? b['date'] as int? ?? 0));
    return candidates;
  }

  Future<void> _maybePromptUncategorizedPayments() async {
    if (!mounted ||
        busy ||
        _categoryPromptRunning ||
        !_categoryPromptSettingsReady ||
        !_categoryPromptsEnabled ||
        !_checkPromptsOnNextRefresh) {
      return;
    }
    _checkPromptsOnNextRefresh = false;
    _categoryPromptRunning = true;
    try {
      while (mounted && _categoryPromptsEnabled) {
        final candidates = _uncategorizedPromptCandidates();
        if (candidates.isEmpty) break;
        final row = candidates.first;
        final receiptId =
            row['receiptId']?.toString() ?? row['code'].toString();
        final party = (row['party'] as String).trim();
        final selection = await _promptExpenseCategory(party);
        if (!mounted) break;
        if (selection?.action == 'never') {
          await platform.invokeMethod<bool>('setCategoryPromptsEnabled', {
            'enabled': false,
          });
          setState(() => _categoryPromptsEnabled = false);
          break;
        }
        if (selection?.action == 'save' && selection?.category != null) {
          final saved = await _setPartyExpenseCategory(
            party,
            selection!.category,
            showFeedback: false,
          );
          if (!saved) _categoryPromptsDismissedThisLaunch.add(receiptId);
        } else {
          _categoryPromptsDismissedThisLaunch.add(receiptId);
        }
      }
    } on PlatformException {
      // Keep uncategorized receipts available for a later app launch.
    } finally {
      _categoryPromptRunning = false;
    }
  }

  Future<({String action, String? category})?> _promptExpenseCategory(
    String party,
  ) {
    String? selectedCategory;
    return showDialog<({String action, String? category})>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Choose a spending type'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('What was your payment to $party for?'),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selectedCategory,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Spending type',
                  border: OutlineInputBorder(),
                ),
                items: _expenseCategories
                    .map((category) => DropdownMenuItem(
                          value: category,
                          child: Text(category,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ))
                    .toList(),
                onChanged: (value) => update(() => selectedCategory = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Dismiss'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(
                  dialogContext, (action: 'never', category: null)),
              child: const Text("Don't ask again"),
            ),
            FilledButton(
              onPressed: selectedCategory == null
                  ? null
                  : () => Navigator.pop(dialogContext,
                      (action: 'save', category: selectedCategory)),
              child: const Text('Save type'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _categoryOperation(
      String message, Future<void> Function() operation) async {
    if (_savingCategory) return;
    setState(() => _savingCategory = true);
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
            content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 18),
          Expanded(child: Text('Saving changes…')),
        ])),
      ),
    );
    try {
      await Future.wait([
        operation(),
        Future<void>.delayed(const Duration(milliseconds: 400))
      ]);
      await _loadExpenseCategories();
      if (!mounted) return;
      navigator.pop();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } on PlatformException catch (e) {
      if (!mounted) return;
      navigator.pop();
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save changes.')));
    } finally {
      if (mounted) setState(() => _savingCategory = false);
    }
  }

  Future<void> _editCategory([String? old]) async {
    var input = old ?? '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(old == null ? 'Add spending type' : 'Edit spending type'),
        content: TextFormField(
          initialValue: input,
          onChanged: (value) => input = value,
          autofocus: true,
          maxLength: 32,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              labelText: 'Category name', border: OutlineInputBorder()),
          onFieldSubmitted: (value) {
            if (value.trim().isNotEmpty)
              Navigator.pop(dialogContext, value.trim());
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                final value = input.trim();
                if (value.isNotEmpty) Navigator.pop(dialogContext, value);
              },
              child: const Text('Save')),
        ],
      ),
    );
    if (name == null || !mounted || name == old) return;
    await _categoryOperation(
        old == null ? 'Spending type added' : 'Spending type updated',
        () async {
      if (old == null) {
        await platform
            .invokeListMethod<String>('addExpenseCategory', {'name': name});
      } else {
        await platform.invokeMethod<bool>(
            'changeExpenseCategory', {'old': old, 'replacement': name});
      }
    });
  }

  Future<void> _deleteCategory(String category) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete spending type?'),
        content: Text(
            'Assignments to $category will be cleared. Transactions will be kept.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _categoryOperation('Spending type deleted', () async {
      await platform
          .invokeMethod<bool>('changeExpenseCategory', {'old': category});
    });
  }

  Future<void> _deleteTransaction(Map row) async {
    final receiptId = row['receiptId'] as String? ?? row['code'] as String?;
    if (receiptId == null || receiptId.isEmpty) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: const Text(
          'It will be removed from spending reports and wallet balances. You can undo this briefly after deleting it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      final deleted = await platform
              .invokeMethod<bool>('deleteReceipt', {'receiptId': receiptId}) ??
          false;
      if (!deleted) return;
      await refresh(syncInbox: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Transaction deleted'),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _restoreDeletedTransaction(receiptId),
            ),
          ),
        );
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not delete transaction.')),
        );
      }
    }
  }

  Future<void> _restoreDeletedTransaction(String receiptId) async {
    try {
      await platform
          .invokeMethod<bool>('restoreReceipt', {'receiptId': receiptId});
      if (mounted) await refresh(syncInbox: false);
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e.message ?? 'Could not restore transaction.')),
        );
      }
    }
  }

  Future<void> _manageCategories() async {
    final selection =
        await showModalBottomSheet<({String action, String? category})>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .75,
          child: Column(children: [
            const ListTile(title: Text('Manage spending types')),
            Expanded(
                child: ListView.builder(
              itemCount: _expenseCategories.length,
              itemBuilder: (_, index) {
                final category = _expenseCategories[index];
                return ListTile(
                  title: Text(category),
                  subtitle: category == _friendCategory
                      ? const Text('Tracks money to be returned')
                      : null,
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) => Navigator.pop(
                        sheetContext, (action: action, category: category)),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                );
              },
            )),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(
                    sheetContext, (action: 'add', category: null)),
                icon: const Icon(Icons.add),
                label: const Text('Add spending type'),
              ),
            ),
          ]),
        ),
      ),
    );
    if (!mounted || selection == null) return;
    if (selection.action == 'delete') {
      await _deleteCategory(selection.category!);
    } else {
      await _editCategory(selection.category);
    }
  }

  Widget _expenseCategorySettings() => Card(
        elevation: 0,
        child: ListTile(
          leading: const Icon(Icons.category_outlined),
          title: const Text('Manage spending types'),
          subtitle: Text('${_expenseCategories.length} categories'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _savingCategory ? null : _manageCategories,
        ),
      );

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

  Future<void> _editDailyLimit() async {
    var input = _dailyLimit == null ? '' : _limitInput(_dailyLimit!);
    String? validation;
    final limit = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: const Text('Daily spending limit'),
                  content: TextFormField(
                    initialValue:
                        _dailyLimit == null ? '' : _limitInput(_dailyLimit!),
                    onChanged: (value) => input = value,
                    autofocus: true,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      prefixText: 'KSh ',
                      labelText: 'Daily limit',
                      border: const OutlineInputBorder(),
                      errorText: validation,
                    ),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () {
                          final value = _parseLimit(input);
                          if (value == null) {
                            update(() => validation =
                                'Enter an amount greater than zero.');
                          } else {
                            Navigator.pop(dialogContext, value);
                          }
                        },
                        child: const Text('Save limit')),
                  ],
                ));
      },
    );
    if (limit != null && mounted) await _saveLimitValue(limit);
  }

  Future<void> _saveLimitValue(int limit) async {
    setState(() => _savingLimit = true);
    try {
      await Future.wait([
        platform.invokeMethod<bool>('setDailyLimit', {'limit': limit}),
        Future<void>.delayed(const Duration(milliseconds: 400)),
      ]);
      if (!mounted) return;
      setState(() => _dailyLimit = limit == 0 ? null : limit);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(limit == 0 ? 'Daily limit removed' : 'Daily limit saved'),
      ));
    } on PlatformException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save limit.')),
        );
    } finally {
      if (mounted) setState(() => _savingLimit = false);
    }
  }

  Widget _dailyLimitSettings() => Card(
        elevation: 0,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.speed_rounded),
            title: const Text('Daily spending limit'),
            subtitle: Text(
                _dailyLimit == null ? 'No limit set' : money(_dailyLimit!)),
            trailing: _savingLimit
                ? const SizedBox.square(
                    dimension: 22, child: CircularProgressIndicator())
                : const Icon(Icons.edit_outlined),
            onTap: _savingLimit ? null : _editDailyLimit,
          ),
          if (_dailyLimit != null)
            TextButton(
                onPressed: _savingLimit ? null : () => _saveLimitValue(0),
                child: const Text('Remove limit')),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
                'Get a warning when your daily spending reaches this amount.'),
          ),
        ]),
      );

  void _showAbout() => showAboutDialog(
        context: context,
        applicationName: 'M-Pesa Tracker',
        applicationVersion: '1.0.0',
        applicationIcon: const Icon(Icons.account_balance_wallet_rounded),
        applicationLegalese:
            'M-Pesa Tracker works offline. Matching M-Pesa SMS and financial records stay on this phone. No SMS or other information is sent off the phone. The app has no ads.',
        children: const [
          SizedBox(height: 12),
          Text(
            'M-Pesa Tracker can read all matching M-Pesa receipt messages available in your inbox, including older messages, to build analytics. Your selected date range controls dashboard views and does not restrict the local message history. The app does not send or change payments. Daily spending limits provide warnings and cannot prevent a payment.',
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

  int _transactionFee(Map row) => row['fee'] as int? ?? 0;

  int _fulizaInterest(Map row) => row['accessFee'] as int? ?? 0;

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
    int eventTime(Map row) =>
        row['debtDate'] as int? ??
        row['messageDate'] as int? ??
        row['date'] as int;
    chronological.sort((a, b) => eventTime(a).compareTo(eventTime(b)));

    int? outstanding;
    final repayments = <String, int>{};
    for (final row in chronological) {
      final explicitDebt = row['debt'] as int?;
      final previousDebt = outstanding;
      if (explicitDebt != null) {
        if (row['kind'] == 'Received' &&
            row['account'] != 'Pochi' &&
            previousDebt != null &&
            explicitDebt < previousDebt) {
          repayments[row['code'] as String] = previousDebt - explicitDebt;
        }
        outstanding = explicitDebt;
      } else if (row['kind'] == 'Fuliza repayment' &&
          row['fulizaFullyRepaid'] == true) {
        outstanding = 0;
      } else if (row['kind'] == 'Fuliza repayment' && outstanding != null) {
        outstanding = math.max(0, outstanding - (row['amount'] as int));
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
      helpText: 'Choose the dashboard date range',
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

  DateTime? _earliestMessageDate() {
    int? timestamp;
    for (final row in rows) {
      final value = row['messageDate'] as int? ?? row['date'] as int?;
      if (value != null && (timestamp == null || value < timestamp)) {
        timestamp = value;
      }
    }
    if (timestamp == null) return null;
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    return DateTime(date.year, date.month, date.day);
  }

  DateTimeRange _analyticsDateRange(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    switch (_analyticsPeriod) {
      case 'Last week':
        return DateTimeRange(
            start: today.subtract(const Duration(days: 6)), end: today);
      case 'Last month':
        return DateTimeRange(
          start: DateTime(now.year, now.month - 1, 1),
          end: DateTime(now.year, now.month, 0),
        );
      case 'Last year':
        return DateTimeRange(
          start: DateTime(now.year - 1),
          end: DateTime(now.year - 1, 12, 31),
        );
      case 'This year':
        return DateTimeRange(start: DateTime(now.year), end: today);
      case 'All history':
        return DateTimeRange(
          start: _earliestMessageDate() ?? today,
          end: today,
        );
      case 'Custom':
        return _customAnalyticsRange ??
            DateTimeRange(
              start: rangeStart ?? DateTime(now.year, now.month),
              end: rangeEnd ?? today,
            );
      default:
        return DateTimeRange(
          start: rangeStart ?? DateTime(now.year, now.month),
          end: rangeEnd ?? today,
        );
    }
  }

  bool _inDateRange(DateTime date, DateTimeRange filter) {
    final day = DateTime(date.year, date.month, date.day);
    return !day.isBefore(filter.start) && !day.isAfter(filter.end);
  }

  Future<void> _pickAnalyticsRange(DateTime now) async {
    final current = _analyticsDateRange(now);
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: current,
      helpText: 'Choose analytics dates',
    );
    if (selected == null || !mounted) return;
    setState(() {
      _analyticsPeriod = 'Custom';
      _customAnalyticsRange = DateTimeRange(
        start: DateTime(
            selected.start.year, selected.start.month, selected.start.day),
        end: DateTime(selected.end.year, selected.end.month, selected.end.day),
      );
      _feePage = 0;
    });
  }

  Widget _analyticsDateFilters(DateTime now) {
    const filters = [
      'Selected dates',
      'Last week',
      'Last month',
      'Last year',
      'This year',
      'All history',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Analytics period', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 2,
          children: [
            for (final filter in filters)
              ChoiceChip(
                label: Text(filter),
                selected: _analyticsPeriod == filter,
                onSelected: (_) => setState(() {
                  _analyticsPeriod = filter;
                  _feePage = 0;
                }),
              ),
            ActionChip(
              avatar: const Icon(Icons.calendar_month_outlined, size: 18),
              label: const Text('Custom'),
              onPressed: () => _pickAnalyticsRange(now),
            ),
          ],
        ),
        Text(
          '${_rangeLabel(context, _analyticsDateRange(now).start, _analyticsDateRange(now).end)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  List<_PartySummary> _partyTotals(String kind, {DateTimeRange? dateRange}) {
    final totals = <String, _PartySummary>{};
    for (final row in rows) {
      if (row['kind'] != kind) continue;
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (dateRange != null ? !_inDateRange(date, dateRange) : !_inRange(date))
        continue;
      final party = (row['party'] as String?)?.trim();
      final name = party == null || party.isEmpty ? 'Unknown' : party;
      final summary =
          totals.putIfAbsent(name.toLowerCase(), () => _PartySummary(name));
      summary.transactionCount++;
      summary.principal += row['amount'] as int;
      summary.fees += _transactionFee(row);
    }
    final summaries = totals.values.toList()
      ..sort((a, b) => kind == 'Payment'
          ? (b.principal + b.fees).compareTo(a.principal + a.fees)
          : b.principal.compareTo(a.principal));
    return summaries;
  }

  List<_DailyTotals> _dailyTotals(
    DateTime start,
    DateTime end, {
    bool respectSelectedRange = true,
  }) {
    final values = <DateTime, _DailyTotals>{};
    for (var day = start;
        !day.isAfter(end);
        day = day.add(const Duration(days: 1))) {
      final normalized = DateTime(day.year, day.month, day.day);
      values[normalized] = _DailyTotals(normalized);
    }
    for (final entry in values.entries) {
      final summary = _dailySummaries[entry.key.millisecondsSinceEpoch];
      if (summary != null) {
        entry.value.received = summary['received'] as int? ?? 0;
        entry.value.spent = summary['spent'] as int? ?? 0;
      }
    }
    final repayments = _friendBalances().repayments;
    for (final row in rows) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if ((respectSelectedRange && !_inRange(date)) ||
          date.isAfter(DateTime.now())) {
        continue;
      }
      final day = DateTime(date.year, date.month, date.day);
      final totals = values[day];
      if (totals == null) continue;
      if (row['kind'] == 'Received') {
        totals.received -= repayments[row['receiptId'] ?? row['code']] ?? 0;
      }
    }
    return values.values.toList();
  }

  ({int outstanding, Map<Object?, int> repayments}) _friendBalances() {
    final owed = <String, int>{};
    final repayments = <Object?, int>{};
    if (_friendCategory.isEmpty)
      return (outstanding: 0, repayments: repayments);
    final chronological = List<Map>.from(rows)
      ..sort((a, b) => (a['date'] as int).compareTo(b['date'] as int));
    for (final row in chronological) {
      final party = (row['party'] as String?)?.trim();
      if (party == null ||
          party.isEmpty ||
          (row['date'] as int) > DateTime.now().millisecondsSinceEpoch)
        continue;
      final key = _partyCategoryKey(party);
      final amount = row['amount'] as int? ?? 0;
      if (row['kind'] == 'Payment' &&
          _expenseCategory(row) == _friendCategory) {
        owed[key] = (owed[key] ?? 0) + amount;
      } else if (row['kind'] == 'Received' && (owed[key] ?? 0) > 0) {
        final settled = math.min(amount, owed[key]!).toInt();
        owed[key] = owed[key]! - settled;
        repayments[row['receiptId'] ?? row['code']] = settled;
      }
    }
    return (
      outstanding: owed.values.fold<int>(0, (sum, value) => sum + value),
      repayments: repayments
    );
  }

  List<MapEntry<String, int>> _expenseCategoryTotals() {
    final totals = <String, int>{};
    for (final row in rows) {
      if (row['kind'] != 'Payment' && row['kind'] != 'Fuliza') continue;
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) continue;
      final amount = _rowSpending(row);
      if (amount <= 0) continue;
      final category = _expenseCategory(row) ?? 'Uncategorized';
      totals.update(category, (total) => total + amount,
          ifAbsent: () => amount);
    }
    return totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  Widget _expenseCategoryBreakdown() {
    final totals = _expenseCategoryTotals();
    final maxAmount = totals.isEmpty ? 1 : totals.first.value;
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Spending by type',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 3),
            Text(_rangeLabel(context, rangeStart!, rangeEnd!),
                style: Theme.of(context).textTheme.bodySmall),
            if (totals.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: Text('No spending in this date range yet.'),
              ),
            for (final entry in totals) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Text(entry.key)),
                Text(money(entry.value),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 5),
              LinearProgressIndicator(value: entry.value / maxAmount),
            ],
          ],
        ),
      ),
    );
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

  ({
    int currentSpend,
    int previousSpend,
    int? projection,
    String note,
    bool hasPreviousMonth,
  }) _monthlySpendProjection(DateTime now) {
    final thisMonth = DateTime(now.year, now.month);
    final nextMonth = DateTime(now.year, now.month + 1);
    final daysInMonth = nextMonth.difference(thisMonth).inDays;
    final previousMonth = DateTime(now.year, now.month - 1);
    final previousMonthEnd = thisMonth.subtract(const Duration(days: 1));
    final daysInPreviousMonth = thisMonth.difference(previousMonth).inDays;

    var currentSpend = 0;
    var previousSpend = 0;
    for (final row in rows) {
      if (row['kind'] != 'Payment' && row['kind'] != 'Fuliza') continue;
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (date.isAfter(now)) continue;
      final amount = _rowSpending(row);
      if (date.year == now.year && date.month == now.month) {
        currentSpend += amount;
      } else if (date.year == previousMonth.year &&
          date.month == previousMonth.month) {
        previousSpend += amount;
      }
    }

    final selectedStart = rangeStart;
    final selectedEnd = rangeEnd;
    final currentMonthCovered = selectedStart != null &&
        selectedEnd != null &&
        !selectedStart.isAfter(thisMonth) &&
        !selectedEnd.isBefore(DateTime(now.year, now.month, now.day));
    final previousMonthCovered = selectedStart != null &&
        selectedEnd != null &&
        !selectedStart.isAfter(previousMonth) &&
        !selectedEnd.isBefore(previousMonthEnd);
    final completeDays = now.day - 1;

    if (!currentMonthCovered) {
      return (
        currentSpend: currentSpend,
        previousSpend: previousSpend,
        projection: null,
        note: 'Select a range covering this month to see a projection.',
        hasPreviousMonth: previousMonthCovered,
      );
    }
    if (completeDays < 7) {
      return (
        currentSpend: currentSpend,
        previousSpend: previousSpend,
        projection: null,
        note: 'A projection appears after the first 7 complete days.',
        hasPreviousMonth: previousMonthCovered,
      );
    }

    final minutesToday = now.hour * 60 + now.minute;
    final elapsedDayFraction =
        (completeDays + minutesToday / (24 * 60)).clamp(1.0, daysInMonth);
    final currentDailyPace = currentSpend / elapsedDayFraction;
    final currentWeight = previousMonthCovered
        ? (.35 + .55 * ((completeDays - 7) / math.max(1, daysInMonth - 8)))
            .clamp(.35, .90)
        : 1.0;
    final previousDailyPace =
        daysInPreviousMonth == 0 ? 0.0 : previousSpend / daysInPreviousMonth;
    final blendedDailyPace = previousMonthCovered
        ? currentDailyPace * currentWeight +
            previousDailyPace * (1 - currentWeight)
        : currentDailyPace;
    final projectedSpend = math
        .max(
          currentSpend,
          (blendedDailyPace * daysInMonth).round(),
        )
        .toInt();
    return (
      currentSpend: currentSpend,
      previousSpend: previousSpend,
      projection: projectedSpend,
      note: previousMonthCovered
          ? 'Blends this month’s pace with last month’s daily average.'
          : 'Last month is outside the synced range; using this month’s pace.',
      hasPreviousMonth: previousMonthCovered,
    );
  }

  Widget _periodControls(DateTime now) {
    final start = rangeStart ?? DateTime(now.year, now.month);
    final end = rangeEnd ?? DateTime(now.year, now.month, now.day);
    final isMonthToDate = start.year == now.year &&
        start.month == now.month &&
        start.day == 1 &&
        end.year == now.year &&
        end.month == now.month &&
        end.day == now.day;
    return Row(
      children: [
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: _pickRange,
            icon: const Icon(Icons.calendar_month_rounded),
            label: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _rangeLabel(context, start, end),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            style: FilledButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        if (!isMonthToDate) ...[
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: 'Return to month to date',
            onPressed: _resetMonthToDate,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
        ],
        const SizedBox(width: 8),
        IconButton.filledTonal(
          tooltip: 'Refresh latest messages',
          onPressed: busy || !trackingEnabled
              ? null
              : () => refresh(request: !connected, syncInbox: true),
          icon: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded),
        ),
      ],
    );
  }

  Widget _dailyFlowCard({
    required DateTime day,
    required DateTime today,
    required int received,
    required int spent,
  }) {
    final yesterday = today.subtract(const Duration(days: 1));
    final title = day == today
        ? 'Today'
        : day == yesterday
            ? 'Yesterday'
            : MaterialLocalizations.of(context).formatShortDate(day);
    return SizedBox(
      width: 220,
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
  }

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

  Widget _balanceCard(
    int? wallet,
    int? shwariWallet,
    int? pochiWallet,
    int? debt,
  ) {
    final hasBalance = wallet != null ||
        shwariWallet != null ||
        pochiWallet != null ||
        debt != null;
    final balance =
        (wallet ?? 0) + (shwariWallet ?? 0) + (pochiWallet ?? 0) - (debt ?? 0);
    final colors = Theme.of(context).colorScheme;
    final amountLabel = (int? amount) => !_balancesHidden
        ? amount == null
            ? '—'
            : money(amount)
        : '••••••';

    Widget accountTile(String title, int? amount, {bool isDebt = false}) {
      final debtColor = const Color(0xFFB3263E);
      final highlighted = isDebt && (amount ?? 0) > 0;
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: highlighted
                ? debtColor.withValues(alpha: .12)
                : colors.surfaceContainerHighest.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(14),
            border: highlighted
                ? Border.all(color: debtColor.withValues(alpha: .45))
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: highlighted ? debtColor : colors.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                amountLabel(amount),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: highlighted ? debtColor : colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total balance',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _balancesHidden ? 'Show balances' : 'Hide balances',
                  onPressed: _toggleBalanceVisibility,
                  icon: Icon(_balancesHidden
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined),
                ),
              ],
            ),
            Text(
              hasBalance ? amountLabel(balance) : '—',
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 30,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                accountTile('M-Pesa', wallet),
                const SizedBox(width: 10),
                accountTile('Pochi', pochiWallet),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                accountTile('M-Shwari savings', shwariWallet),
                const SizedBox(width: 10),
                accountTile('Fuliza debt', debt, isDebt: true),
              ],
            ),
          ],
        ),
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
    final friends = _friendBalances();
    final today = DateTime(now.year, now.month, now.day);
    final repayments = _debtLedger().repayments;
    final start = rangeStart ?? DateTime(now.year, now.month);
    final end = rangeEnd ?? today;
    int? wallet = _lastMpesaBalance;
    int? walletTimestamp = _lastMpesaBalanceAt;
    int? shwariWallet = _lastShwariBalance;
    int? shwariWalletTimestamp = _lastShwariBalanceAt;
    int? pochiWallet = _lastPochiBalance;
    int? pochiWalletTimestamp = _lastPochiBalanceAt;
    final debt = _lastFulizaDebt ?? _debtLedger().outstanding;
    var rangeIncome = 0, rangeSpent = 0;
    var todaySpent = 0;
    var incomeCount = 0, outgoingCount = 0;
    for (final row in rows) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (date.isAfter(now)) continue;
      if (wallet == null && row['wallet'] is int) {
        wallet = row['wallet'] as int;
        walletTimestamp = row['date'] as int;
      }
      if (shwariWallet == null && row['shwariWallet'] is int) {
        shwariWallet = row['shwariWallet'] as int;
        shwariWalletTimestamp = row['date'] as int;
      }
      if (pochiWallet == null && row['pochiWallet'] is int) {
        pochiWallet = row['pochiWallet'] as int;
        pochiWalletTimestamp = row['date'] as int;
      }
      final day = DateTime(date.year, date.month, date.day);
      final inSelectedRange = _inRange(date);
      if (row['kind'] == 'Received' && inSelectedRange) {
        rangeIncome += (row['amount'] as int) -
            (friends.repayments[row['receiptId'] ?? row['code']] ?? 0);
        incomeCount++;
      }
      if (row['kind'] == 'Payment' || row['kind'] == 'Fuliza') {
        final total = _rowSpending(row);
        if (inSelectedRange) {
          rangeSpent += total;
          outgoingCount++;
        }
        if (day == today) todaySpent += total;
      }
    }
    // Some reversal receipts omit the updated wallet balance. In that case,
    // subtract the reversal from the most recent SMS balance snapshot.
    if (wallet != null && walletTimestamp != null) {
      for (final row in rows) {
        if (row['wallet'] is int) continue;
        final timestamp = row['date'] as int;
        if (timestamp <= walletTimestamp ||
            timestamp > now.millisecondsSinceEpoch) {
          continue;
        }
        if (row['kind'] == 'Reversal') {
          final reversal = (row['amount'] as int? ?? 0) + _rowFees(row);
          wallet = wallet! +
              (row['reversalDirection'] == 'credit' ? reversal : -reversal);
        } else if (row['kind'] == 'Account transfer') {
          final amount = row['amount'] as int? ?? 0;
          final fee = _rowFees(row);
          if (row['transferDirection'] == 'M-Pesa to M-Shwari') {
            wallet = wallet! - amount - fee;
          } else if (row['transferDirection'] == 'M-Shwari to M-Pesa') {
            wallet = wallet! + amount - fee;
          } else if (row['transferDirection'] == 'Pochi to M-Pesa') {
            wallet = wallet! + amount - fee;
          } else if (row['transferDirection'] == 'M-Pesa to Pochi') {
            wallet = wallet! - amount - fee;
          }
        }
      }
    }
    if (shwariWallet != null && shwariWalletTimestamp != null) {
      for (final row in rows) {
        if (row['kind'] != 'Account transfer' || row['shwariWallet'] is int) {
          continue;
        }
        final timestamp = row['date'] as int;
        if (timestamp <= shwariWalletTimestamp ||
            timestamp > now.millisecondsSinceEpoch) {
          continue;
        }
        final amount = row['amount'] as int? ?? 0;
        if (row['transferDirection'] == 'M-Pesa to M-Shwari') {
          shwariWallet = shwariWallet! + amount;
        } else if (row['transferDirection'] == 'M-Shwari to M-Pesa') {
          shwariWallet = shwariWallet! - amount;
        }
      }
    }
    if (pochiWallet != null && pochiWalletTimestamp != null) {
      for (final row in rows) {
        if (row['kind'] != 'Account transfer' || row['pochiWallet'] is int) {
          continue;
        }
        final timestamp = row['date'] as int;
        if (timestamp <= pochiWalletTimestamp ||
            timestamp > now.millisecondsSinceEpoch) {
          continue;
        }
        final amount = row['amount'] as int? ?? 0;
        if (row['transferDirection'] == 'M-Pesa to Pochi') {
          pochiWallet = pochiWallet! + amount;
        } else if (row['transferDirection'] == 'Pochi to M-Pesa') {
          pochiWallet = pochiWallet! - amount;
        }
      }
    }
    final daily = _dailyTotals(start, end);
    final recentDaily = _dailyTotals(
      today.subtract(const Duration(days: 29)),
      today,
      respectSelectedRange: false,
    );
    final maroon = const Color(0xFF8F2638);
    final green = const Color(0xFF147D5A);
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (busy)
            const LinearProgressIndicator(
                semanticsLabel: 'Syncing M-Pesa receipts'),
          _periodControls(now),
          if (!trackingEnabled)
            Card(
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.pause_circle_outline_rounded),
                title: const Text('M-Pesa tracking is paused'),
                subtitle: const Text(
                    'Messages and wallet balances will stay unchanged.'),
                trailing: TextButton(
                  onPressed: () => setState(() => selectedTab = 4),
                  child: const Text('Settings'),
                ),
              ),
            ),
          const SizedBox(height: 12),
          _balanceCard(
            wallet,
            shwariWallet,
            pochiWallet,
            debt,
          ),
          SizedBox(
            height: 126,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: recentDaily.length,
              separatorBuilder: (_, __) => const SizedBox(width: 2),
              itemBuilder: (context, index) {
                final item = recentDaily[recentDaily.length - index - 1];
                return _dailyFlowCard(
                  day: item.date,
                  today: today,
                  received: item.received,
                  spent: item.spent,
                );
              },
            ),
          ),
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
          if (friends.outstanding > 0)
            Card(
              elevation: 0,
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.people_outline_rounded),
                title: const Text('Friends to repay'),
                subtitle: const Text('Outstanding from tracked payments'),
                trailing: Text(
                    _balancesHidden ? '••••••' : money(friends.outstanding),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          _dailyLimitCard(todaySpent),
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
          _expenseCategoryBreakdown(),
          if (error != null) Text(error!),
          if (trackingEnabled && (!connected || !alerts))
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
            _activityTile(row, repayments, allowDelete: true),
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

  Widget _activityTile(
    Map row,
    Map<String, int> repayments, {
    bool allowCategoryEdit = false,
    bool allowDelete = false,
  }) {
    final kind = row['kind'] as String? ?? 'M-Pesa activity';
    final reversalDirection = row['reversalDirection'] as String? ?? 'debit';
    final party = (row['party'] as String?)?.trim();
    final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
    final localizations = MaterialLocalizations.of(context);
    final title = switch (kind) {
      'Received' => party == null || party.isEmpty
          ? 'M-Pesa received'
          : 'Received from $party',
      'Payment' => party == null || party.isEmpty ? 'M-Pesa payment' : party,
      'Account transfer' => 'Account transfer',
      'Fuliza' => 'Fuliza used',
      'Fuliza repayment' => 'Fuliza repayment',
      'Reversal' => reversalDirection == 'credit'
          ? 'Reversal credited to M-Pesa'
          : 'Reversal debited from M-Pesa',
      'Balance update' => 'Balance updated',
      _ => kind,
    };
    final details = <String>[
      row['code'] as String? ?? '',
      '${localizations.formatShortDate(date)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
    ];
    if (kind == 'Payment' || kind == 'Received') {
      final account = row['account'] as String?;
      if (account != null && account != 'M-Pesa') {
        details.add(kind == 'Received'
            ? 'Into $account wallet'
            : 'Paid from $account wallet');
      }
    }
    if (kind == 'Fuliza repayment') {
      details.add('Applied to outstanding Fuliza debt');
    }
    if (kind == 'Payment' && row['paidByFuliza'] == true) {
      details.add('Paid by Fuliza');
      final financedAmount = row['fulizaAmount'] as int?;
      if (financedAmount != null && financedAmount > 0) {
        details.add('Fuliza financed ${money(financedAmount)}');
      }
    }
    if (kind == 'Account transfer') {
      details.add(row['transferDirection'] as String? ?? 'Between accounts');
    }
    final transactionFee = row['fee'] as int? ?? 0;
    final accessFee = row['accessFee'] as int? ?? 0;
    if (kind == 'Reversal') {
      details.add(reversalDirection == 'credit'
          ? 'Money returned to your wallet'
          : 'Money removed from your wallet');
    }
    if (transactionFee > 0)
      details.add('Transaction fee ${money(transactionFee)}');
    if (accessFee > 0) details.add('Fuliza interest ${money(accessFee)}');
    final repayment = repayments[row['code'] as String?];
    if (kind == 'Received' && repayment != null && repayment > 0) {
      details.add('Fuliza repaid ${money(repayment)}');
    }
    final amount = row['amount'] as int? ?? 0;
    final expenseCategory = _expenseCategory(row);
    final outgoing = kind == 'Payment' ||
        kind == 'Fuliza' ||
        kind == 'Reversal' && reversalDirection != 'credit' ||
        kind == 'Fuliza repayment';
    final value = kind == 'Balance update'
        ? null
        : kind == 'Reversal'
            ? reversalDirection == 'credit'
                ? amount + _rowFees(row)
                : -(amount + _rowFees(row))
            : kind == 'Fuliza repayment'
                ? -amount
                : outgoing
                    ? -_rowSpending(row)
                    : amount;
    final amountWidget = value == null
        ? const Text('—')
        : Text(money(value),
            style: TextStyle(
                color: outgoing
                    ? const Color(0xFF8F2638)
                    : kind == 'Received' ||
                            kind == 'Reversal' && reversalDirection == 'credit'
                        ? const Color(0xFF147D5A)
                        : null,
                fontWeight: FontWeight.w700));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(details.where((item) => item.isNotEmpty).join(' · ')),
          if (kind == 'Payment' && !allowCategoryEdit)
            Text('Type: ${expenseCategory ?? 'Uncategorized'}'),
          if (kind == 'Payment' &&
              allowCategoryEdit &&
              party != null &&
              party.isNotEmpty)
            DropdownButton<String>(
              value: expenseCategory ?? '',
              isDense: true,
              isExpanded: true,
              icon: const Icon(Icons.arrow_drop_down),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text(
                    'Type: Uncategorized',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ..._expenseCategories.map(
                  (category) => DropdownMenuItem(
                    value: category,
                    child: Text(
                      'Type: $category',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (category) => _setPartyExpenseCategory(
                party,
                category == null || category.isEmpty ? null : category,
              ),
            ),
        ],
      ),
      trailing: allowDelete
          ? Row(mainAxisSize: MainAxisSize.min, children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 92),
                child: FittedBox(fit: BoxFit.scaleDown, child: amountWidget),
              ),
              IconButton(
                tooltip: 'Delete transaction',
                onPressed: () => _deleteTransaction(row),
                constraints:
                    const BoxConstraints.tightFor(width: 40, height: 40),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ])
          : amountWidget,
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
          row['kind'] != 'Reversal' &&
          row['kind'] != 'Fuliza repayment') {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        row['party'],
        row['code'],
        row['kind'],
        row['account'],
        row['transferDirection'],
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
                      row['kind'] == 'Reversal' ||
                      row['kind'] == 'Fuliza repayment'
                  ? 1
                  : 2;
          final kindOrder = receivedRank(a) - receivedRank(b);
          return kindOrder == 0 ? byDate(b, a) : kindOrder;
        case 'Sent / paid first':
          int outgoingRank(Map row) => row['kind'] == 'Payment' ||
                  row['kind'] == 'Fuliza' ||
                  row['kind'] == 'Reversal' ||
                  row['kind'] == 'Fuliza repayment'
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
        for (final row in pageItems)
          _activityTile(row, repayments,
              allowCategoryEdit: true, allowDelete: true),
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
    final accountMoves = _transferFlow == 'Between accounts';
    final incoming = _transferFlow == 'Money in';
    final selected = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      if (!_inRange(date) || date.isAfter(DateTime.now())) return false;
      if (accountMoves) return row['kind'] == 'Account transfer';
      return incoming
          ? row['kind'] == 'Received'
          : row['kind'] == 'Payment' ||
              row['kind'] == 'Fuliza' ||
              row['kind'] == 'Reversal' ||
              row['kind'] == 'Fuliza repayment';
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
            ButtonSegment(
                value: 'Between accounts', label: Text('Between accounts')),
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
        for (final row in pageItems)
          _activityTile(
            row,
            repayments,
            allowCategoryEdit: !incoming && !accountMoves,
            allowDelete: true,
          ),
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

  Widget _insights(DateTime now) {
    final query = _feeSearch.trim().toLowerCase();
    final analyticsRange = _analyticsDateRange(now);
    final earliestMessage = _earliestMessageDate();
    final allSummaries = _partyTotals('Payment', dateRange: analyticsRange)
        .where((summary) => summary.fees > 0)
        .toList()
      ..sort((a, b) => b.fees.compareTo(a.fees));
    final summaries = allSummaries
        .where((summary) =>
            (query.isEmpty || summary.name.toLowerCase().contains(query)))
        .toList();
    final feeRows = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      return row['kind'] == 'Payment' &&
          _inDateRange(date, analyticsRange) &&
          !date.isAfter(DateTime.now()) &&
          _transactionFee(row) > 0;
    }).toList();
    final totalFees =
        feeRows.fold<int>(0, (sum, row) => sum + _transactionFee(row));
    final interestRows = rows.where((row) {
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      final isFulizaPayment = row['kind'] == 'Fuliza' ||
          row['kind'] == 'Payment' && row['paidByFuliza'] == true;
      return isFulizaPayment &&
          _inDateRange(date, analyticsRange) &&
          !date.isAfter(DateTime.now()) &&
          _fulizaInterest(row) > 0;
    });
    final totalInterest =
        interestRows.fold<int>(0, (sum, row) => sum + _fulizaInterest(row));
    final interestCount = interestRows.length;
    final projection = _monthlySpendProjection(now);
    const pageSize = 30;
    final pageCount =
        math.max(1, (summaries.length + pageSize - 1) ~/ pageSize).toInt();
    final page = _feePage.clamp(0, pageCount - 1).toInt();
    final first = page * pageSize;
    final pageItems = summaries.skip(first).take(pageSize).toList();
    final last = math.min(first + pageItems.length, summaries.length).toInt();
    final topAccounts = allSummaries.take(5).toList();
    Widget metricCard({
      required String title,
      required int amount,
      required IconData icon,
      required Color color,
      required String detail,
    }) =>
        Expanded(
          child: Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(height: 12),
                  Text(title, style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 5),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      money(amount),
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(detail, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        );

    final localizations = MaterialLocalizations.of(context);
    final monthTitle = localizations.formatMonthYear(now);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('Analytics', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 10),
        _analyticsDateFilters(now),
        Card(
          elevation: 0,
          child: ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Earliest M-Pesa message'),
            subtitle: Text(earliestMessage == null
                ? 'No matching messages found'
                : MaterialLocalizations.of(context)
                    .formatMediumDate(earliestMessage)),
            trailing: Text('${rows.length} records'),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.insights_rounded, color: Color(0xFF147D5A)),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text('$monthTitle spending outlook',
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                ]),
                const SizedBox(height: 15),
                Text(
                  projection.projection == null
                      ? 'Not enough data yet'
                      : money(projection.projection!),
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                ),
                const SizedBox(height: 4),
                Text('Estimated total spending this month'),
                const SizedBox(height: 12),
                if (projection.projection != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: projection.projection == 0
                          ? 0
                          : (projection.currentSpend / projection.projection!)
                              .clamp(0.0, 1.0)
                              .toDouble(),
                    ),
                  ),
                const SizedBox(height: 8),
                Text('Spent so far · ${money(projection.currentSpend)}'),
                if (projection.hasPreviousMonth)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child:
                        Text('Last month · ${money(projection.previousSpend)}'),
                  ),
                const SizedBox(height: 6),
                Text(projection.note,
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
        Row(children: [
          metricCard(
            title: 'Transaction fees',
            amount: totalFees,
            icon: Icons.receipt_long_rounded,
            color: const Color(0xFF8F2638),
            detail: '${feeRows.length} fee-bearing transactions',
          ),
          metricCard(
            title: 'Fuliza interest',
            amount: totalInterest,
            icon: Icons.percent_rounded,
            color: const Color(0xFFB26A00),
            detail: '$interestCount access fee charges',
          ),
        ]),
        Card(
          elevation: 0,
          child: ExpansionTile(
            leading: const Icon(Icons.leaderboard_rounded),
            title: const Text('Top recipients by transaction fees'),
            subtitle: Text('${topAccounts.length} highest fee totals'),
            children: [
              if (topAccounts.isEmpty)
                const ListTile(title: Text('No recipient fees in this range.')),
              for (var i = 0; i < topAccounts.length; i++)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 15,
                    child: Text('${i + 1}'),
                  ),
                  title: Text(topAccounts[i].name),
                  subtitle:
                      Text('${topAccounts[i].transactionCount} transactions'),
                  trailing: Text(money(topAccounts[i].fees),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
        Text('Transaction fees by recipient',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        TextField(
          controller: _feeSearchController,
          onChanged: (value) => setState(() {
            _feeSearch = value;
            _feePage = 0;
          }),
          decoration: InputDecoration(
            hintText: 'Search a recipient or business',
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
        Text('${summaries.length} recipients with fees',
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
                  '${summary.transactionCount} payments · Amount sent ${money(summary.principal)}'),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Transaction fees',
                      style: Theme.of(context).textTheme.labelSmall),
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
        Text('Tracking', style: Theme.of(context).textTheme.titleLarge),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: trackingEnabled,
          onChanged: busy || updatingTracking ? null : _setTrackingEnabled,
          title: const Text('M-Pesa message tracking'),
          subtitle: Text(trackingEnabled
              ? 'Matching SMS update your transactions and wallet balances.'
              : 'Paused. SMS are not processed and balances stay unchanged until tracking resumes.'),
          secondary: Icon(trackingEnabled
              ? Icons.track_changes_rounded
              : Icons.pause_circle_outline_rounded),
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
        Text('Spending types', style: Theme.of(context).textTheme.titleLarge),
        _expenseCategorySettings(),
        const Divider(height: 28),
        Text('Spending safety', style: Theme.of(context).textTheme.titleLarge),
        _dailyLimitSettings(),
        const Divider(height: 28),
        Text('Data and sync', style: Theme.of(context).textTheme.titleLarge),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_sweep_outlined),
          title: const Text('Deleted transactions'),
          subtitle: const Text('Review deleted entries and restore them.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => DeletedTransactionsPage(
                onRestored: () => refresh(syncInbox: false),
              ),
            ),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.manage_search_rounded),
          title: const Text('Resync all messages and rebuild balances'),
          subtitle: Text(trackingEnabled
              ? 'Rescan all available M-Pesa SMS, including older messages, then recalculate every wallet balance.'
              : 'Turn M-Pesa message tracking back on before rebuilding balances.'),
          trailing: busy
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right),
          onTap: busy || !trackingEnabled
              ? null
              : () => refresh(
                    request: !connected,
                    syncInbox: true,
                    fullResync: true,
                  ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.date_range),
          title: const Text('Dashboard date range'),
          subtitle: Text(
              '${_rangeLabel(context, rangeStart!, rangeEnd!)} · message history stays available for analytics'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _pickRange,
        ),
        const Divider(height: 28),
        Text('About', style: Theme.of(context).textTheme.titleLarge),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.info_outline),
          title: const Text('About M-Pesa Tracker'),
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
      appBar: AppBar(
        title: const Text('M-Pesa Tracker'),
        actions: selectedTab == 0 || selectedTab == 2
            ? null
            : [
                IconButton(
                  onPressed: busy || !trackingEnabled
                      ? null
                      : () => refresh(syncInbox: true),
                  icon: const Icon(Icons.sync_rounded),
                  tooltip: 'Refresh latest M-Pesa messages',
                ),
              ],
      ),
      body: selectedTab == 0
          ? _dashboard(context, now)
          : selectedTab == 1
              ? _transfers()
              : selectedTab == 2
                  ? _insights(now)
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
              icon: Icon(Icons.analytics_outlined),
              selectedIcon: Icon(Icons.analytics_rounded),
              label: 'Analytics'),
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

class DeletedTransactionsPage extends StatefulWidget {
  const DeletedTransactionsPage({required this.onRestored, super.key});

  final VoidCallback onRestored;

  @override
  State<DeletedTransactionsPage> createState() =>
      _DeletedTransactionsPageState();
}

class _DeletedTransactionsPageState extends State<DeletedTransactionsPage> {
  List<Map> _deletedRows = [];
  bool _loading = true;
  String? _error;
  String? _restoringId;

  @override
  void initState() {
    super.initState();
    _loadDeleted();
  }

  Future<void> _loadDeleted() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final receipts =
          await platform.invokeListMethod<dynamic>('deletedReceipts');
      if (!mounted) return;
      setState(() {
        _deletedRows = receipts?.whereType<Map>().toList() ?? [];
        _loading = false;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message ?? 'Could not load deleted transactions.';
        _loading = false;
      });
    }
  }

  String _money(int amount) {
    final whole = (amount.abs() ~/ 100)
        .toString()
        .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return 'KSh $whole.${(amount.abs() % 100).toString().padLeft(2, '0')}';
  }

  String _title(Map row) {
    final kind = row['kind'] as String? ?? 'M-Pesa transaction';
    final party = (row['party'] as String?)?.trim();
    return switch (kind) {
      'Payment' => party == null || party.isEmpty ? 'M-Pesa payment' : party,
      'Received' => party == null || party.isEmpty
          ? 'M-Pesa received'
          : 'Received from $party',
      'Reversal' => row['reversalDirection'] == 'credit'
          ? 'Reversal credited to M-Pesa'
          : 'Reversal debited from M-Pesa',
      'Account transfer' =>
        'Account transfer · ${row['transferDirection'] ?? ''}',
      'Fuliza repayment' => 'Fuliza repayment',
      'Fuliza' => 'Fuliza used',
      _ => kind,
    };
  }

  int? _signedAmount(Map row) {
    final amount = row['amount'] as int? ?? 0;
    final fees = (row['fee'] as int? ?? 0) + (row['accessFee'] as int? ?? 0);
    switch (row['kind']) {
      case 'Payment':
        return -(amount + fees);
      case 'Fuliza':
      case 'Fuliza repayment':
        return -(amount + (row['accessFee'] as int? ?? 0));
      case 'Reversal':
        return row['reversalDirection'] == 'credit'
            ? amount + fees
            : -(amount + fees);
      case 'Received':
        return amount;
      default:
        return null;
    }
  }

  Future<void> _restore(Map row) async {
    final receiptId = row['receiptId'] as String? ?? row['code'] as String?;
    if (receiptId == null) return;
    setState(() => _restoringId = receiptId);
    try {
      final restored = await platform
              .invokeMethod<bool>('restoreReceipt', {'receiptId': receiptId}) ??
          false;
      if (!mounted) return;
      if (restored) {
        setState(() {
          _deletedRows.removeWhere((item) => item['receiptId'] == receiptId);
          _restoringId = null;
        });
        widget.onRestored();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Transaction restored. The next balance rebuild will include it.'),
          ),
        );
      } else {
        setState(() => _restoringId = null);
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _restoringId = null;
        _error = error.message ?? 'Could not restore this transaction.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Deleted transactions'),
          actions: [
            IconButton(
              tooltip: 'Refresh deleted transactions',
              onPressed: _loading ? null : _loadDeleted,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_error!))
                : _deletedRows.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No deleted transactions to restore.'),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _deletedRows.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final row = _deletedRows[index];
                          final id = row['receiptId'] as String? ??
                              row['code'] as String? ??
                              '';
                          final timestamp = row['date'] as int?;
                          final date = timestamp == null
                              ? ''
                              : MaterialLocalizations.of(context)
                                  .formatMediumDate(
                                  DateTime.fromMillisecondsSinceEpoch(
                                      timestamp),
                                );
                          final amount = _signedAmount(row);
                          final restoring = _restoringId == id;
                          return Card(
                            elevation: 0,
                            child: ListTile(
                              title: Text(_title(row)),
                              subtitle: Text(
                                [row['code'], date]
                                    .whereType<String>()
                                    .where((value) => value.isNotEmpty)
                                    .join(' · '),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (amount != null)
                                    Text(
                                      _money(amount.abs()),
                                      style: TextStyle(
                                        color: amount < 0
                                            ? const Color(0xFF8F2638)
                                            : const Color(0xFF147D5A),
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    tooltip: 'Restore transaction',
                                    onPressed: restoring || _restoringId != null
                                        ? null
                                        : () => _restore(row),
                                    icon: restoring
                                        ? const SizedBox.square(
                                            dimension: 20,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2),
                                          )
                                        : const Icon(Icons.restore_rounded),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
      );
}

class _PartySummary {
  _PartySummary(this.name);

  final String name;
  int transactionCount = 0;
  int principal = 0;
  int fees = 0;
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
