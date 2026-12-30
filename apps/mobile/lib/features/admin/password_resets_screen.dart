import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hero.dart';
import '../../widgets/kit.dart';

/// Pending-request count for the menu badge and the dashboard notice (administrators only; refreshed by the screens that watch it).
final passwordResetCountProvider = FutureProvider.autoDispose<int>((ref) async => ((await ref.watch(apiProvider).map('/password-reset-requests/count'))['pending'] as num?)?.toInt() ?? 0);
final passwordResetsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, status) => ref.watch(apiProvider).list('/password-reset-requests', query: {'status': status}));

const _roles = {'ADMIN': 'Admin', 'OFFICE_STAFF': 'Office staff', 'SALESMAN': 'Salesman', 'CUSTOMER': 'Customer'};
const _filters = [('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), ('COMPLETED', 'Completed')];

/// Administrators only. Approving issues a one-time code that is shown ONCE; it is never a password, and approving changes nothing by itself.
class PasswordResetsScreen extends ConsumerStatefulWidget {
  const PasswordResetsScreen({super.key});
  @override ConsumerState<PasswordResetsScreen> createState() => _PasswordResetsScreenState();
}

class _PasswordResetsScreenState extends ConsumerState<PasswordResetsScreen> {
  String _status = 'PENDING';
  String? _busyId;

  void _refresh() { ref.invalidate(passwordResetsProvider); ref.invalidate(passwordResetCountProvider); }

  Future<String?> _notes(String title, String body, String confirm, {bool danger = false}) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(body), const SizedBox(height: 14),
        TextField(controller: c, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'Admin notes (optional)', helperText: 'For example how you verified the person. Do not write a password here.')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44), backgroundColor: danger ? InaivoColors.brick : InaivoColors.forest), onPressed: () => Navigator.pop(d, true), child: Text(confirm))],
    ));
    final text = c.text.trim(); c.dispose();
    return ok == true ? text : null;
  }

  Future<void> _approve(Map<String, dynamic> r) async {
    final name = r['fullName'];
    final notes = await _notes('Approve password reset', 'Approve the request from $name (${_roles[r['role']] ?? r['role']}, ${r['phone']})? A one-time code valid for 30 minutes will be shown once. Give it to this person only after you have confirmed who they are. Their password is not changed until they use the code.', 'Approve and issue code');
    if (notes == null || !mounted) return;
    setState(() => _busyId = r['id']);
    try {
      final d = await ref.read(apiProvider).post('/password-reset-requests/${r['id']}/approve', {'adminNotes': notes.isEmpty ? null : notes}) as Map<String, dynamic>;
      _refresh();
      if (mounted) {
        await showDialog<void>(context: context, builder: (c) => AlertDialog(
        title: const Text('Reset code'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('This code is shown only once. It cannot be shown again; if it is lost, issue a new one.', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Text('Give it to $name. It works once and expires in ${d['validMinutes']} minutes. They enter it under Request Password Reset, then "I have a reset code", and choose their own new password.'),
          const SizedBox(height: 16),
          Center(child: SelectableText('${d['code']}', key: const Key('reset-code'), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: 4, fontFamily: 'monospace'))),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
        ));
      }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _busyId = null);
  }

  Future<void> _reject(Map<String, dynamic> r) async {
    final notes = await _notes('Reject password reset', 'Reject the request from ${r['fullName']} (${r['phone']})? Any code already issued stops working. They can submit a new request.', 'Reject request', danger: true);
    if (notes == null || !mounted) return;
    setState(() => _busyId = r['id']);
    try {
      await ref.read(apiProvider).post('/password-reset-requests/${r['id']}/reject', {'adminNotes': notes.isEmpty ? null : notes});
      _refresh();
      if (mounted) notify(context, 'Request from ${r['fullName']} rejected');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _busyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    if (!me.can('user:reset-password')) return const PageScaffold(title: 'Password Reset Requests', child: EmptyState(title: 'Not available', body: 'Password reset requests are for administrators.', icon: Icons.lock_outline));
    final q = ref.watch(passwordResetsProvider(_status));
    return PageScaffold(
      title: 'Password Reset Requests',
      header: HeroBand(title: 'Password Reset Requests', icon: Icons.lock_reset, tone: HeroTone.blue,
        subtitle: 'People who could not sign in. Confirm who they are (for example, call them back on the registered number) before you approve. Approving does not change their password.',
        actions: [FilledButton.icon(style: heroButton(context, HeroTone.blue), onPressed: _refresh, icon: const Icon(Icons.refresh, size: 18), label: const Text('Refresh'))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilterPills<String>(options: _filters, value: _status, tone: HeroTone.blue, onChanged: (v) => setState(() => _status = v)),
        const SizedBox(height: 14),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: _refresh, builder: (rows) {
          if (rows.isEmpty) return CalmEmpty(title: _status == 'PENDING' ? 'No pending requests' : 'Nothing here', body: _status == 'PENDING' ? 'You are all caught up.' : 'No requests with this status.', icon: Icons.verified_user_outlined, tone: HeroTone.blue);
          return Column(children: [for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 12), child: AccentCard(accent: HeroTone.blue.bright, child: _row(r)))]);
        }),
      ]),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final status = r['status'] as String, active = status == 'PENDING' || status == 'APPROVED', busy = _busyId == r['id'];
    final contact = [if (r['requestedPhone'] != null) r['requestedPhone'], if (r['requestedEmail'] != null) r['requestedEmail']].join(' / ');
    return SizedBox(
      width: double.infinity,
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 10, spacing: 12, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${r['fullName']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text('${_roles[r['role']] ?? r['role']} · ${r['phone']}${r['email'] != null ? ' · ${r['email']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          Text('Requested with: $contact', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          Text('Requested: ${dateText(r['requestedAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          Padding(padding: const EdgeInsets.only(top: 6), child: StatusChip.status(status)),
          if (status == 'APPROVED') Text(r['codeActive'] == true ? 'A code has been issued and is still valid.' : 'The code has expired: issue a new one.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          if (r['reviewedByName'] != null && status != 'PENDING') Text('by ${r['reviewedByName']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          if (r['adminNotes'] != null) Text('Note: ${r['adminNotes']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
        ])),
        if (active) Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), foregroundColor: InaivoColors.brick), onPressed: busy ? null : () => _reject(r), child: const Text('Reject')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: busy ? null : () => _approve(r), child: Text(busy ? 'Working…' : status == 'APPROVED' ? 'Issue new code' : 'Approve')),
        ]),
      ]),
    );
  }
}
