import 'package:flutter/material.dart';
import '../services/api_service.dart';

class InventoryDashboardScreen extends StatefulWidget {
  const InventoryDashboardScreen({super.key});

  @override
  State<InventoryDashboardScreen> createState() => _InventoryDashboardScreenState();
}

class _InventoryDashboardScreenState extends State<InventoryDashboardScreen> {
  final ApiService _apiService = ApiService();
  String _userName = 'Inventory Manager';
  List<dynamic> _inventory = [];
  Map<String, dynamic> _summary = {};
  bool _isLoading = true;
  final Set<String> _updatingIds = {};
  String _searchQuery = '';
  String _statusFilter = 'all'; // 'all', 'low', 'critical', 'healthy'
  List<Map<String, dynamic>> _designers = [];
  String _designerFilter = ''; // '' = every designer this manager works for

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final name = await _apiService.getUserName();
    if (mounted && name != null && name.isNotEmpty) {
      setState(() => _userName = name);
    }
    await _loadDesigners();
    await _fetchData();
  }

  Future<void> _loadDesigners() async {
    final raw = await _apiService.getMyDesigners();
    if (!mounted) return;
    setState(() {
      _designers = raw.map((d) => Map<String, dynamic>.from(d as Map)).toList();
      if (_designerFilter.isNotEmpty && !_designers.any((d) => d['id'].toString() == _designerFilter)) {
        _designerFilter = '';
      }
    });
  }

  Future<void> _fetchData({bool showLoader = true}) async {
    if (!mounted) return;
    if (showLoader) setState(() => _isLoading = true);
    final scope = _designerFilter.isEmpty ? null : _designerFilter;
    final items = await _apiService.getInventory(designerId: scope);
    final summary = await _apiService.getInventorySummary(designerId: scope);
    if (mounted) {
      setState(() {
        _inventory = items;
        _summary = summary;
        _isLoading = false;
      });
    }
  }

  Future<void> _selectDesigner(String id) async {
    if (_designerFilter == id) return;
    setState(() => _designerFilter = id);
    await _fetchData();
  }

  Future<void> _joinDesigner() async {
    final code = await showDialog<String>(context: context, builder: (_) => const _JoinDesignerDialog());
    if (code == null || code.isEmpty || !mounted) return;
    final res = await _apiService.acceptInvitation(code);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.ok ? (res.body['message']?.toString() ?? 'Designer added.') : res.message),
        backgroundColor: res.ok ? const Color(0xff181a18) : Colors.red.shade700,
      ),
    );
    if (res.ok) {
      await _loadDesigners();
      await _fetchData();
    }
  }

  Future<void> _editContact() async {
    final phone = await _apiService.getUserPhone();
    if (!mounted) return;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _ContactDialog(initialName: _userName, initialPhone: phone),
    );
    if (result == null || !mounted) return;
    final res = await _apiService.updateProfile(name: result['name'], phone: result['phone']);
    if (!mounted) return;
    if (res.ok) {
      setState(() => _userName = res.body['name']?.toString() ?? _userName);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.ok ? 'Contact details updated. Your designers can see them.' : res.message),
        backgroundColor: res.ok ? const Color(0xff181a18) : Colors.red.shade700,
      ),
    );
  }

  Widget _designerBar() {
    final multiple = _designers.length > 1;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xffe2e0d8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'WORKING FOR',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4),
              ),
              OutlinedButton.icon(
                onPressed: _joinDesigner,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const Text('Join another designer'),
              ),
              TextButton.icon(
                onPressed: _editContact,
                icon: const Icon(Icons.badge_outlined, size: 18),
                label: const Text('My contact details'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_designers.isEmpty)
            const Text(
              'You are not linked to any designer yet. Ask a designer for an invitation code, then choose Join another designer.',
              style: TextStyle(color: Color(0xff5f605b)),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (multiple)
                  ChoiceChip(
                    label: Text('All designers (${_designers.length})'),
                    selected: _designerFilter.isEmpty,
                    onSelected: (_) => _selectDesigner(''),
                  ),
                for (final d in _designers)
                  ChoiceChip(
                    label: Text(d['name'].toString()),
                    selected: multiple ? _designerFilter == d['id'].toString() : true,
                    onSelected: (_) => _selectDesigner(multiple ? d['id'].toString() : ''),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<bool> _updateStock(String id, String action, int quantity, {String? note}) async {
    if (_updatingIds.contains(id)) return false;
    setState(() => _updatingIds.add(id));
    final res = await _apiService.updateInventoryItem(id, action: action, quantity: quantity, note: note);
    final ok = res['_id'] != null;
    if (mounted) {
      setState(() => _updatingIds.remove(id));
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Update failed'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
    await _fetchData(showLoader: false);
    return ok;
  }

  Future<void> _quickReplenish(dynamic item, int recommendedQty) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Replenish ${item['productName']}'),
        content: Text(
          'Confirm one-click restock of +$recommendedQty units for ${item['productName']}? Stock will be updated in warehouse inventory.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff171817),
              foregroundColor: Colors.white,
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Restock +$recommendedQty Units'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final ok = await _updateStock(
        item['_id'],
        'add',
        recommendedQty,
        note: 'Warehouse Replenishment +$recommendedQty units',
      );
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✓ Replenished +$recommendedQty units for ${item['productName']}'),
            backgroundColor: const Color(0xff181a18),
          ),
        );
      }
    }
  }

  Future<void> _showMovementHistory(dynamic item) async {
    final List<dynamic> changes = item['recentChanges'] ?? [];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Row(
          children: [
            const Icon(Icons.history, size: 20, color: Color(0xff181a18)),
            const SizedBox(width: 8),
            Text(
              'Stock Movement Audit · ${item['productName']}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: changes.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('No warehouse stock movements recorded yet.',
                        style: TextStyle(color: Colors.black54)),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: changes.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, index) {
                    final c = changes[index];
                    final action = c['action']?.toString() ?? 'set';
                    final qty = c['quantity'] ?? 0;
                    final prev = c['previousStock'] ?? 0;
                    final next = c['newStock'] ?? 0;
                    final note = c['note']?.toString() ?? '';
                    final isAdd = action == 'add';

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: isAdd ? const Color(0xffecfdf5) : const Color(0xfffdf2f2),
                        child: Icon(
                          isAdd ? Icons.arrow_upward : Icons.arrow_downward,
                          size: 14,
                          color: isAdd ? const Color(0xff059669) : const Color(0xffc81e1e),
                        ),
                      ),
                      title: Text(
                        '$action: ${isAdd ? "+$qty" : "-$qty"} units ($prev → $next)',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      subtitle: note.isNotEmpty
                          ? Text(note, style: const TextStyle(fontSize: 11, color: Colors.black54))
                          : null,
                      trailing: Text(
                        c['timestamp'] != null
                            ? DateTime.tryParse(c['timestamp'].toString())?.toLocal().toString().substring(0, 16) ?? ''
                            : '',
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _editPriceDialog(dynamic item) async {
    final controller = TextEditingController(text: item['unitPrice'].toString());
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update Price — ${item['productName']}'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Price Per Unit (₹)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, double.tryParse(controller.text.trim())),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Dispose after the dialog's closing animation has finished.
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);

    if (result != null) {
      final res = await _apiService.updateInventoryItem(
        item['_id'],
        unitPrice: result,
        expectedVersion: (item['__v'] as num?)?.toInt(),
      );
      if (res['_id'] == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Failed to update price'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      await _fetchData(showLoader: false);
    }
  }

  Future<void> _logout() async {
    await _apiService.logout();
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _inventory.where((item) {
      final name = (item['productName'] ?? '').toString().toLowerCase();
      final type = (item['apparelType'] ?? '').toString().toLowerCase();
      final q = _searchQuery.toLowerCase();
      final matchesSearch = name.contains(q) || type.contains(q);

      final stock = (item['stockQuantity'] as num?)?.toInt() ?? 0;
      final threshold = (item['lowStockThreshold'] as num?)?.toInt() ?? 15;

      bool matchesFilter = true;
      if (_statusFilter == 'low') {
        matchesFilter = stock > 0 && stock < threshold;
      } else if (_statusFilter == 'critical') {
        matchesFilter = stock <= 0;
      } else if (_statusFilter == 'healthy') {
        matchesFilter = stock >= threshold;
      }

      return matchesSearch && matchesFilter;
    }).toList();

    double totalVal = (_summary['totalInventoryValue'] as num?)?.toDouble() ?? 0.0;
    int availStock = (_summary['availableStock'] as num?)?.toInt() ?? 0;
    int lowStock = (_summary['lowStockItems'] as num?)?.toInt() ?? 0;
    int criticalCount = (_summary['criticalStockItems'] as num?)?.toInt() ?? 0;
    int totalProds = (_summary['totalProducts'] as num?)?.toInt() ?? _inventory.length;
    int healthScore = (_summary['stockHealthScore'] as num?)?.toInt() ?? 100;
    String healthStatus = _summary['healthStatus']?.toString() ?? 'OPTIMAL';
    List<dynamic> replenishmentList = _summary['replenishmentList'] ?? [];

    final initials = _userName.split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join().toUpperCase();

    return Scaffold(
      backgroundColor: const Color(0xfff6f5f1),
      body: SafeArea(
        child: Column(
          children: [
            // Top Bar with LA FABRICA Logo ONLY (Strictly isolated — NO Designer links!)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 820;
                  final brandAndBadge = Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('LA', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 23, letterSpacing: -1)),
                          SizedBox(width: 4),
                          Text('FÁBRICA', style: TextStyle(fontWeight: FontWeight.w300, fontSize: 23, letterSpacing: -1)),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xff171817),
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: const Text(
                          'INVENTORY PORTAL',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.5, color: Colors.white),
                        ),
                      ),
                    ],
                  );
                  final searchBox = SizedBox(
                    width: narrow ? double.infinity : 240,
                    height: 42,
                    child: TextField(
                      onChanged: (val) => setState(() => _searchQuery = val),
                      decoration: InputDecoration(
                        hintText: 'Filter stock items',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide.none),
                        isDense: true,
                      ),
                    ),
                  );
                  final userRow = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: const Color(0xff171817),
                        child: Text(
                          initials.isEmpty ? 'IV' : initials,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          _userName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.logout, size: 18),
                        tooltip: 'Logout',
                        onPressed: _logout,
                      ),
                    ],
                  );

                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [Flexible(child: brandAndBadge), const SizedBox(width: 8), Flexible(child: userRow)],
                        ),
                        const SizedBox(height: 12),
                        searchBox,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      brandAndBadge,
                      const Spacer(),
                      searchBox,
                      const SizedBox(width: 22),
                      userRow,
                    ],
                  );
                },
              ),
            ),
            const Divider(height: 1),

            // Content Area
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(34, 32, 34, 40),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1360),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('MANAGEMENT OVERVIEW',
                                  style: TextStyle(fontSize: 12, letterSpacing: 2.2, fontWeight: FontWeight.w800)),
                              SizedBox(height: 6),
                              Text('Inventory & Stock Control Hub',
                                  style: TextStyle(fontSize: 34, letterSpacing: -1.2, fontWeight: FontWeight.w900)),
                              SizedBox(height: 6),
                              Text('Manage product quantities, record stock movements, and resolve replenishment bottlenecks.',
                                  style: TextStyle(color: Color(0xff6e706b), fontSize: 14)),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.refresh),
                            onPressed: _fetchData,
                            tooltip: 'Refresh Inventory',
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      _designerBar(),
                      const SizedBox(height: 24),

                      // FEATURE 3: STOCK HEALTH BANNER
                      _StockHealthBanner(
                        healthScore: healthScore,
                        healthStatus: healthStatus,
                        lowStockCount: lowStock,
                        criticalCount: criticalCount,
                        totalItems: totalProds,
                      ),
                      const SizedBox(height: 24),

                      // Metrics Grid
                      Row(
                        children: [
                          _MetricBox(title: 'TOTAL PRODUCTS', value: '$totalProds', subtitle: 'Managed Items'),
                          const SizedBox(width: 16),
                          _MetricBox(title: 'AVAILABLE STOCK', value: '$availStock', subtitle: 'Units in Warehouse'),
                          const SizedBox(width: 16),
                          _MetricBox(
                            title: 'LOW STOCK ALERT',
                            value: '$lowStock',
                            subtitle: 'Below Safety Buffer',
                            isWarning: lowStock > 0,
                          ),
                          const SizedBox(width: 16),
                          _MetricBox(
                            title: 'TOTAL VALUATION',
                            value: '₹${totalVal.toStringAsFixed(0)}',
                            subtitle: 'Valuation = Stock × Price',
                            isAccent: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),

                      // FEATURE 3: REPLENISHMENT CAROUSEL
                      if (replenishmentList.isNotEmpty) ...[
                        _ReplenishmentSection(
                          replenishmentList: replenishmentList,
                          onReplenish: _quickReplenish,
                        ),
                        const SizedBox(height: 32),
                      ],

                      // FILTER CHIPS
                      Row(
                        children: [
                          const Text(
                            'FILTER BY STOCK STATUS:',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2),
                          ),
                          const SizedBox(width: 14),
                          _filterChip('all', 'All Products (${_inventory.length})'),
                          const SizedBox(width: 8),
                          _filterChip('low', 'Low Stock ($lowStock)'),
                          const SizedBox(width: 8),
                          _filterChip('critical', 'Out of Stock ($criticalCount)'),
                          const SizedBox(width: 8),
                          _filterChip('healthy', 'Healthy Buffer'),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Table View
                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.all(60),
                          child: Center(child: CircularProgressIndicator(color: Colors.black)),
                        )
                      else if (filtered.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(60),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xffe2e0d8)),
                          ),
                          child: const Column(
                            children: [
                              Icon(Icons.inventory_2_outlined, size: 48, color: Color(0xffa2a39b)),
                              SizedBox(height: 16),
                              Text('No inventory records matching your filter.',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                              SizedBox(height: 6),
                              Text('Assigned designer has not published matching apparel designs yet.',
                                  style: TextStyle(color: Color(0xff74756f))),
                            ],
                          ),
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xffe2e0d8)),
                          ),
                          child: Table(
                            columnWidths: const {
                              0: FlexColumnWidth(2.6),
                              1: FlexColumnWidth(1.4),
                              2: FlexColumnWidth(2.4),
                              3: FlexColumnWidth(1.6),
                              4: FlexColumnWidth(1.8),
                              5: FlexColumnWidth(1.4),
                              6: FlexColumnWidth(1.2),
                            },
                            children: [
                              // Table Header
                              TableRow(
                                decoration: const BoxDecoration(
                                  color: Color(0xfff7f7f3),
                                  border: Border(bottom: BorderSide(color: Color(0xffe2e0d8))),
                                ),
                                children: [
                                  _th('APPAREL DESIGN'),
                                  _th('SILHOUETTE'),
                                  _th('STOCK & BUFFER'),
                                  _th('UNIT PRICE'),
                                  _th('TOTAL VALUATION'),
                                  _th('HEALTH'),
                                  _th('AUDIT'),
                                ],
                              ),
                              // Table Rows
                              for (var item in filtered) ...[
                                TableRow(
                                  decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: Color(0xfff0efe9))),
                                  ),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 36,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: const Color(0xff171817),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: const Icon(Icons.inventory_2, color: Colors.white, size: 20),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item['productName'] ?? 'Product',
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                if (_designers.length > 1 && (item['designerName'] ?? '').toString().isNotEmpty)
                                                  Text(
                                                    'for ${item['designerName']}',
                                                    style: const TextStyle(fontSize: 12, color: Color(0xff5f605b)),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      child: Text(
                                        (item['apparelLabel'] ?? item['apparelType'] ?? 'Apparel').toUpperCase(),
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xff6e706b)),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              IconButton(
                                                icon: const Icon(Icons.remove_circle_outline, size: 18),
                                                onPressed: _updatingIds.contains(item['_id']) ? null : () => _updateStock(item['_id'], 'reduce', 5),
                                                tooltip: 'Deduct 5 stock',
                                              ),
                                              Text(
                                                '${item['stockQuantity']}',
                                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.add_circle_outline, size: 18),
                                                onPressed: _updatingIds.contains(item['_id']) ? null : () => _updateStock(item['_id'], 'add', 5),
                                                tooltip: 'Add 5 stock',
                                              ),
                                            ],
                                          ),
                                          _MiniStockProgress(
                                            stock: (item['stockQuantity'] as num?)?.toInt() ?? 0,
                                            threshold: (item['lowStockThreshold'] as num?)?.toInt() ?? 15,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      child: InkWell(
                                        onTap: () => _editPriceDialog(item),
                                        child: Row(
                                          children: [
                                            Text(
                                              '₹${item['unitPrice']}',
                                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                            ),
                                            const SizedBox(width: 4),
                                            const Icon(Icons.edit_outlined, size: 13, color: Colors.grey),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      child: Text(
                                        '₹${(((item['stockQuantity'] as num?) ?? 0) * ((item['unitPrice'] as num?) ?? 0)).toStringAsFixed(0)}',
                                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xff171817)),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      child: _StatusChip(
                                        stock: (item['stockQuantity'] as num?)?.toInt() ?? 0,
                                        threshold: (item['lowStockThreshold'] as num?)?.toInt() ?? 15,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                                      child: IconButton(
                                        icon: const Icon(Icons.history, size: 18, color: Color(0xff74756f)),
                                        tooltip: 'Movement Audit Log',
                                        onPressed: () => _showMovementHistory(item),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String key, String label) {
    final sel = _statusFilter == key;
    return ChoiceChip(
      selected: sel,
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 11,
        fontWeight: sel ? FontWeight.bold : FontWeight.normal,
        color: sel ? Colors.black : Colors.black87,
      ),
      selectedColor: const Color(0xffd9ee57),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(2),
        side: BorderSide(color: sel ? const Color(0xffd9ee57) : Colors.black12),
      ),
      onSelected: (_) => setState(() => _statusFilter = key),
    );
  }

  Widget _th(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Text(
        title,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2, color: Color(0xff74756f)),
      ),
    );
  }
}

