import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../data/capabilities.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/tags.dart';
import '../../widgets/shop_map.dart';
import '../catalogue/catalogue_api.dart' show StoredImage;
import '../shell/app_shell.dart' show roleLabel;
import '../catalogue/product_kit.dart' show InfoGroup;
import '../customers/customers_screen.dart' show PhoneValue;
import '../dashboard/dash_kit.dart' show DashTone;
import 'discount_policy_card.dart';
import 'users_screen.dart' show usersProvider;

final userDetailProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, id) => ref.watch(apiProvider).map('/users/$id'));

/// The shop's customer ID (CUS-…). The user record does not carry it, so it is looked up among shops of that name and confirmed by its sign-in account.
final customerCodeProvider = FutureProvider.autoDispose.family<String?, ({String userId, String shop})>((ref, k) async {
  final api = ref.watch(apiProvider);
  final page = await api.map('/customers', query: {'search': k.shop, 'limit': '50'});
  for (final hit in (page['items'] as List? ?? const []).cast<Map>()) {
    if (hit['shopName'] != k.shop) continue;
    final c = await api.map('/customers/${hit['id']}');
    if (c['userId'] == k.userId) return c['customerCode'] as String?;
  }
  return null;
});

/// A readable temporary password with no look-alike characters (same alphabet as the web app).
String generatePassword() {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';
  final r = Random.secure();
  return List.generate(16, (_) => chars[r.nextInt(chars.length)]).join();
}

class UserDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const UserDetailScreen({super.key, required this.id});
  @override ConsumerState<UserDetailScreen> createState() => _UserDetailScreenState();
}

class _UserDetailScreenState extends ConsumerState<UserDetailScreen> {
  bool _busy = false;
  String? _shownPassword;

  void _refresh() { ref.invalidate(userDetailProvider(widget.id)); ref.invalidate(usersProvider); }   // invalidating the family drops every cached list page

