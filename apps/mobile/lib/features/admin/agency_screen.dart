import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/bank_search.dart';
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
  static const _keys = ['displayName', 'ownerName', 'legalName', 'gstin', 'phone', 'email', 'addressLine1', 'addressLine2', 'district', 'state', 'postalCode', 'invoicePrefix', 'invoiceFooter', 'upiId', 'upiPayeeName', 'fssaiNumber', 'bankName', 'bankAccountNumber', 'bankIfsc'];
  final _c = {for (final k in _keys) k: TextEditingController()};
  String _country = 'IN';
  bool _tax = true, _filled = false, _busy = false, _logoBusy = false, _dirty = false, _refreshing = false; String? _error; PickedFile? _logo; Map<String, dynamic>? _profile;

  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }

  void _fill(Map<String, dynamic>? p) {
    if (_filled) return;
    _filled = true; _profile = p; _dirty = false;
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
        'legalName': _c['legalName']!.text.trim(), 'displayName': _c['displayName']!.text.trim(), 'ownerName': n('ownerName'), 'gstin': n('gstin')?.toUpperCase(),
        'addressLine1': n('addressLine1'), 'addressLine2': n('addressLine2'), 'district': n('district'), 'state': _c['state']!.text.trim(), 'postalCode': _c['postalCode']!.text.trim(),
        'countryCode': _country, 'phone': _c['phone']!.text.trim(), 'email': _c['email']!.text.trim(), 'invoicePrefix': _c['invoicePrefix']!.text.trim(), 'invoiceFooter': n('invoiceFooter'), 'upiId': n('upiId'), 'upiPayeeName': n('upiPayeeName'), 'fssaiNumber': n('fssaiNumber'),
        'bankName': n('bankName')?.replaceAll(RegExp(r'\s+'), ' '), 'bankAccountNumber': n('bankAccountNumber')?.replaceAll(RegExp(r'[ -]'), ''), 'bankIfsc': n('bankIfsc')?.replaceAll(' ', '').toUpperCase(),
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

  Future<void> _chooseLogo() async {
    final x = await ref.read(imagePickerProvider)();
    if (x == null) return;   // the person cancelled the picker: nothing changes
    final problem = imageProblem(x);
    if (problem != null) { if (mounted) notify(context, problem, error: true); return; }
    if (mounted) setState(() => _logo = x);
  }

  /// Reads the saved profile (and so the saved logo) from the server again and forgets every remembered picture link.
  Future<void> _reload() async {
    ref.read(pictureLinksProvider).forget();
    ref.invalidate(fileUrlProvider);
    ref.invalidate(agencyProvider);
    await ref.read(agencyProvider.future);
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      if (!_dirty) _filled = false;   // unsaved typing is never thrown away by a refresh
      await _reload();
      if (mounted) notify(context, _dirty ? 'Refreshed. Your unsaved changes were kept.' : 'Agency profile refreshed.');
    } catch (e) { if (mounted) notify(context, 'Could not refresh: ${failureText(e)}', error: true); }
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _uploadLogo() async {
    setState(() => _logoBusy = true);
    try {
      final api = ref.read(apiProvider), id = await uploadFile(api, 'agency_logo', _logo!, storage: ref.read(storageDioProvider));
      await api.put('/agency/logo', {'fileId': id});
    } catch (e) {
      // Nothing was changed: the saved logo stays exactly as it was.
      if (mounted) { notify(context, 'The logo was not changed. ${failureText(e)}', error: true); setState(() => _logoBusy = false); }
      return;
    }
    // The new logo is saved. Fetch the profile again before saying so, so the old picture is never shown after a success.
    try { await _reload(); _logo = null; if (mounted) notify(context, 'Agency logo updated.'); }
    catch (e) { if (mounted) { _logo = null; notify(context, 'Logo saved, but the screen could not refresh: ${failureText(e)} Tap Refresh.', error: true); } }
    if (mounted) setState(() => _logoBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final admin = ref.watch(authUserProvider)?.can('agency:write') ?? false, q = ref.watch(agencyProvider);
    final notSet = q.hasError && ApiFailure.from(q.error!).code == 'PROFILE_NOT_CONFIGURED';
    if (q.hasValue) { _profile = q.value; _fill(q.value); }   // the saved profile (and logo) always follows the server, even after the form was filled
    if (notSet) _fill(null);
    // One field, laid out exactly like the web form: the label above (with a red * when mandatory), a 40px box, then the hint or the error.
    Widget f(String k, String label, {String? help, String? hint, TextInputType? type, String? Function(String?)? v, int lines = 1, bool required = false, String? requiredMsg, bool enabled = true, List<TextInputFormatter>? formatters, void Function(String)? onChanged}) => _Lab(label, required,
      Semantics(label: label, textField: true, child: TextFormField(
        key: ValueKey('af:$k'), controller: _c[k], enabled: admin && enabled, keyboardType: type, minLines: lines, maxLines: lines, inputFormatters: formatters, onChanged: onChanged, autovalidateMode: AutovalidateMode.onUserInteraction,
        style: const TextStyle(fontSize: 14.5, color: _ink), decoration: _dec(help: help, hint: hint, area: lines > 1), validator: v ?? (required ? (x) => Rules.required(x, requiredMsg ?? 'Enter the ${label.toLowerCase()}') : null))));
    final detail = (ref.watch(capabilitiesProvider).valueOrNull?.agencyAddressDetail ?? false) || (q.valueOrNull?.containsKey('district') ?? false);
    final india = _country == 'IN';
    final display = _c['displayName']!.text.isEmpty ? (_profile?['displayName'] as String? ?? 'Agency') : _c['displayName']!.text;
    final w = MediaQuery.sizeOf(context).width;
    return PageScaffold(
      title: 'Agency profile', actions: [TextButton.icon(onPressed: (_refreshing || _logoBusy || q.isLoading) ? null : _refresh, icon: _refreshing ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 18), label: Text(_refreshing ? 'Refreshing…' : 'Refresh'))], subtitle: "Your agency's identity on invoices and in the app. Anything you have not supplied yet stays empty; nothing is filled in for you.",
      child: q.isLoading ? LoadingPanel(label: 'Loading agency profile', onRetry: () => ref.invalidate(agencyProvider)) : (q.hasError && !notSet) ? ErrorPanel(q.error!, onRetry: () => ref.invalidate(agencyProvider)) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!admin) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.slateTint, borderRadius: BorderRadius.circular(8)), child: const Text('Only an administrator can change the agency profile.')),
        if (!admin && '${_profile?['addressBlock'] ?? ''}'.isNotEmpty) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, border: Border.all(color: _line), borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Address', style: TextStyle(color: _muted, fontSize: 12.5)), const SizedBox(height: 2), Text('${_profile!['addressBlock']}', style: const TextStyle(color: _ink, fontSize: 14.5))])),
        if (notSet) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(8)), child: const Text('The agency profile has not been set up yet. Enter the agency name to begin.')),
        Builder(builder: (context) {
          final logoCard = _Card(children: [
            const _CardHead('Agency logo', 'Shown in the header. Not the INAIVO app logo.'),
            Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(width: 112, height: 112, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Colors.white, border: Border.all(color: _line), borderRadius: BorderRadius.circular(12)), child: StoredImage(fileId: _profile?['logoFileId'] as String?, name: display, size: 112)),
                const SizedBox(width: 16), Expanded(child: Text(_profile?['logoFileId'] != null ? 'This is the logo shown to your team.' : 'No logo uploaded yet. Initials are shown instead.', style: const TextStyle(color: _muted, fontSize: 12.5))),
              ]),
              if (admin) ...[
                const SizedBox(height: 16),
                CustomPaint(painter: _Dashed(radius: 12), child: Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: _surface2, borderRadius: BorderRadius.circular(12)), child: Row(children: [
                  Container(width: 112, height: 112, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: const Color(0xFFEAF4E8), borderRadius: BorderRadius.circular(12)),
                    child: _logo != null ? Image.memory(_logo!.bytes, fit: BoxFit.cover) : const Icon(Icons.image_outlined, size: 36, color: InaivoColors.forest)),
                  const SizedBox(width: 16),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_logo != null ? _logo!.name : 'No image yet', style: const TextStyle(fontWeight: FontWeight.w600, color: _ink)),
                    const SizedBox(height: 4), const Text('PNG, JPEG or WebP, up to 2 MB. A square image on a plain background works best.', style: TextStyle(color: _muted, fontSize: 12.5)),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)), onPressed: _logoBusy ? null : _chooseLogo, icon: const Icon(Icons.upload_outlined, size: 18), label: Text(_logo == null ? 'Choose image' : 'Choose another')),
                    if (_logo != null) TextButton(onPressed: _logoBusy ? null : () => setState(() => _logo = null), child: const Text('Cancel selection')),
                  ])),
                ]))),
                const SizedBox(height: 16),
                FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: (_logo == null || _profile == null || _logoBusy) ? null : _uploadLogo, icon: const Icon(Icons.upload, size: 18), label: Text(_logoBusy ? 'Uploading…' : 'Upload and use this logo')),
                if (_profile == null) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Save the profile first, then upload the logo.', style: TextStyle(color: _muted, fontSize: 12.5))),
              ],
            ])),
          ]);
          final form = Form(key: _form, onChanged: () { if (!_dirty) setState(() => _dirty = true); }, child: _Card(children: [
            _Section('Business', _Grid([
              (f('displayName', 'Agency name', required: true, onChanged: (_) => setState(() {})), false), (f('ownerName', 'Proprietor name', required: true), false),
              (f('legalName', 'Legal name', help: 'As registered. Optional; leave empty until confirmed.'), false),
              (f('gstin', 'GSTIN / GST number', hint: 'Enter GSTIN', help: '15 characters.', required: true, formatters: [UpperCaseFormatter(), LengthLimitingTextInputFormatter(15)], v: Rules.gstin), false),
              (f('fssaiNumber', 'FSSAI License / Registration Number', hint: '14 digits', type: TextInputType.number, help: 'Optional. 14 digits, numbers only. Printed on invoices and documents when set.', formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(14)], v: Rules.optionalFssai), false),
            ])),
            _Section('Contact', _Grid([
              (f('phone', 'Phone number', type: TextInputType.phone, help: 'Exactly 10 digits.', required: true, formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)], v: Rules.phone), false),
              (f('email', 'Email address', type: TextInputType.emailAddress, required: true, v: Rules.email), false),
            ])),
            _Section('Address', _Grid([
              (f('addressLine1', 'Address line 1', required: true, requiredMsg: 'Enter address line 1'), true), (f('addressLine2', 'Address line 2', help: 'Optional.'), true),
              (f('district', 'District', enabled: detail, required: true), false),
              (f('state', 'State', required: true), false),
              (f('postalCode', 'PIN code', type: TextInputType.number, help: india ? 'Exactly 6 digits.' : null, formatters: india ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null, required: true, v: india ? Rules.pin : null), false),
              (_Lab('Country', true, TextFormField(key: ValueKey('af:country|$_country'), initialValue: _country, enabled: false, style: const TextStyle(fontSize: 14.5, color: _muted), decoration: _dec(help: 'India'))), false),
            ])),
            _Section('Bank details', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Optional. Printed under the signature on every invoice when set. Copy them from a cheque or the passbook; nothing is filled in for you, and only an administrator can change them.', style: TextStyle(fontSize: 12.5, color: _muted))),
              _Grid([
                (_BankNameField(controller: _c['bankName']!, enabled: admin, decoration: _dec(help: 'Choose from the list or type your own.', hint: 'Search or type a bank name'), onChanged: () => setState(() => _dirty = true)), false),
                (f('bankAccountNumber', 'Account number', type: TextInputType.number, help: '6 to 24 digits.', formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 -]')), LengthLimitingTextInputFormatter(29)], v: (x) { final t = (x ?? '').replaceAll(RegExp(r'[ -]'), ''); return t.isEmpty || RegExp(r'^[0-9]{6,24}$').hasMatch(t) ? null : 'The account number must be 6 to 24 digits'; }, onChanged: (_) => setState(() {})), false),
                (f('bankIfsc', 'IFSC code', hint: 'e.g. ABCD0123456', help: ifscBankHint(_c['bankName']!.text, _c['bankIfsc']!.text) ?? '11 characters: 4 letters, 0, then 6 letters or digits.', formatters: [UpperCaseFormatter(), LengthLimitingTextInputFormatter(11)], v: (x) { final t = (x ?? '').replaceAll(' ', '').toUpperCase(); return t.isEmpty || RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(t) ? null : 'The IFSC must be 11 characters: 4 letters, the digit 0, then 6 letters or digits'; }, onChanged: (_) => setState(() {})), false),
              ]),
              if (ifscBankHint(_c['bankName']!.text, _c['bankIfsc']!.text) != null) Container(key: const ValueKey('bank-hint'), margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFFFF7E0), border: Border.all(color: const Color(0xFFECD9A0)), borderRadius: BorderRadius.circular(8)),
                child: Text(ifscBankHint(_c['bankName']!.text, _c['bankIfsc']!.text)!, style: const TextStyle(fontSize: 13, color: Color(0xFF5E4A0F)))),
            ])),
            _Section('Invoice settings', Padding(padding: const EdgeInsets.only(top: 0), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _InvBlock(key: const ValueKey('inv-prefix'), child: f('invoicePrefix', 'Invoice number prefix', required: true, help: '1 to 10 letters, digits, - or /. Changes only the invoices you create from now on.', formatters: [UpperCaseFormatter(), LengthLimitingTextInputFormatter(10)], onChanged: (_) => setState(() {}), v: Rules.invoicePrefix)),
              _InvoicePreview(prefix: _c['invoicePrefix']!.text),
              _InvBlock(key: const ValueKey('inv-currency'), child: _Lab('Currency', false, TextFormField(key: const ValueKey('af:currency'), initialValue: '${_profile?['currencyCode'] ?? 'INR'}', enabled: false, style: const TextStyle(fontSize: 14.5, color: _muted), decoration: _dec(help: 'Indian rupee (₹)')))),
              _InvBlock(child: f('invoiceFooter', 'Invoice footer', help: 'Optional. Printed at the bottom of every invoice, e.g. payment terms.', lines: 3)),
              _InvBlock(key: const ValueKey('inv-upi'), child: f('upiId', 'UPI ID', hint: 'name@bank', help: 'Optional. When set, invoices print a UPI QR code. Leave empty to print none.', formatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))], v: Rules.optionalUpi)),
              _InvBlock(key: const ValueKey('inv-upi-payee'), child: f('upiPayeeName', 'UPI payee name', hint: 'Name shown in the UPI app', help: 'Optional. The name a customer\'s UPI app shows when they scan the invoice QR code. If empty, the agency name is used.', v: Rules.optionalPayee)),
              _InvBlock(key: const ValueKey('inv-tax'), child: InkWell(onTap: admin ? () => setState(() { _tax = !_tax; _dirty = true; }) : null, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 24, height: 24, child: Checkbox(value: _tax, onChanged: admin ? (v) => setState(() { _tax = v ?? true; _dirty = true; }) : null, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap, visualDensity: VisualDensity.compact)),
                const SizedBox(width: 10),
                const Expanded(child: Text.rich(TextSpan(text: 'Apply tax on invoices ', style: TextStyle(fontSize: 14.5, color: _ink), children: [TextSpan(text: '(tax is only calculated for products with a verified HSN and rate; none is assumed)', style: TextStyle(color: _muted, fontSize: 12.5))]))),
              ]))),
            ])))),
            if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 14), child: Text(_error!, style: const TextStyle(color: _danger))),
            if (admin) Container(
              width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16), alignment: Alignment.centerRight,
              decoration: const BoxDecoration(color: _surface2, border: Border(top: BorderSide(color: _line)), borderRadius: BorderRadius.vertical(bottom: Radius.circular(13))),
              child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 18)), onPressed: (_busy || (!_dirty && !notSet)) ? null : _save, child: Text(_busy ? 'Saving…' : 'Save profile'))),
          ]));
          if (w > 1180) return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 2, child: form), const SizedBox(width: 20), Expanded(flex: 1, child: logoCard)]);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [form, const SizedBox(height: 20), logoCard]);
        }),
      ]),
    );
  }
}