// ---------------------------------------------------------
// FEATURE 3: STOCK HEALTH BANNER
// ---------------------------------------------------------
class _StockHealthBanner extends StatelessWidget {
  const _StockHealthBanner({
    required this.healthScore,
    required this.healthStatus,
    required this.lowStockCount,
    required this.criticalCount,
    required this.totalItems,
  });

  final int healthScore;
  final String healthStatus;
  final int lowStockCount;
  final int criticalCount;
  final int totalItems;

  @override
  Widget build(BuildContext context) {
    final isOptimal = healthStatus == 'OPTIMAL';
    final isCritical = healthStatus == 'CRITICAL';
    final Color accentColor = isOptimal
        ? const Color(0xff059669)
        : (isCritical ? const Color(0xffc81e1e) : const Color(0xffd97706));

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xffe2e0d8)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isOptimal ? Icons.verified_outlined : (isCritical ? Icons.error_outline : Icons.warning_amber),
              color: accentColor,
              size: 28,
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'WAREHOUSE HEALTH INDEX · $healthScore%',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.5,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Text(
                        healthStatus,
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: accentColor),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  isOptimal
                      ? 'Warehouse catalog inventory is healthy and all active garments are safely above minimum replenishment thresholds.'
                      : (isCritical
                          ? 'Critical warehouse alert: $criticalCount styles have depleted completely to 0 units.'
                          : 'Buffer notice: $lowStockCount styles are below safety reorder buffers and need restock batches.'),
                  style: const TextStyle(fontSize: 13, color: Color(0xff6e706b)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(
            width: 140,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('$healthScore% Healthy',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: healthScore / 100,
                    minHeight: 8,
                    backgroundColor: const Color(0xffecece7),
                    valueColor: AlwaysStoppedAnimation(accentColor),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------
// FEATURE 3: REPLENISHMENT QUEUE
// ---------------------------------------------------------
class _ReplenishmentSection extends StatelessWidget {
  const _ReplenishmentSection({
    required this.replenishmentList,
    required this.onReplenish,
  });

  final List<dynamic> replenishmentList;
  final Function(dynamic item, int qty) onReplenish;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xff171817),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.bolt, color: Color(0xffd9ee57), size: 18),
              SizedBox(width: 8),
              Text(
                'WAREHOUSE REPLENISHMENT RADAR',
                style: TextStyle(
                  color: Color(0xffd9ee57),
                  fontWeight: FontWeight.w900,
                  fontSize: 11,
                  letterSpacing: 1.5,
                ),
              ),
              Spacer(),
              Text('Fast-track restocking queue',
                  style: TextStyle(color: Colors.white54, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: replenishmentList.map((item) {
              final stock = item['stockQuantity'] ?? 0;
              final rec = item['recommendedRestock'] ?? 25;
              final isCritical = item['urgency'] == 'CRITICAL';

              return Container(
                width: 290,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xff222422),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(
                    color: isCritical ? const Color(0xffe95b4d) : const Color(0xff444744),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            item['productName'] ?? 'Item',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isCritical
                                ? const Color(0x33e95b4d)
                                : const Color(0x33d97706),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: Text(
                            isCritical ? 'OUT OF STOCK' : 'LOW ($stock left)',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: isCritical
                                  ? const Color(0xffe95b4d)
                                  : const Color(0xfff39c12),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Suggest: +$rec units',
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xffd9ee57),
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                          ),
                          onPressed: () => onReplenish(item, rec as int),
                          child: const Text('Restock',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------
// MINI STOCK PROGRESS BAR
// ---------------------------------------------------------
class _MiniStockProgress extends StatelessWidget {
  const _MiniStockProgress({required this.stock, required this.threshold});
  final int stock;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final double target = (threshold * 2).toDouble();
    final double progress = (stock / target).clamp(0.0, 1.0);
    final isOut = stock <= 0;
    final isLow = stock > 0 && stock < threshold;
    final color = isOut ? const Color(0xffc81e1e) : (isLow ? const Color(0xffd97706) : const Color(0xff059669));

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: progress,
          minHeight: 4,
          backgroundColor: const Color(0xfff0efe9),
          valueColor: AlwaysStoppedAnimation(color),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------
// METRIC BOX
// ---------------------------------------------------------
class _MetricBox extends StatelessWidget {
  const _MetricBox({
    required this.title,
    required this.value,
    required this.subtitle,
    this.isAccent = false,
    this.isWarning = false,
  });

  final String title;
  final String value;
  final String subtitle;
  final bool isAccent;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: isAccent ? const Color(0xff171817) : Colors.white,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isWarning
                ? const Color(0xffd97706)
                : (isAccent ? const Color(0xff171817) : const Color(0xffe2e0d8)),
            width: isWarning ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                    color: isAccent
                        ? const Color(0xffd9ee57)
                        : (isWarning ? const Color(0xffd97706) : const Color(0xff74756f)),
                  ),
                ),
                if (isWarning)
                  const Icon(Icons.warning_amber, size: 14, color: Color(0xffd97706)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              value,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: isAccent ? Colors.white : const Color(0xff171817),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 11,
                color: isAccent ? const Color(0xffb5b7b0) : const Color(0xff74756f),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------
// STATUS CHIP
// ---------------------------------------------------------
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.stock, required this.threshold});
  final int stock;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final isOut = stock <= 0;
    final isLow = stock > 0 && stock < threshold;
    final color = isOut ? const Color(0xffc81e1e) : (isLow ? const Color(0xffd97706) : const Color(0xff059669));
    final bg = isOut ? const Color(0xfffdf2f2) : (isLow ? const Color(0xfffffbeb) : const Color(0xffecfdf5));
    final text = isOut ? 'Critical (0)' : (isLow ? 'Low Stock' : 'Healthy');

    return UnconstrainedBox(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
        ),
      ),
    );
  }
}

/// Asks for an invitation code. Owns its controller so it is disposed safely with the dialog.
class _JoinDesignerDialog extends StatefulWidget {
  const _JoinDesignerDialog();

  @override
  State<_JoinDesignerDialog> createState() => _JoinDesignerDialogState();
}

class _JoinDesignerDialogState extends State<_JoinDesignerDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Join another designer'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Enter the invitation code the designer sent you. You keep your current designers.'),
          const SizedBox(height: 14),
          TextField(
            controller: _code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
            decoration: const InputDecoration(
              labelText: 'Invitation code',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _code.text.trim()),
          child: const Text('Join'),
        ),
      ],
    );
  }
}

/// Edit the name and phone number your designers see.
class _ContactDialog extends StatefulWidget {
  const _ContactDialog({required this.initialName, required this.initialPhone});

  final String initialName;
  final String initialPhone;

  @override
  State<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends State<_ContactDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.initialName);
  late final TextEditingController _phone = TextEditingController(text: widget.initialPhone);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('My contact details'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The designers you work for can see your name, email and phone number so they can reach you. Nobody else can.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumber],
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                helperText: 'Include the country code, for example +91 98765 43210',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, {'name': _name.text.trim(), 'phone': _phone.text.trim()}),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
