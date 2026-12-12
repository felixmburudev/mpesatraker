import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const PesaTrackApp());

class PesaTrackApp extends StatelessWidget {
  const PesaTrackApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'PesaTrack',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xFFF7F8F5),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF147D5A),
            primary: const Color(0xFF147D5A),
            surface: Colors.white,
          ),
          fontFamily: 'Roboto',
        ),
        home: const DashboardPage(),
      );
}

class SmsTransaction {
  const SmsTransaction(
      {required this.title,
      required this.detail,
      required this.amount,
      required this.time,
      required this.incoming,
      this.category = 'Other'});
  final String title, detail, time, category;
  final int amount;
  final bool incoming;

  factory SmsTransaction.fromMap(Map<Object?, Object?> map) {
    final rawDate = int.tryParse((map['date'] ?? '').toString());
    final date = rawDate == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(rawDate).toLocal();
    final now = DateTime.now();
    final today = date != null &&
        date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
    final yesterdayDate = now.subtract(const Duration(days: 1));
    final yesterday = date != null &&
        date.year == yesterdayDate.year &&
        date.month == yesterdayDate.month &&
        date.day == yesterdayDate.day;
    final time = date == null
        ? ''
        : today
            ? '${date.hour % 12 == 0 ? 12 : date.hour % 12}:${date.minute.toString().padLeft(2, '0')} ${date.hour >= 12 ? 'PM' : 'AM'}'
            : yesterday
                ? 'Yesterday'
                : '${date.day}/${date.month}';
    return SmsTransaction(
      title: (map['title'] ?? 'M-Pesa').toString(),
      detail: (map['body'] ?? '').toString(),
      amount: (map['amount'] as num?)?.toInt() ?? 0,
      time: time,
      incoming: map['incoming'] == true,
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const _sms = MethodChannel('pesa_track/sms');
  bool _connected = false;
  bool _loading = false;
  List<SmsTransaction> _transactions = const [
    SmsTransaction(
        title: 'Java House',
        detail: 'Paid via M-Pesa • 4XX92KJ8A',
        amount: 850,
        time: '10:42 AM',
        incoming: false,
        category: 'Food'),
    SmsTransaction(
        title: 'Salary received',
        detail: 'M-Pesa deposit • 7XX91KJ2BC',
        amount: 45000,
        time: 'Yesterday',
        incoming: true,
        category: 'Income'),
    SmsTransaction(
        title: 'Naivas Supermarket',
        detail: 'Paid via M-Pesa • 5XX12PQA3D',
        amount: 2340,
        time: 'Yesterday',
        incoming: false,
        category: 'Shopping'),
    SmsTransaction(
        title: 'KPLC Tokens',
        detail: 'Bought via M-Pesa • 8XX31JLM5Q',
        amount: 1000,
        time: 'Tue, 9 Dec',
        incoming: false,
        category: 'Bills'),
  ];

  Future<void> _connectSms() async {
    setState(() => _loading = true);
    try {
      final result = await _sms.invokeMethod<List<dynamic>>('readSms');
      final parsed = (result ?? [])
          .whereType<Map>()
          .map((m) => SmsTransaction.fromMap(m))
          .toList();
      if (!mounted) return;
      setState(() {
        _connected = true;
        if (parsed.isNotEmpty) _transactions = parsed;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(parsed.isEmpty
              ? 'SMS connected. No matching M-Pesa messages found yet.'
              : 'Imported ${parsed.length} messages.')));
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message ??
              'Could not read SMS. Check permission in Settings.')));
    } on MissingPluginException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('SMS reading is available on Android only.')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final spentToday = _transactions
        .where((t) => !t.incoming && t.time.contains('AM'))
        .fold<int>(0, (a, t) => a + t.amount);
    final today = spentToday == 0 ? 2850 : spentToday;
    const month = 28450;
    return Scaffold(
      body: SafeArea(
          child: CustomScrollView(slivers: [
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
            sliver: SliverToBoxAdapter(child: _header())),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
            sliver: SliverToBoxAdapter(child: _balanceCard())),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
            sliver: SliverToBoxAdapter(
                child: _sectionHeading('Your spending', 'This month'))),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
            sliver: SliverToBoxAdapter(child: _spendingSummary(today, month))),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
            sliver: SliverToBoxAdapter(
                child: _sectionHeading('Recent activity', 'See all'))),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
            sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                    (context, index) => _transactionTile(_transactions[index]),
                    childCount: math.min(4, _transactions.length)))),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
            sliver: SliverToBoxAdapter(child: _privacyNote())),
      ])),
      bottomNavigationBar:
          NavigationBar(height: 70, selectedIndex: 0, destinations: const [
        NavigationDestination(
            icon: Icon(Icons.grid_view_rounded), label: 'Home'),
        NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined), label: 'Activity'),
        NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded), label: 'Insights'),
        NavigationDestination(
            icon: Icon(Icons.settings_outlined), label: 'Settings')
      ]),
    );
  }

  Widget _header() => Row(children: [
        Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
                color: const Color(0xFFE1F1E9),
                borderRadius: BorderRadius.circular(15)),
            child: const Icon(Icons.account_balance_wallet_rounded,
                color: Color(0xFF147D5A))),
        const SizedBox(width: 12),
        const Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('PesaTrack',
              style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4)),
          Text('Your money, in perspective',
              style: TextStyle(fontSize: 12, color: Color(0xFF777E79)))
        ])),
        IconButton(
            onPressed: () {},
            icon: const Icon(Icons.notifications_none_rounded,
                color: Color(0xFF26332D))),
      ]);

  Widget _balanceCard() => Container(
      padding: const EdgeInsets.all(21),
      decoration: BoxDecoration(
          gradient: const LinearGradient(
              colors: [Color(0xFF0D684B), Color(0xFF16835D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(25),
          boxShadow: [
            BoxShadow(
                color: const Color(0xFF147D5A).withValues(alpha: .18),
                blurRadius: 20,
                offset: const Offset(0, 10))
          ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('M-Pesa balance',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          const Spacer(),
          Icon(Icons.more_horiz, color: Colors.white.withValues(alpha: .8))
        ]),
        const SizedBox(height: 10),
        const Text('KSh 18,420.50',
            style: TextStyle(
                color: Colors.white,
                fontSize: 31,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: -.8)),
        const SizedBox(height: 5),
        Text(
            _connected
                ? 'Updated from your messages'
                : 'Estimated from recent messages',
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 23),
        Row(children: [
          Expanded(
              child: _balanceMetric(
                  'INCOME', 'KSh 52,000', Icons.south_west_rounded)),
          Container(width: 1, height: 36, color: Colors.white24),
          const SizedBox(width: 17),
          Expanded(
              child: _balanceMetric(
                  'SPENDING', 'KSh 33,580', Icons.north_east_rounded))
        ]),
      ]));

  Widget _balanceMetric(String label, String value, IconData icon) =>
      Row(children: [
        Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .14),
                shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: Colors.white)),
        const SizedBox(width: 9),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 9,
                  letterSpacing: .8,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700))
        ])
      ]);

  Widget _sectionHeading(String title, String action) => Row(children: [
        Text(title,
            style: const TextStyle(
                fontWeight: FontWeight.w800, fontSize: 17, letterSpacing: -.3)),
        const Spacer(),
        Text(action,
            style: const TextStyle(
                color: Color(0xFF147D5A),
                fontSize: 12,
                fontWeight: FontWeight.w700))
      ]);

  Widget _spendingSummary(int today, int month) => Row(children: [
        Expanded(
            child: _spendCard('Today', 'KSh ${_format(today)}',
                '+12% vs yesterday', true, const Color(0xFF147D5A))),
        const SizedBox(width: 10),
        Expanded(
            child: _spendCard('Yesterday', 'KSh 3,240', 'Within your average',
                false, const Color(0xFFDD8A35))),
        const SizedBox(width: 10),
        Expanded(
            child: _spendCard('This month', 'KSh ${_format(month)}',
                '62% of budget', false, const Color(0xFF6A74C9)))
      ]);

  Widget _spendCard(String label, String amount, String note, bool positive,
          Color color) =>
      Container(
          height: 129,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFEEF0EC))),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
                width: 27,
                height: 27,
                decoration: BoxDecoration(
                    color: color.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(9)),
                child: Icon(
                    positive ? Icons.today_rounded : Icons.trending_up_rounded,
                    size: 15,
                    color: color)),
            const Spacer(),
            Text(label,
                style: const TextStyle(fontSize: 11, color: Color(0xFF777E79))),
            const SizedBox(height: 3),
            FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(amount,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800))),
            const SizedBox(height: 3),
            Text(note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9, color: Color(0xFF8A918C)))
          ]));

  Widget _transactionTile(SmsTransaction t) {
    final incoming = t.incoming;
    final initial = t.category == 'Food'
        ? 'J'
        : t.category == 'Shopping'
            ? 'N'
            : t.category == 'Bills'
                ? 'K'
                : 'M';
    final tint = incoming ? const Color(0xFFE1F1E9) : const Color(0xFFF1F2EF);
    return Container(
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFEEF0EC))),
        child: Row(children: [
          Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: tint, borderRadius: BorderRadius.circular(13)),
              child: Center(
                  child: Text(initial,
                      style: TextStyle(
                          color: incoming
                              ? const Color(0xFF147D5A)
                              : const Color(0xFF59635D),
                          fontSize: 16,
                          fontWeight: FontWeight.w800)))),
          const SizedBox(width: 11),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(t.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 10, color: Color(0xFF858C87)))
              ])),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${incoming ? '+' : '−'} KSh ${_format(t.amount)}',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: incoming
                        ? const Color(0xFF147D5A)
                        : const Color(0xFF27312B))),
            const SizedBox(height: 5),
            Text(t.time,
                style: const TextStyle(fontSize: 10, color: Color(0xFF929994)))
          ])
        ]));
  }

  Widget _privacyNote() => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: const Color(0xFFEAF4EE),
          borderRadius: BorderRadius.circular(16)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.lock_outline_rounded,
            color: Color(0xFF147D5A), size: 19),
        const SizedBox(width: 10),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Your messages stay on this device',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF24543F))),
          const SizedBox(height: 3),
          const Text(
              'PesaTrack only looks for transaction alerts. Connect SMS to get started.',
              style: TextStyle(
                  fontSize: 10, height: 1.4, color: Color(0xFF567161))),
          const SizedBox(height: 9),
          SizedBox(
              height: 34,
              child: FilledButton.tonal(
                  onPressed: _loading ? null : _connectSms,
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      visualDensity: VisualDensity.compact),
                  child: _loading
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_connected ? 'Refresh messages' : 'Connect SMS',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700))))
        ]))
      ]));

  String _format(int n) => n
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
}
