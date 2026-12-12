import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/tags.dart';
import '../catalogue/catalogue_api.dart' show StoredImage;
import '../common/common.dart' show TableCol, TableHead, kTableMinWidth;
import '../shell/app_shell.dart' show roleLabel;

const _limit = 25;
typedef UserQuery = (String role, String search, String status, int offset);

/// GET /users with the same parameters the web app sends.
final usersProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, UserQuery>((ref, q) => ref.watch(apiProvider).map('/users',
    query: {'limit': _limit, 'offset': q.$4, 'role': q.$1, 'search': q.$2, 'status': q.$3}));

const _titles = {
  'OFFICE_STAFF': ('Office staff', "People who manage the catalogue, customers and approvals' proposals."),
  'SALESMAN': ('Salesmen', 'Field salesmen with their routes and vehicles.'),
  'CUSTOMER': ('Customers', 'The shops you supply.'),
};

class UsersScreen extends ConsumerStatefulWidget {
  /// Fixed role for the Office staff / Salesmen / Customers pages; null on the Users page, which has a role filter.
  final String? role;
  const UsersScreen({super.key, this.role});
  @override ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  String _filter = '', _search = '', _status = '';
  int _offset = 0;
  Timer? _debounce;
  final _box = TextEditingController();

  @override
  void didUpdateWidget(UsersScreen old) {
    super.didUpdateWidget(old);
    if (old.role != widget.role) setState(() { _filter = ''; _offset = 0; _box.clear(); _search = ''; });
  }
  @override void dispose() { _debounce?.cancel(); _box.dispose(); super.dispose(); }

  String get _active => widget.role ?? _filter;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    final role = widget.role;
    final (title, sub) = role == null ? ('Users', 'Everyone who can sign in: administrators, office staff, salesmen and customers.') : _titles[role]!;
    final q = ref.watch(usersProvider((_active, _search, _status, _offset)));
    final counts = (q.valueOrNull?['countsByRole'] as Map?)?.cast<String, dynamic>() ?? const {};
    final total = counts.values.fold<int>(0, (a, b) => a + (b as int));
    final canCreate = role == 'CUSTOMER' ? me.can('user:create:customer') : (me.can('user:create:staff') || me.can('user:create:customer'));
    final createLabel = role == null ? 'Create user' : 'Add ${role == 'OFFICE_STAFF' ? 'office staff' : role.toLowerCase()}';
    return PageScaffold(
      title: title, subtitle: sub,
      actions: [if (canCreate) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/users/new${role == null ? '' : '?role=$role'}'), icon: const Icon(Icons.add), label: Text(createLabel))],
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 320, child: TextField(controller: _box, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: role == 'CUSTOMER' ? 'Search shop, owner, phone or email' : 'Search name, phone or email', isDense: true,
            suffixIcon: _box.text.isEmpty ? null : IconButton(icon: const Icon(Icons.close), onPressed: () { _box.clear(); setState(() { _search = ''; _offset = 0; }); })),
            onChanged: (v) { _debounce?.cancel(); _debounce = Timer(const Duration(milliseconds: 300), () { if (mounted) setState(() { _search = v.trim(); _offset = 0; }); }); })),
          // One row that scrolls sideways on a narrow screen instead of wrapping onto several lines.
          if (role == null) ConstrainedBox(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width - 60), child: SingleChildScrollView(key: const ValueKey('user-filters'), scrollDirection: Axis.horizontal, child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (v, l, n) in [('', 'All', total), ('ADMIN', 'Administrators', counts['ADMIN'] ?? 0), ('OFFICE_STAFF', 'Office staff', counts['OFFICE_STAFF'] ?? 0), ('SALESMAN', 'Salesmen', counts['SALESMAN'] ?? 0), ('CUSTOMER', 'Customers', counts['CUSTOMER'] ?? 0)])
              Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text('$l  $n'), selected: _filter == v, onSelected: (_) => setState(() { _filter = v; _offset = 0; }))),
          ]))),
          SizedBox(width: 170, child: DropdownButtonFormField<String>(initialValue: _status, isDense: true, isExpanded: true, decoration: const InputDecoration(isDense: true), items: const [
            DropdownMenuItem(value: '', child: Text('Any status')), DropdownMenuItem(value: 'ACTIVE', child: Text('Active')), DropdownMenuItem(value: 'INACTIVE', child: Text('Inactive')), DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspended'))],
            onChanged: (v) => setState(() { _status = v ?? ''; _offset = 0; }))),
        ])),
        const Divider(height: 1),
        AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(usersProvider), builder: (d) {
          final items = (d['items'] as List).cast<Map<String, dynamic>>(), totalRows = d['total'] as int;
          if (items.isEmpty) {
            final filtered = _search.isNotEmpty || _status.isNotEmpty;
            return EmptyState(title: filtered ? 'No one matches' : 'No one here yet', body: filtered ? 'Try a different search or filter.' : 'Accounts you create appear here.', icon: Icons.groups_outlined);
          }
          return Column(children: [
            Padding(padding: const EdgeInsets.only(top: 8), child: TableHead(columns: _userCols(role == null))),
            for (final u in items) _UserRow(u: u, showRole: role == null, last: u == items.last),
            Padding(padding: const EdgeInsets.all(12), child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
              Text('${_offset + 1}–${_offset + items.length} of $totalRows', style: const TextStyle(color: InaivoColors.inkMuted)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)), onPressed: _offset == 0 ? null : () => setState(() => _offset = (_offset - _limit).clamp(0, 1 << 30)), child: const Text('Previous')),
                const SizedBox(width: 8),
                OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)), onPressed: _offset + _limit >= totalRows ? null : () => setState(() => _offset += _limit), child: const Text('Next')),
              ]),
            ])),
          ]);
        }),
      ])),
    );
  }
}

