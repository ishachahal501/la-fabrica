import 'dart:async';

import 'package:flutter/material.dart';

import '../models/design_project.dart';
import '../services/api_service.dart';
import '../studio/studio_screen.dart';
import '../widgets/apparel_mockup.dart';

class DesignerDashboard extends StatefulWidget {
  const DesignerDashboard({super.key});

  @override
  State<DesignerDashboard> createState() => _DesignerDashboardState();
}

class _DesignerDashboardState extends State<DesignerDashboard> {
  final ApiService _apiService = ApiService();
  String _userName = 'Designer';
  bool _isLoading = false;
  String _searchQuery = '';
  int _unread = 0;
  Timer? _unreadTimer;

  final List<DesignProject> _projects = [];

  @override
  void initState() {
    super.initState();
    _loadData();
    _loadUnread();
    // Check for new inventory-manager activity once a minute while the dashboard is open.
    _unreadTimer = Timer.periodic(const Duration(seconds: 60), (_) => _loadUnread());
  }

  @override
  void dispose() {
    _unreadTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadUnread() async {
    final n = await _apiService.getUnreadActivityCount();
    if (mounted && n != _unread) setState(() => _unread = n);
  }

  Future<void> _openTeam(int tab) async {
    await Navigator.pushNamed(context, '/designer/activity', arguments: tab);
    if (mounted) _loadUnread();
  }

  Future<void> _loadData() async {
    final name = await _apiService.getUserName();
    if (mounted && name != null && name.isNotEmpty) {
      setState(() => _userName = name);
    }
    await _fetchDesigns();
  }

  Future<void> _fetchDesigns() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final remoteDesigns = await _apiService.getDesigns();
    if (mounted) {
      final List<DesignProject> fetched = remoteDesigns.map((d) {
        final typeStr = d['apparelType'] ?? d['template'] ?? 'tshirt';
        final type = ApparelType.values.firstWhere(
          (e) => e.name == typeStr,
          orElse: () => ApparelType.tshirt,
        );
        
        Color apparelColor = const Color(0xff222523);
        final rawColor = d['apparelColor']?.toString();
        if (rawColor != null && rawColor.isNotEmpty) {
          String hex = rawColor.replaceAll('#', '');
          if (hex.length == 6) hex = 'FF$hex';
          final val = int.tryParse(hex, radix: 16);
          if (val != null) apparelColor = Color(val);
        }

        return DesignProject(
          id: d['_id']?.toString(),
          name: d['name'] ?? 'Untitled Design',
          type: type,
          color: apparelColor,
          designData: null,
          edited: 'Saved in cloud',
        );
      }).toList();
      setState(() {
        _projects.clear();
        _projects.addAll(fetched);
        _isLoading = false;
      });
    }
  }