// ---- the look of the web form (apps/web styles.css: .x-card, .x-form-section, .x-field, .x-input, .x-inv-block, .x-invoice-preview) ----------------
const _ink = Color(0xFF17231C), _ink2 = Color(0xFF3A4A40), _muted = Color(0xFF6A776E), _line = Color(0xFFE4E1D6), _line2 = Color(0xFFD3D0C3), _surface2 = Color(0xFFFAF9F5), _danger = Color(0xFFB4412B), _forestDark = Color(0xFF0F3D1F);

InputDecoration _dec({String? help, String? hint, bool area = false, bool dropdown = false}) {
  OutlineInputBorder b(Color c, [double wd = 1]) => OutlineInputBorder(gapPadding: 0, borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c, width: wd));
  const pad = SizedBox(width: 12);   // the box's inner padding is drawn as a prefix/suffix so the hint and error text can sit flush left, as on the web
  return InputDecoration(
    hintText: hint, helperText: help, helperMaxLines: 3, helperStyle: const TextStyle(fontSize: 12.5, color: _muted), errorStyle: const TextStyle(fontSize: 12.5, color: _danger), errorMaxLines: 3,
    isDense: true, filled: true, fillColor: Colors.white, contentPadding: EdgeInsets.only(top: area ? 10 : 11, bottom: area ? 10 : 11, right: dropdown ? 12 : 0), prefixIcon: pad, suffixIcon: dropdown ? null : pad, prefixIconConstraints: const BoxConstraints(minWidth: 12, minHeight: 0), suffixIconConstraints: const BoxConstraints(minWidth: 12, minHeight: 0),
    border: b(_line2), enabledBorder: b(_line2), focusedBorder: b(InaivoColors.forest, 1.6), errorBorder: b(_danger), focusedErrorBorder: b(_danger, 1.6), disabledBorder: b(_line2),
  );
}