/// The web users table: Name, Phone, Email, [Role], Route, Status, Last sign-in. A phone keeps its cards (TableHead is empty below kTableMinWidth).
List<TableCol> _userCols(bool showRole) => [const TableCol('Name', flex: 3), const TableCol('Phone', flex: 2), const TableCol('Email', flex: 3), if (showRole) const TableCol('Role', flex: 2), const TableCol('Route', flex: 2), const TableCol('Status', flex: 2), const TableCol('Last sign-in', flex: 2)];

class _UserRow extends StatelessWidget {
  final Map<String, dynamic> u; final bool showRole, last;
  const _UserRow({required this.u, required this.showRole, required this.last});
  @override
  Widget build(BuildContext context) {
    final shop = u['shopName'] as String?, name = shop ?? u['fullName'] as String, active = u['status'] == 'ACTIVE';
    final initialsAvatar = CircleAvatar(radius: 19, backgroundColor: active ? InaivoColors.forest : const Color(0xFF9AA59D), child: Text(initialsOf(name), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)));
    // The person's own profile photo (same file as My profile), cropped to the circle; initials when there is none, while it loads, or if it cannot load.
    final photoId = u['avatarFileId'] as String?;
    final avatar = photoId == null ? initialsAvatar
      : SizedBox(key: const ValueKey('user-photo'), width: 38, height: 38, child: ClipOval(child: StoredImage(fileId: photoId, name: name, size: 38, round: true, viewable: false, fallbackChild: initialsAvatar)));
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15), overflow: TextOverflow.ellipsis),
      if (shop != null) Text(u['fullName'] as String, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5), overflow: TextOverflow.ellipsis),
    ]);
    final bits = <Widget>[
      if (showRole) RoleBadge(role: u['role'] as String, label: roleLabel(u['role'] as String)),
      StatusChip.status(u['status'] as String),
      if (u['mustChangePassword'] == true) const StatusChip('Must change password', tone: Tone.wait),
    ];
    return InkWell(onTap: () => context.go('/users/${u['id']}'), child: Container(
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: InaivoColors.line))), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= kTableMinWidth - 32;   // the row's inner width (the list is 32px wider: its own padding)
        final detail = [u['phone'], if (u['email'] != null) u['email'], if (u['routeName'] != null) 'Route: ${u['routeName']}'].join('  ·  ');
        if (wide) {
          Widget cell(int flex, Widget child) => Expanded(flex: flex, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: child));
          const muted = TextStyle(color: InaivoColors.inkMuted, fontSize: 13);
          return Row(children: [
            cell(3, Row(children: [avatar, const SizedBox(width: 10), Expanded(child: title)])),
            cell(2, Text('${u['phone']}', style: const TextStyle(fontSize: 13.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
            cell(3, Text('${u['email'] ?? '—'}', style: muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (showRole) cell(2, Align(alignment: Alignment.centerLeft, child: RoleBadge(role: u['role'] as String, label: roleLabel(u['role'] as String)))),
            cell(2, Text('${u['routeName'] ?? '—'}', style: const TextStyle(fontSize: 13.5), maxLines: 2, overflow: TextOverflow.ellipsis)),
            cell(2, Wrap(spacing: 6, runSpacing: 4, children: [StatusChip.status(u['status'] as String), if (u['mustChangePassword'] == true) const StatusChip('Must change password', tone: Tone.wait)])),
            cell(2, Text(u['lastLoginAt'] == null ? 'Never' : dateText(u['lastLoginAt'], time: true), style: muted)),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [avatar, const SizedBox(width: 12), Expanded(child: title)]), const SizedBox(height: 6),
          Text(detail, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)), const SizedBox(height: 8), Wrap(spacing: 6, runSpacing: 4, children: bits),
        ]);
      }),
    ));
  }
}
