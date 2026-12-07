import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';

const Color _ink = Color(0xff171817);
const Color _muted = Color(0xff5f605b);
const Color _line = Color(0xffe2e0d8);
const Color _accent = Color(0xffd9ee57);

/// Designer-only screen: what inventory managers changed, and who they are.
class TeamActivityScreen extends StatefulWidget {
  const TeamActivityScreen({super.key, this.initialTab = 0});

  /// 0 = Activity, 1 = Inventory managers.
  final int initialTab;

  @override
  State<TeamActivityScreen> createState() => _TeamActivityScreenState();
}

class _TeamActivityScreenState extends State<TeamActivityScreen> with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();
  late final TabController _tabs;
  Timer? _refreshTimer;

  // activity feed
  final List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _managerFilter = '';
  String _actionFilter = '';

  // managers
  List<Map<String, dynamic>> _managers = <Map<String, dynamic>>[];
  bool _managersLoading = true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab.clamp(0, 1));
    _loadManagers();
    _loadFirstPage();
    _refreshTimer = Timer.periodic(const Duration(seconds: 45), (_) => _loadFirstPage(silent: true));
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  // ---- data ----------------------------------------------------------------------------

  Future<void> _loadManagers() async {
    final List<dynamic> raw = await _api.getManagers();
    if (!mounted) return;
    setState(() {
      _managers = raw.map((dynamic m) => Map<String, dynamic>.from(m as Map)).toList();
      _managersLoading = false;
    });
  }

  Future<void> _loadFirstPage({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final ApiResult res = await _api.getActivity(
      managerId: _managerFilter,
      action: _actionFilter,
    );
    if (!mounted) return;
    if (!res.ok) {
      if (!silent) {
        setState(() {
          _loading = false;
          _error = res.message;
        });
      }
      return;
    }
    final List<dynamic> raw = res.body['items'] is List ? res.body['items'] as List<dynamic> : <dynamic>[];
    setState(() {
      _items
        ..clear()
        ..addAll(raw.map((dynamic e) => Map<String, dynamic>.from(e as Map)));
      _nextCursor = res.body['nextCursor']?.toString();
      _loading = false;
      _error = null;
    });
    // The feed is on screen, so these updates count as seen. The "NEW" tags stay for this visit.
    _api.markActivitySeen();
  }

  Future<void> _loadMore() async {
    if (_nextCursor == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    final ApiResult res = await _api.getActivity(
      before: _nextCursor,
      managerId: _managerFilter,
      action: _actionFilter,
    );
    if (!mounted) return;
    if (res.ok) {
      final List<dynamic> raw = res.body['items'] is List ? res.body['items'] as List<dynamic> : <dynamic>[];
      setState(() {
        _items.addAll(raw.map((dynamic e) => Map<String, dynamic>.from(e as Map)));
        _nextCursor = res.body['nextCursor']?.toString();
        _loadingMore = false;
      });
    } else {
      setState(() => _loadingMore = false);
      _toast(res.message, error: true);
    }
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: error ? Colors.red.shade700 : _ink),
    );
  }

  Future<void> _removeManager(Map<String, dynamic> m) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Remove ${m['name']}?'),
        content: const Text(
          'They will no longer be able to see or change your inventory. Their past actions stay in your activity history. You can invite them again later.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            child: const Text('Remove access'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final ApiResult res = await _api.removeManager(m['id'].toString());
    if (!mounted) return;
    if (res.ok) {
      _toast('Access removed for ${m['name']}.');
      _loadManagers();
    } else {
      _toast(res.message, error: true);
    }
  }

  // ---- build ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xfff6f5f1),
        foregroundColor: _ink,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back to designs',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Team activity', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _loadManagers();
              _loadFirstPage();
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: _ink,
          unselectedLabelColor: _muted,
          indicatorColor: _ink,
          tabs: <Widget>[
            const Tab(text: 'Activity'),
            Tab(text: _managersLoading ? 'Inventory managers' : 'Inventory managers (${_managers.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: <Widget>[_activityTab(), _managersTab()],
      ),
    );
  }

  // ---- activity tab --------------------------------------------------------------------

  Widget _activityTab() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: <Widget>[
                  _filterBox(
                    label: 'Manager',
                    value: _managerFilter,
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem<String>(value: '', child: Text('All managers')),
                      for (final Map<String, dynamic> m in _managers)
                        DropdownMenuItem<String>(value: m['id'].toString(), child: Text(m['name'].toString())),
                    ],
                    onChanged: (String v) {
                      _managerFilter = v;
                      _loadFirstPage();
                    },
                  ),
                  _filterBox(
                    label: 'Type',
                    value: _actionFilter,
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: '', child: Text('All changes')),
                      DropdownMenuItem<String>(value: 'stock_add', child: Text('Stock added')),
                      DropdownMenuItem<String>(value: 'stock_reduce', child: Text('Stock removed')),
                      DropdownMenuItem<String>(value: 'stock_set', child: Text('Stock set')),
                      DropdownMenuItem<String>(value: 'price_change', child: Text('Price changed')),
                      DropdownMenuItem<String>(value: 'threshold_change', child: Text('Low-stock alert changed')),
                    ],
                    onChanged: (String v) {
                      _actionFilter = v;
                      _loadFirstPage();
                    },
                  ),
                ],
              ),
            ),
            Expanded(child: _feed()),
          ],
        ),
      ),
    );
  }

  Widget _filterBox({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String> onChanged,
  }) {
    final bool exists = items.any((DropdownMenuItem<String> i) => i.value == value);
    return SizedBox(
      width: 230,
      child: DropdownButtonFormField<String>(
        initialValue: exists ? value : '',
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          border: const OutlineInputBorder(),
        ),
        items: items,
        onChanged: (String? v) => onChanged(v ?? ''),
      ),
    );
  }

  Widget _feed() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: _ink));
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!, style: const TextStyle(color: _ink)),
            const SizedBox(height: 10),
            FilledButton(onPressed: _loadFirstPage, child: const Text('Try again')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      final bool filtered = _managerFilter.isNotEmpty || _actionFilter.isNotEmpty;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.inbox_outlined, size: 44, color: _muted),
              const SizedBox(height: 12),
              Text(
                filtered ? 'No changes match these filters.' : 'No activity yet.',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink),
              ),
              const SizedBox(height: 6),
              Text(
                filtered
                    ? 'Try another manager or type.'
                    : 'When an inventory manager changes stock or prices, it shows up here.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> rows = <Widget>[];
    String? lastDay;
    for (final Map<String, dynamic> item in _items) {
      final DateTime? when = DateTime.tryParse(item['createdAt']?.toString() ?? '')?.toLocal();
      final String day = when == null ? 'Earlier' : _dayLabel(when);
      if (day != lastDay) {
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
          child: Semantics(
            header: true,
            child: Text(day.toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: _muted)),
          ),
        ));
        lastDay = day;
      }
      rows.add(_ActivityTile(item: item, when: when));
    }
    if (_nextCursor != null) {
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: _loadingMore
              ? const CircularProgressIndicator(color: _ink)
              : OutlinedButton(onPressed: _loadMore, child: const Text('Load older activity')),
        ),
      ));
    }
    return RefreshIndicator(
      onRefresh: _loadFirstPage,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: rows,
      ),
    );
  }

  // ---- managers tab --------------------------------------------------------------------

  Widget _managersTab() {
    if (_managersLoading) return const Center(child: CircularProgressIndicator(color: _ink));
    if (_managers.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.group_outlined, size: 44, color: _muted),
              const SizedBox(height: 12),
              const Text('No inventory managers yet.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink)),
              const SizedBox(height: 6),
              const Text(
                'Invite one from the Inventory page. They can work for several designers at once.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pushNamed(context, '/designer/inventory'),
                style: FilledButton.styleFrom(backgroundColor: _ink),
                child: const Text('Go to Inventory'),
              ),
            ],
          ),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            for (final Map<String, dynamic> m in _managers) _managerCard(m),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Contact details are what each manager chose to share with the designers they work for.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _managerCard(Map<String, dynamic> m) {
    final String name = m['name']?.toString() ?? '';
    final String email = m['email']?.toString() ?? '';
    final String phone = m['phone']?.toString() ?? '';
    final DateTime? linked = DateTime.tryParse(m['linkedAt']?.toString() ?? '')?.toLocal();
    final DateTime? last = DateTime.tryParse(m['lastActivityAt']?.toString() ?? '')?.toLocal();
    final int actions = (m['actionsCount'] as num?)?.toInt() ?? 0;
    final String initials = name.split(' ').where((String p) => p.isNotEmpty).take(2).map((String p) => p[0]).join().toUpperCase();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CircleAvatar(
                radius: 22,
                backgroundColor: _accent,
                child: Text(initials.isEmpty ? '?' : initials, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
                    Text(
                      linked == null ? 'Inventory manager' : 'Working with you since ${_dateLabel(linked)}',
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _contactRow(Icons.mail_outline, 'Email', email, 'Copy email'),
          _contactRow(Icons.phone_outlined, 'Phone', phone.isEmpty ? 'Not shared' : phone, phone.isEmpty ? null : 'Copy phone', copyValue: phone),
          const SizedBox(height: 8),
          Text(
            actions == 0
                ? 'No stock changes yet.'
                : '$actions change${actions == 1 ? '' : 's'} so far. Last active ${last == null ? 'unknown' : _ago(last)}.',
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: <Widget>[
              if (actions > 0)
                OutlinedButton.icon(
                  onPressed: () {
                    _managerFilter = m['id'].toString();
                    _tabs.animateTo(0);
                    _loadFirstPage();
                  },
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('See their activity'),
                ),
              TextButton.icon(
                onPressed: () => _removeManager(m),
                icon: Icon(Icons.person_remove_outlined, size: 18, color: Colors.red.shade700),
                label: Text('Remove access', style: TextStyle(color: Colors.red.shade700)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _contactRow(IconData icon, String label, String value, String? copyTooltip, {String? copyValue}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: _muted),
          const SizedBox(width: 8),
          SizedBox(width: 54, child: Text(label, style: const TextStyle(color: _muted, fontSize: 13))),
          Expanded(child: SelectableText(value, style: const TextStyle(color: _ink, fontSize: 14))),
          if (copyTooltip != null)
            IconButton(
              tooltip: copyTooltip,
              icon: const Icon(Icons.copy_outlined, size: 18),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: copyValue ?? value));
                if (mounted) _toast('Copied.');
              },
            ),
        ],
      ),
    );
  }
}

