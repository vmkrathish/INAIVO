import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/capabilities.dart';
import '../../data/saved_check.dart';
import '../../data/validators.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../shell/app_shell.dart' show agencyProvider;
import '../users/user_form_screen.dart' show UpperCaseFormatter;

/// The agency's own identity (name, address, invoice settings) and its logo. GET/PUT /agency/profile, PUT /agency/logo.
/// The logo here is the SRS Agency logo shown in the header. It is not the INAIVO application logo, which is part of the app itself.
class AgencyScreen extends ConsumerStatefulWidget {
  const AgencyScreen({super.key});
  @override ConsumerState<AgencyScreen> createState() => _AgencyScreenState();
}

class _AgencyScreenState extends ConsumerState<AgencyScreen> {
  final _form = GlobalKey<FormState>();
  static const _keys = ['displayName', 'ownerName', 'legalName', 'gstin', 'phone', 'email', 'addressLine1', 'addressLine2', 'district', 'state', 'postalCode', 'invoicePrefix', 'invoiceFooter'];
  final _c = {for (final k in _keys) k: TextEditingController()};
  String _country = 'IN';
  bool _tax = true, _filled = false, _busy = false, _logoBusy = false; String? _error; PickedFile? _logo; Map<String, dynamic>? _profile;

  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }

  void _fill(Map<String, dynamic>? p) {
    if (_filled) return;
    _filled = true; _profile = p;
    if (p == null) { _c['invoicePrefix']!.text = 'INV'; return; }
    for (final k in _keys) { _c[k]!.text = '${p[k] ?? ''}'; }
    _tax = p['taxEnabled'] != false;
    _country = (p['countryCode'] as String?)?.isNotEmpty == true ? p['countryCode'] as String : 'IN';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    String? n(String k) { final v = _c[k]!.text.trim(); return v.isEmpty ? null : v; }
    try {
      final sent = <String, dynamic>{
        'legalName': _c['legalName']!.text.trim().isEmpty ? _c['displayName']!.text.trim() : _c['legalName']!.text.trim(), 'displayName': _c['displayName']!.text.trim(), 'ownerName': n('ownerName'), 'gstin': n('gstin')?.toUpperCase(),
        'addressLine1': n('addressLine1'), 'addressLine2': n('addressLine2'), 'district': n('district'), 'state': _c['state']!.text.trim(), 'postalCode': _c['postalCode']!.text.trim(),
        'countryCode': _country, 'phone': _c['phone']!.text.trim(), 'email': _c['email']!.text.trim(), 'invoicePrefix': _c['invoicePrefix']!.text.trim(), 'invoiceFooter': n('invoiceFooter'),
        'timezone': _profile?['timezone'] ?? 'Asia/Kolkata', 'currencyCode': _profile?['currencyCode'] ?? 'INR', 'taxEnabled': _tax,
      };
      final saved = await ref.read(apiProvider).put('/agency/profile', sent);
      final missing = notStored(sent, Map<String, dynamic>.from(saved as Map));
      if (missing.isNotEmpty) { if (mounted) setState(() { _error = notStoredMessage(missing); _busy = false; }); return; }   // never say "saved" for something the server did not keep
      ref.invalidate(agencyProvider); _filled = false;
      if (mounted) notify(context, 'Agency profile saved.');
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _uploadLogo() async {
    setState(() => _logoBusy = true);
    try {
      final api = ref.read(apiProvider), id = await uploadFile(api, 'agency_logo', _logo!);
      await api.put('/agency/logo', {'fileId': id});
      ref.invalidate(agencyProvider); _filled = false; _logo = null;
      if (mounted) notify(context, 'Agency logo updated.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _logoBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final admin = ref.watch(authUserProvider)?.can('agency:write') ?? false, q = ref.watch(agencyProvider);
    final notSet = q.hasError && ApiFailure.from(q.error!).code == 'PROFILE_NOT_CONFIGURED';
    if (q.hasValue) _fill(q.value);
    if (notSet) _fill(null);
    Widget f(String k, String label, {String? help, String? hint, TextInputType? type, String? Function(String?)? v, int lines = 1, bool required = false, bool enabled = true, List<TextInputFormatter>? formatters, void Function(String)? onChanged}) => TextFormField(
      controller: _c[k], enabled: admin && enabled, keyboardType: type, maxLines: lines, inputFormatters: formatters, onChanged: onChanged, autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: deco(required ? '$label *' : label, hint: hint, help: help), validator: v ?? (required ? (x) => Rules.required(x, 'Enter the ${label.toLowerCase()}') : null));
    final detail = ref.watch(capabilitiesProvider).valueOrNull?.agencyAddressDetail ?? false;
    final india = _country == 'IN';
    final display = _c['displayName']!.text.isEmpty ? (_profile?['displayName'] as String? ?? 'Agency') : _c['displayName']!.text;
    return PageScaffold(
      title: 'Agency profile', subtitle: "Your agency's identity on invoices and in the app. Anything you have not supplied yet stays empty; nothing is filled in for you.",
      child: q.isLoading ? LoadingPanel(label: 'Loading agency profile', onRetry: () => ref.invalidate(agencyProvider)) : (q.hasError && !notSet) ? ErrorPanel(q.error!, onRetry: () => ref.invalidate(agencyProvider)) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!admin) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.slateTint, borderRadius: BorderRadius.circular(8)), child: const Text('Only an administrator can change the agency profile.')),
        if (notSet) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(8)), child: const Text('The agency profile has not been set up yet. Enter the agency name to begin.')),
        LayoutBuilder(builder: (context, c) {
          final logoCard = SectionCard(title: 'Agency logo', subtitle: 'Shown in the header. Not the INAIVO app logo.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (_logo != null) ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_logo!.bytes, width: 72, height: 72, fit: BoxFit.cover)) else StoredImage(fileId: _profile?['logoFileId'] as String?, name: display, size: 72),
              const SizedBox(width: 14), Expanded(child: Text(_logo != null ? _logo!.name : (_profile?['logoFileId'] != null ? 'This is the logo shown to your team.' : 'No logo uploaded yet. Initials are shown instead.'), style: const TextStyle(color: InaivoColors.inkMuted))),
            ]),
            if (admin) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _logoBusy ? null : () async { final x = await pickImage(); if (x != null) setState(() => _logo = x); }, icon: const Icon(Icons.image_outlined), label: const Text('Choose image')),
                FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: (_logo == null || _profile == null || _logoBusy) ? null : _uploadLogo, icon: const Icon(Icons.upload), label: Text(_logoBusy ? 'Uploading…' : 'Upload and use this logo')),
              ]),
              const SizedBox(height: 8), Text(_profile == null ? 'Save the profile first, then upload the logo.' : 'PNG, JPEG or WebP, up to 2 MB. A square image on a plain background works best.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ],
          ]));
          final form = Form(key: _form, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionCard(title: 'Business', child: ResponsiveGrid(maxColumns: 2, gap: 14, children: [
              f('displayName', 'Agency name', required: true, onChanged: (_) => setState(() {})), f('ownerName', 'Proprietor name', help: 'Optional.'), f('legalName', 'Legal name', help: 'As registered. Leave empty until confirmed.'),
              f('gstin', 'GSTIN', hint: 'Enter GSTIN', help: 'Optional.', formatters: [UpperCaseFormatter(), LengthLimitingTextInputFormatter(15)], v: Rules.optionalGstin),
            ])),
            const SizedBox(height: 14),
            SectionCard(title: 'Contact', child: ResponsiveGrid(maxColumns: 2, gap: 14, children: [
              f('phone', 'Phone', type: TextInputType.phone, help: 'Optional. 10 digits.', formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)], v: Rules.optionalPhone),
              f('email', 'Email', type: TextInputType.emailAddress, help: 'Optional.', v: Rules.optionalEmail),
            ])),
            const SizedBox(height: 14),
            SectionCard(title: 'Address', child: ResponsiveGrid(maxColumns: 2, gap: 14, children: [
              f('addressLine1', 'Address line 1'), f('addressLine2', 'Address line 2'),
              f('district', 'District', enabled: detail, help: 'Optional.'),
              f('state', 'State'),
              f('postalCode', 'PIN code', type: TextInputType.number, help: india ? '6 digits.' : null, formatters: india ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null, v: india ? Rules.optionalPin : null),
              DropdownButtonFormField<String>(key: ValueKey('country|$_country'), initialValue: _country, isExpanded: true, decoration: deco('Country'),
                items: [const DropdownMenuItem(value: 'IN', child: Text('India')), if (_country != 'IN') DropdownMenuItem(value: _country, child: Text(_country))],
                onChanged: admin ? (v) => setState(() => _country = v ?? 'IN') : null),
            ])),
            const SizedBox(height: 14),
            SectionCard(title: 'Invoice settings', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _InvBlock(key: const ValueKey('inv-prefix'), child: f('invoicePrefix', 'Invoice number prefix *', help: 'Up to 10 letters, digits, / or -.', formatters: [UpperCaseFormatter(), LengthLimitingTextInputFormatter(10)], onChanged: (_) => setState(() {}), v: Rules.invoicePrefix)),
              _InvoicePreview(prefix: _c['invoicePrefix']!.text),
              _InvBlock(key: const ValueKey('inv-currency'), child: InputDecorator(decoration: deco('Currency', help: 'Indian rupee (₹)'), child: Text('${_profile?['currencyCode'] ?? 'INR'}'))),
              _InvBlock(child: f('invoiceFooter', 'Invoice footer', help: 'Printed at the bottom of every invoice, e.g. payment terms.', lines: 3)),
              _InvBlock(key: const ValueKey('inv-tax'), child: InkWell(onTap: admin ? () => setState(() => _tax = !_tax) : null, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Checkbox(value: _tax, onChanged: admin ? (v) => setState(() => _tax = v ?? true) : null),
                const SizedBox(width: 6),
                const Expanded(child: Padding(padding: EdgeInsets.only(top: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Apply tax on invoices', style: TextStyle(fontWeight: FontWeight.w600)),
                  SizedBox(height: 2), Text('Tax is only calculated for products with a verified HSN and rate; none is assumed.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
                ]))),
              ]))),
            ])),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
            if (admin) Padding(padding: const EdgeInsets.only(top: 16), child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(150, 48)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save profile'))),
          ]));
          if (c.maxWidth >= 980) return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 3, child: form), const SizedBox(width: 16), SizedBox(width: 340, child: logoCard)]);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [logoCard, const SizedBox(height: 14), form]);
        }),
      ]),
    );
  }
}

/// A live example of how invoice numbers will look. It follows the prefix field as it is typed and is never an issued invoice number.
/// One setting per block, stacked full width, so the example number always sits directly under the prefix at every screen width.
class _InvBlock extends StatelessWidget {
  final Widget child;
  const _InvBlock({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)), child: child);
}

class _InvoicePreview extends StatelessWidget {
  final String prefix;
  const _InvoicePreview({required this.prefix});
  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('invoice-preview'), width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Example invoice number (not an issued invoice)', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
      const SizedBox(height: 2),
      Text(Rules.invoiceExample(prefix), key: const ValueKey('invoice-preview-value'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: InaivoColors.forest, letterSpacing: .5)),
      const SizedBox(height: 2),
      const Text('Changing the prefix affects new invoices only. Numbers already issued and the running sequence are not changed.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
    ]),
  );
}