  void _openEditor(DesignProject project) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudioScreen(project: project)));
    if (mounted) {
      _fetchDesigns();
    }
  }

  Future<void> _createProject() async {
    final project = await showDialog<DesignProject>(context: context, builder: (_) => const _CreateProjectDialog());
    if (project == null || !mounted) return;

    // Create via API
    final res = await _apiService.createDesign(
      name: project.name,
      apparelType: project.type.name,
      initialStock: project.initialStock,
      unitPrice: project.unitPrice,
    );

    final createdId = res['design']?['_id']?.toString();
    if (createdId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ?? 'Could not create the design. Please try again.',
          ),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    final newProject = DesignProject(
      id: createdId,
      name: project.name,
      type: project.type,
      color: project.color,
      initialStock: project.initialStock,
      unitPrice: project.unitPrice,
      edited: 'Just created',
    );

    setState(() => _projects.insert(0, newProject));
    _openEditor(newProject);
  }

  Future<void> _logout() async {
    await _apiService.logout();
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    final initials = _userName.split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join().toUpperCase();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 820;
                  final navLinks = Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _NavLink(label: 'DESIGNS', active: true, onTap: () {}),
                      _NavLink(
                        label: 'Inventory',
                        onTap: () => Navigator.pushNamed(context, '/designer/inventory'),
                      ),
                      _NavLink(label: 'Activity', badge: _unread, onTap: () => _openTeam(0)),
                      _NavLink(label: 'Team', onTap: () => _openTeam(1)),
                    ],
                  );
                  final brandAndNav = narrow
                      ? const _Brand()
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const _Brand(),
                            const SizedBox(width: 24),
                            navLinks,
                          ],
                        );
                  final searchBox = SizedBox(
                    width: narrow ? double.infinity : 230,
                    height: 42,
                    child: TextField(
                      onChanged: (val) => setState(() => _searchQuery = val.trim()),
                      decoration: InputDecoration(
                        hintText: 'Search your designs',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  );
                  final userRow = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: const Color(0xffd9ee57),
                        child: Text(
                          initials.isEmpty ? 'DS' : initials,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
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
                          children: [brandAndNav, Flexible(child: userRow)],
                        ),
                        const SizedBox(height: 8),
                        navLinks,
                        const SizedBox(height: 8),
                        searchBox,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      brandAndNav,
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
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(34, 52, 34, 40),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1360),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_unread > 0) ...[
                        _UnreadBanner(count: _unread, onTap: () => _openTeam(0)),
                        const SizedBox(height: 24),
                      ],
                      const Text('MY DESIGNS', style: TextStyle(fontSize: 13, letterSpacing: 2.2, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      const Text('Your design archive.', style: TextStyle(fontSize: 44, letterSpacing: -1.8, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      const Text('A considered collection of work in progress and ready-to-produce pieces.', style: TextStyle(color: Color(0xff6e706b), fontSize: 15)),
                      const SizedBox(height: 42),
                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.all(40.0),
                          child: Center(child: CircularProgressIndicator(color: Colors.black)),
                        )
                      else if (_projects.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 24),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xffe2e0d8)),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: const Color(0xfff6f5f1),
                                  borderRadius: BorderRadius.circular(32),
                                ),
                                child: const Icon(
                                  Icons.checkroom_rounded,
                                  size: 32,
                                  color: Color(0xff171817),
                                ),
                              ),
                              const SizedBox(height: 20),
                              const Text(
                                'NO DESIGNS IN YOUR ARCHIVE',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                  color: Color(0xff74756f),
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Start crafting your garment collection.',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                  color: Color(0xff171817),
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Create a design for T-Shirts, Hoodies, Sweatshirts, Tank Tops, or Polo Shirts.\nEvery design automatically provisions matching warehouse inventory.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Color(0xff6e706b),
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 28),
                              ElevatedButton.icon(
                                onPressed: _createProject,
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('CREATE FIRST DESIGN', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xff171817),
                                  foregroundColor: const Color(0xffd9ee57),
                                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                                  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Builder(
                          builder: (_) {
                            final q = _searchQuery.toLowerCase();
                            final filtered = q.isEmpty
                                ? _projects
                                : _projects
                                    .where((p) =>
                                        p.name.toLowerCase().contains(q) ||
                                        p.type.label.toLowerCase().contains(q))
                                    .toList();
                            return LayoutBuilder(
                              builder: (_, constraints) {
                                final columns = constraints.maxWidth > 1100 ? 4 : constraints.maxWidth > 700 ? 3 : 2;
                                return GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, crossAxisSpacing: 18, mainAxisSpacing: 18, childAspectRatio: .73),
                                  itemCount: filtered.length + 1,
                                  itemBuilder: (_, index) => index == filtered.length ? _NewDesignCard(onTap: _createProject) : _DesignCard(project: filtered[index], onTap: () => _openEditor(filtered[index])),
                                );
                              },
                            );
                          },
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
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => const Row(children: [Text('LA', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 23, letterSpacing: -1)), SizedBox(width: 4), Text('FÁBRICA', style: TextStyle(fontWeight: FontWeight.w300, fontSize: 23, letterSpacing: -1))]);
}

class _DesignCard extends StatelessWidget {
  const _DesignCard({required this.project, required this.onTap});
  final DesignProject project;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              color: const Color(0xffebeae5),
              child: ApparelMockup(
                type: project.type,
                color: project.color,
                child: Center(
                  child: Text(
                    project.name.split(' ').first.toUpperCase(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: project.color.computeLuminance() > .5 ? Colors.black : Colors.white,
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 15),
          Text(project.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          Text('${project.type.label}  ·  ${project.edited}', style: const TextStyle(fontSize: 12, color: Color(0xff787a75))),
        ],
      ),
    );
  }
}