// =============================================================================================
// One row of the feed
// =============================================================================================

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.item, required this.when});

  final Map<String, dynamic> item;
  final DateTime? when;

  @override
  Widget build(BuildContext context) {
    final String action = item['action']?.toString() ?? '';
    final String actor = (item['actorName']?.toString() ?? '').isEmpty ? 'An inventory manager' : item['actorName'].toString();
    final String product = (item['productName']?.toString() ?? '').isEmpty ? 'an item' : item['productName'].toString();
    final int qty = (item['quantity'] as num?)?.toInt() ?? 0;
    final String note = item['note']?.toString() ?? '';
    final bool isNew = item['isNew'] == true;

    IconData icon;
    Color color;
    String sentence;
    String detail;
    switch (action) {
      case 'stock_add':
        icon = Icons.add_circle_outline;
        color = const Color(0xff1b7a3d);
        sentence = 'added $qty unit${qty == 1 ? '' : 's'} to';
        detail = 'Stock ${_n(item['previousStock'])} to ${_n(item['newStock'])}';
      case 'stock_reduce':
        icon = Icons.remove_circle_outline;
        color = const Color(0xffb35400);
        sentence = 'removed $qty unit${qty == 1 ? '' : 's'} from';
        detail = 'Stock ${_n(item['previousStock'])} to ${_n(item['newStock'])}';
      case 'stock_set':
        icon = Icons.edit_outlined;
        color = const Color(0xff2f5bd1);
        sentence = 'set the stock of';
        detail = 'Was ${_n(item['previousStock'])}, now ${_n(item['newStock'])}';
      case 'price_change':
        icon = Icons.sell_outlined;
        color = const Color(0xff7b3fc4);
        sentence = 'changed the price of';
        detail = '${_money(item['previousPrice'])} to ${_money(item['newPrice'])}';
      case 'threshold_change':
        icon = Icons.notifications_active_outlined;
        color = const Color(0xff8a6d00);
        sentence = 'changed the low-stock alert of';
        detail = 'Alert at ${_n(item['previousThreshold'])} units, now ${_n(item['newThreshold'])}';
      default:
        icon = Icons.info_outline;
        color = _muted;
        sentence = 'updated';
        detail = '';
    }

    final String time = when == null ? '' : _timeLabel(when!);
    return Semantics(
      container: true,
      label: '$actor $sentence $product. $detail. $time${isNew ? '. New' : ''}',
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isNew ? const Color(0xfffbfdea) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isNew ? _accent : _line, width: isNew ? 1.5 : 1),
        ),
        child: ExcludeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(color: _ink, fontSize: 15, height: 1.3),
                        children: <InlineSpan>[
                          TextSpan(text: actor, style: const TextStyle(fontWeight: FontWeight.w800)),
                          TextSpan(text: ' $sentence '),
                          TextSpan(text: product, style: const TextStyle(fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                    if (detail.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(detail, style: const TextStyle(color: _muted, fontSize: 13)),
                      ),
                    if (note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Note: $note', style: const TextStyle(color: _ink, fontSize: 13, fontStyle: FontStyle.italic)),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(time, style: const TextStyle(color: _muted, fontSize: 12)),
                  if (isNew)
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(4)),
                      child: const Text('NEW', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- formatting helpers (no extra packages needed) -----------------------------------------

String _n(dynamic v) => v is num ? v.toInt().toString() : '-';

String _money(dynamic v) {
  if (v is! num) return '-';
  final double d = v.toDouble();
  return 'Rs ${d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2)}';
}

String _two(int n) => n.toString().padLeft(2, '0');

String _timeLabel(DateTime d) {
  final int h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${_two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

const List<String> _months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _dateLabel(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

String _dayLabel(DateTime d) {
  final DateTime now = DateTime.now();
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime day = DateTime(d.year, d.month, d.day);
  final int diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return _dateLabel(d);
}

String _ago(DateTime d) {
  final Duration diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays < 7) return '${diff.inDays} day${diff.inDays == 1 ? '' : 's'} ago';
  return _dateLabel(d);
}