class _Lab extends StatelessWidget {
  final String label; final bool required; final Widget child;
  const _Lab(this.label, this.required, this.child);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text.rich(TextSpan(text: label, children: [if (required) const TextSpan(text: '*', style: TextStyle(color: _danger))]), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _ink2)),
    const SizedBox(height: 6), child,
  ]);
}

class _Card extends StatelessWidget {
  final List<Widget> children;
  const _Card({required this.children});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, decoration: BoxDecoration(color: Colors.white, border: Border.all(color: _line), borderRadius: BorderRadius.circular(14), boxShadow: const [BoxShadow(color: Color(0x0D142018), blurRadius: 2, offset: Offset(0, 1))]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children));
}

class _CardHead extends StatelessWidget {
  final String title, sub;
  const _CardHead(this.title, this.sub);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16), decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: _ink)), const SizedBox(height: 2), Text(sub, style: const TextStyle(fontSize: 12.5, color: _muted))]));
}

class _Section extends StatelessWidget {
  final String title; final Widget child;
  const _Section(this.title, this.child);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20), decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _ink)), const SizedBox(height: 14), child]));
}

/// Two columns above 760px wide, one below, with 16px between rows and 18px between columns; an item marked full spans the row (as .x-form-grid / .full).
class _Grid extends StatelessWidget {
  final List<(Widget, bool)> items;
  const _Grid(this.items);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final cols = MediaQuery.sizeOf(context).width <= 760 ? 1 : 2, gap = 18.0, cw = (c.maxWidth - gap * (cols - 1)) / cols;
    return Wrap(spacing: gap, runSpacing: 16, children: [for (final (w, full) in items) SizedBox(width: full ? c.maxWidth : cw, child: w)]);
  });
}