  Future<void> _setStatus(String status) async {
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).patch('/users/${widget.id}', {'status': status});
      _refresh();
      if (mounted) notify(context, status == 'ACTIVE' ? 'Account activated.' : 'Account deactivated and signed out everywhere.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _reset(String name) async {
    final pw = TextEditingController(text: defaultTemporaryPassword);
    String? error;
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: Text('Reset password for $name'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('This signs them out everywhere and sets a temporary password they must change at next sign-in.'), const SizedBox(height: 14),
        TextField(controller: pw, decoration: deco('Temporary password', help: 'The standard temporary password is filled in. Or type another of at least $minPasswordLength characters.').copyWith(errorText: error)),
        Wrap(children: [TextButton.icon(onPressed: () => set(() => pw.text = defaultTemporaryPassword), icon: const Icon(Icons.refresh), label: const Text('Use standard password')), TextButton.icon(onPressed: () => set(() => pw.text = generatePassword()), icon: const Icon(Icons.casino_outlined), label: const Text('Generate a random one'))]),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () { final e = validateNewPassword(pw.text); if (e != null) { set(() => error = e); } else { Navigator.pop(c, true); } }, child: const Text('Reset password'))],
    )));
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post('/users/${widget.id}/reset-password', {'newPassword': pw.text});
      setState(() => _shownPassword = pw.text);
      _refresh();
      if (mounted) notify(context, 'Password reset. The person must change it at next sign-in.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    final q = ref.watch(userDetailProvider(widget.id));
    final shopMaps = ref.watch(capabilitiesProvider).valueOrNull?.shopLocation ?? false;   // an older server has no coordinates, so the card (and its Add button) is not shown
    return q.when(
      loading: () => const LoadingPanel(label: 'Loading user'),
      error: (e, _) => ErrorPanel(e, onRetry: () => ref.invalidate(userDetailProvider(widget.id))),
      data: (u) {
        final role = u['role'] as String, self = u['id'] == me.id, active = u['status'] == 'ACTIVE';
        final canEdit = me.can('user:update') || (role == 'CUSTOMER' && me.can('user:update:customer'));
        final shop = u['shopName'] as String?, c = (u['customer'] as Map?)?.cast<String, dynamic>(), s = (u['salesman'] as Map?)?.cast<String, dynamic>();
        final title = shop ?? u['fullName'] as String;
        final shopName = c?['shopName'] as String?;
        final code = role == 'CUSTOMER' && shopName != null ? ref.watch(customerCodeProvider((userId: u['id'] as String, shop: shopName))) : null;
        final actions = <Widget>[
          if (canEdit) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/users/${u['id']}/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
          if (me.can('user:reset-password') && !self) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _reset(u['fullName'] as String), icon: const Icon(Icons.key_outlined), label: const Text('Reset password')),
          if (me.can('user:update') && !self) active
            ? OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: InaivoColors.brick, side: const BorderSide(color: InaivoColors.brick)), onPressed: _busy ? null : () async {
                if (await confirmDialog(context, title: 'Deactivate ${u['fullName']}?', body: 'They will be signed out of every device immediately and will not be able to sign in again until you activate the account. Nothing is deleted.', confirm: 'Deactivate', danger: true)) _setStatus('INACTIVE'); }, child: const Text('Deactivate'))
            : FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _setStatus('ACTIVE'), child: const Text('Activate')),
        ];
        final account = InfoGroup(tone: DashTone.blue, icon: Icons.person_outline, title: 'Account information', rows: [
          role == 'CUSTOMER'
              ? ('Customer ID', Text(code?.isLoading == true ? 'Loading…' : code?.valueOrNull ?? 'Not available', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)))
              : ('User ID', Text('${u['id']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5))),
          ('Full name', txt(u['fullName'])), ('Phone (sign-in)', PhoneValue(u['phone'] as String?)), ('Email', txt(u['email'], empty: 'Not provided')),
          ('Role', Align(alignment: Alignment.centerLeft, child: RoleBadge(role: role, label: roleLabel(role)))), ('Created', txt(dateText(u['createdAt']))),
          ('Last sign-in', txt(u['lastLoginAt'] == null ? 'Never' : dateText(u['lastLoginAt'], time: true))),
          ('Password', u['mustChangePassword'] == true ? const Align(alignment: Alignment.centerLeft, child: StatusChip('Temporary: must be changed at next sign-in', tone: Tone.wait)) : txt(u['passwordChangedAt'] != null ? 'Changed ${dateText(u['passwordChangedAt'])}' : 'Set')),
        ]);
        final cards = <Widget>[account];
        if (c != null) {
          final addr = [c['address'], [c['city'], c['postalCode']].where((x) => x != null && '$x'.isNotEmpty).join(' ')].where((x) => x != null && '$x'.isNotEmpty).join(', ');
          cards.add(InfoGroup(tone: DashTone.purple, icon: Icons.storefront_outlined, title: 'Shop information', rows: [
            ('Shop name', txt(c['shopName'], empty: 'Not provided')), ('Owner', txt(c['ownerName'], empty: 'Not provided')), ('GSTIN', txt(c['gstin'], empty: 'Not provided')),
            ('Address', txt(addr, empty: 'Not provided')), ('Route', txt(c['routeName'], empty: 'Not assigned')), ('Credit limit', txt(money(c['creditLimit']))),
          ]));
          if (me.role == 'ADMIN' || me.role == 'OFFICE_STAFF') cards.add(DiscountPolicyCard(userId: u['id'] as String));
          final lat = (c['latitude'] as num?)?.toDouble(), lng = (c['longitude'] as num?)?.toDouble();
          if (shopMaps || lat != null) { cards.add(SectionCard(title: 'Shop location', subtitle: lat != null ? 'Saved map pin' : null,
            trailing: canEdit ? TextButton(onPressed: () => context.go('/users/${u['id']}/edit'), child: Text(lat != null ? 'Change' : 'Add')) : null,
            child: lat != null && lng != null
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [ShopLocationMap(latitude: lat, longitude: lng), const SizedBox(height: 10),
                  Text.rich(TextSpan(children: [const TextSpan(text: 'Latitude, longitude: ', style: TextStyle(color: InaivoColors.inkMuted)), TextSpan(text: '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}', style: const TextStyle(fontFamily: 'monospace'))]), style: const TextStyle(fontSize: 13))])
              : const Text('No location saved for this shop yet.', style: TextStyle(color: InaivoColors.inkMuted)))); }
        }
        if (s != null) {
          cards.add(InfoGroup(tone: DashTone.green, icon: Icons.local_shipping_outlined, title: 'Assignments', rows: [
            ('Route access', s['routeMode'] == 'ALL'
              ? Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [const StatusChip('All Routes', tone: Tone.info), Text('every active route${s['activeRouteCount'] != null ? ' (${s['activeRouteCount']} now)' : ''}, including routes added later', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])
              : s['routeName'] != null
                  ? Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [const StatusChip('Specific route', tone: Tone.neutral), Text('${s['routeName']} only', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])
                  : const Text('No route assigned', style: TextStyle(color: InaivoColors.inkMuted))),
            ('Vehicle', s['vehicleRegistration'] != null ? txt('${s['vehicleRegistration']} · ${s['vehicleName']}') : const Text('No vehicle assigned', style: TextStyle(color: InaivoColors.inkMuted))),
          ]));
        }
        return PageScaffold(
          title: title,
          subtitle: [roleLabel(role), if (!active) (u['status'] as String).toLowerCase(), if (self) 'this is you'].join('  ·  '),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(key: const ValueKey('user-hero'), width: double.infinity, margin: const EdgeInsets.only(bottom: 16), padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: DashTone.green.border), gradient: const LinearGradient(colors: [Color(0xFFF1F8F3), Colors.white], begin: Alignment.topLeft, end: Alignment.bottomRight)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  // the person's own photo (the same file as the Users list and My profile), opening the full-screen viewer; initials when there is none or it cannot load
                  StoredImage(fileId: u['avatarFileId'] as String?, name: title, size: 72, round: true),
                  const SizedBox(width: 14),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.2)),
                    if (shop != null) Text('${u['fullName']}', style: const TextStyle(color: InaivoColors.inkMuted)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [RoleBadge(role: role, label: roleLabel(role)), StatusChip.status(u['status'] as String), if (self) const StatusChip('This is you', tone: Tone.info)]),
                  ])),
                ]),
                if (actions.isNotEmpty) Padding(key: const ValueKey('user-actions'), padding: const EdgeInsets.only(top: 14), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
              ])),
            if (!active) InfoBanner(tone: Tone.wait, margin: const EdgeInsets.only(bottom: 14), text: 'This account is ${(u['status'] as String).toLowerCase()}. The person cannot sign in.'),
            ResponsiveGrid(maxColumns: 2, gap: 16, children: cards),
            if (_shownPassword != null) Padding(padding: const EdgeInsets.only(top: 16), child: SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Share this temporary password with ${u['fullName']} securely. It is shown once and they must change it when they sign in.', style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(8)), child: SelectableText(_shownPassword!, style: const TextStyle(fontSize: 18, fontFamily: 'monospace', letterSpacing: .8))),
                OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () async { await Clipboard.setData(ClipboardData(text: _shownPassword!)); if (context.mounted) notify(context, 'Copied.'); }, icon: const Icon(Icons.copy), label: const Text('Copy'))]),
            ]))),
          ]),
        );
      },
    );
  }
}