class _NewDesignCard extends StatelessWidget { const _NewDesignCard({required this.onTap}); final VoidCallback onTap; @override Widget build(BuildContext context) => InkWell(onTap: onTap, child: Container(decoration: BoxDecoration(border: Border.all(color: const Color(0xffa5a69f), width: 1.2), color: const Color(0xffefeee9)), child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add, size: 46), SizedBox(height: 17), Text('New design', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)), SizedBox(height: 6), Text('Start with a blank piece', style: TextStyle(fontSize: 12, color: Color(0xff74756f)))]))); }

class _CreateProjectDialog extends StatefulWidget { const _CreateProjectDialog(); @override State<_CreateProjectDialog> createState() => _CreateProjectDialogState(); }
class _CreateProjectDialogState extends State<_CreateProjectDialog> {
  final _name = TextEditingController();
  final _stock = TextEditingController(text: '50');
  final _price = TextEditingController(text: '700');
  ApparelType _selected = ApparelType.tshirt;

  @override
  void dispose() {
    _name.dispose();
    _stock.dispose();
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('NEW PROJECT', style: TextStyle(fontSize: 11, letterSpacing: 2, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              const Text('Make something distinct.', style: TextStyle(fontSize: 31, fontWeight: FontWeight.w800, letterSpacing: -1)),
              const SizedBox(height: 28),
              const Text('PROJECT NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.3)),
              const SizedBox(height: 8),
              TextField(controller: _name, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. Midnight Collection', border: OutlineInputBorder(borderRadius: BorderRadius.zero))),
              const SizedBox(height: 24),
              const Text('CHOOSE YOUR APPAREL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.3)),
              const SizedBox(height: 12),
              Wrap(spacing: 9, runSpacing: 9, children: ApparelType.values.map((type) => ChoiceChip(label: Text(type.label), selected: _selected == type, onSelected: (_) => setState(() => _selected = type), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)), selectedColor: const Color(0xffd9ee57))).toList()),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('INITIAL STOCK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.3)),
                        const SizedBox(height: 8),
                        TextField(controller: _stock, keyboardType: TextInputType.number, decoration: const InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.zero), isDense: true)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('UNIT PRICE (₹)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.3)),
                        const SizedBox(height: 8),
                        TextField(controller: _price, keyboardType: TextInputType.number, decoration: const InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.zero), isDense: true)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 34),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15)),
                    onPressed: () {
                      final nameStr = _name.text.trim().isEmpty ? 'Untitled Project' : _name.text.trim();
                      final stockVal = int.tryParse(_stock.text.trim()) ?? 50;
                      final priceVal = double.tryParse(_price.text.trim()) ?? 700.0;
                      Navigator.pop(
                        context,
                        DesignProject(
                          name: nameStr,
                          type: _selected,
                          color: const Color(0xff292b28),
                          initialStock: stockVal,
                          unitPrice: priceVal,
                        ),
                      );
                    },
                    child: const Text('Create design  →'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _NavLink extends StatelessWidget {
  const _NavLink({required this.label, required this.onTap, this.active = false, this.badge = 0});

  final String label;
  final VoidCallback onTap;
  final bool active;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: TextStyle(
        fontSize: 12,
        letterSpacing: 1.8,
        fontWeight: active ? FontWeight.w900 : FontWeight.w700,
        color: active ? const Color(0xff171817) : const Color(0xff5f605b),
        decoration: active ? TextDecoration.underline : null,
        decorationThickness: 2,
      ),
    );
    return TextButton(
      onPressed: onTap,
      child: Badge(
        isLabelVisible: badge > 0,
        label: Text(badge > 99 ? '99+' : '$badge'),
        offset: const Offset(10, -8),
        child: Padding(
          padding: EdgeInsets.only(right: badge > 0 ? 10 : 0),
          child: text,
        ),
      ),
    );
  }
}

class _UnreadBanner extends StatelessWidget {
  const _UnreadBanner({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = count > 99 ? '99+' : '$count';
    return Semantics(
      button: true,
      liveRegion: true,
      label: '$label new updates from your inventory managers. Open activity.',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xfffbfdea),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xffd9ee57), width: 1.5),
          ),
          child: Row(
            children: [
              const Icon(Icons.notifications_active_outlined, color: Color(0xff171817)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '$label new update${count == 1 ? '' : 's'} from your inventory managers',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xff171817)),
                ),
              ),
              const Text('View activity', style: TextStyle(fontWeight: FontWeight.w800, decoration: TextDecoration.underline)),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