/// One setting per block, stacked full width (as .x-inv-block), so the example number always sits directly under the prefix at every screen width.
class _InvBlock extends StatelessWidget {
  final Widget child;
  const _InvBlock({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, border: Border.all(color: _line), borderRadius: BorderRadius.circular(10)), child: child);
}

/// A live example of how invoice numbers will look. It follows the prefix field as it is typed and is never an issued invoice number.
class _InvoicePreview extends StatelessWidget {
  final String prefix;
  const _InvoicePreview({required this.prefix});
  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Dashed(bottomGap: 12), child: Container(
      key: const ValueKey('invoice-preview'), width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: _surface2, borderRadius: BorderRadius.circular(10)),
      child: Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('Example invoice number (not an issued invoice)', style: TextStyle(color: _muted, fontSize: 12.5)),
        Text(Rules.invoiceExample(prefix), key: const ValueKey('invoice-preview-value'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: _forestDark, letterSpacing: .8)),
      ])));
}

class _Dashed extends CustomPainter {
  final double radius, bottomGap;
  _Dashed({this.radius = 10, this.bottomGap = 0});
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width, size.height - bottomGap), Radius.circular(radius));
    final p = Paint()..color = _line2..style = PaintingStyle.stroke..strokeWidth = 1;
    for (final m in (Path()..addRRect(r)).computeMetrics()) { for (var d = 0.0; d < m.length; d += 7) { canvas.drawPath(m.extractPath(d, d + 4), p); } }
  }
  @override bool shouldRepaint(covariant CustomPainter old) => false;
}


/// Searchable bank-name field: type to filter the bank directory and tap a suggestion, or keep any custom name. The value is always plain text in [controller].
class _BankNameField extends StatefulWidget {
  final TextEditingController controller; final bool enabled; final InputDecoration decoration; final VoidCallback onChanged;
  const _BankNameField({required this.controller, required this.enabled, required this.decoration, required this.onChanged});
  @override State<_BankNameField> createState() => _BankNameFieldState();
}

class _BankNameFieldState extends State<_BankNameField> {
  final _focus = FocusNode();
  @override void dispose() { _focus.dispose(); super.dispose(); }
  TextEditingController get controller => widget.controller;
  bool get enabled => widget.enabled;
  InputDecoration get decoration => widget.decoration;
  VoidCallback get onChanged => widget.onChanged;
  @override
  Widget build(BuildContext context) => _Lab('Bank name', false, RawAutocomplete<String>(
    textEditingController: controller, focusNode: _focus,
    optionsBuilder: (v) { final names = searchBanks(v.text).map((b) => b.name).toList(); return enabled ? names : const <String>[]; },
    onSelected: (_) => onChanged(),
    fieldViewBuilder: (context, c, focus, submit) => Semantics(label: 'Bank name', textField: true, child: TextFormField(
      key: const ValueKey('af:bankName'), controller: c, focusNode: focus, enabled: enabled, onChanged: (_) => onChanged(), onFieldSubmitted: (_) => submit(),
      style: const TextStyle(fontSize: 14.5, color: _ink), decoration: decoration)),
    optionsViewBuilder: (context, onSelected, options) => Align(alignment: Alignment.topLeft, child: Material(elevation: 4, borderRadius: BorderRadius.circular(10), child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420), child: ListView(padding: EdgeInsets.zero, shrinkWrap: true, children: [for (final o in options)
        InkWell(onTap: () => onSelected(o), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13), child: Row(children: [Expanded(child: Text(o, style: const TextStyle(fontSize: 14.5))), Text(findBank(o)?.ifscPrefix ?? '', style: const TextStyle(fontSize: 11, color: _muted))])))])))),
  ));
}
