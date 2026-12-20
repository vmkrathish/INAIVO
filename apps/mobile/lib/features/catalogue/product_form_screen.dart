import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';
import 'product_kit.dart';
import '../dashboard/dash_kit.dart' show DashTone;

final _hsnRe = RegExp(r'^(\d{4}|\d{6}|\d{8})$');
/// HSN code typed by hand: optional, digits only, 4, 6 or 8 long.
String? validateHsn(String? v) => (v == null || v.trim().isEmpty || _hsnRe.hasMatch(v.trim())) ? null : 'HSN code must be 4, 6 or 8 digits (numbers only)';

/// Add or edit a product. The requests are the ones the web form sends: POST /products, then PATCH (changed fields only), PUT packaging and PUT image.
class ProductFormScreen extends ConsumerStatefulWidget {
  final String? id;
  const ProductFormScreen({super.key, this.id});
  @override ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

/// Shown when part of an edit went to an administrator. Exactly the web text.
const kPendingApprovalMessage = 'Your product changes have been submitted for Admin approval. The existing approved product information will remain active until the changes are approved.';

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController(), _name = TextEditingController(), _desc = TextEditingController(), _barcode = TextEditingController(),
    _ppc = TextEditingController(), _half = TextEditingController(), _quarter = TextEditingController(), _mrp = TextEditingController(), _retail = TextEditingController(), _hsn = TextEditingController();
  String? _brand;   // the category is never chosen: it follows the brand (see _categoryId)
  bool _submitting = false;   // set synchronously, so two quick taps can never start two saves
  bool _approveNow = false, _busy = false, _loaded = false, _pendingSubmitted = false; String? _error; PickedFile? _image;
  Map<String, dynamic>? _orig;

  @override void dispose() { for (final c in [_code, _name, _desc, _barcode, _ppc, _half, _quarter, _mrp, _retail, _hsn]) { c.dispose(); } super.dispose(); }

  @override void didUpdateWidget(ProductFormScreen old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {   // the same screen reused for another product (or for "new"): nothing of the previous one may stay
      for (final c in [_code, _name, _desc, _barcode, _ppc, _half, _quarter, _mrp, _retail, _hsn]) { c.clear(); }
      _loaded = false; _orig = null; _brand = null; _image = null; _error = null; _approveNow = false; _pendingSubmitted = false;
    }
  }

  void _fill(Map<String, dynamic> p) {
    if (_loaded) return;
    _loaded = true; _orig = p;
    _code.text = '${p['productCode']}'; _name.text = '${p['name']}'; _desc.text = '${p['description'] ?? ''}'; _barcode.text = '${p['barcode'] ?? ''}';
    final pk = (p['packaging'] as Map?)?.cast<String, dynamic>() ?? const {};
    _ppc.text = '${pk['piecesPerCase'] ?? ''}'; _half.text = '${pk['halfCasePieces'] ?? ''}'; _quarter.text = '${pk['quarterCasePieces'] ?? ''}';
    final pend = (p['pendingPrice'] as Map?)?.cast<String, dynamic>();   // an administrator edits the pending version when there is one
    _mrp.text = '${pend?['pieceMrp'] ?? p['pieceMrp'] ?? ''}';
    _retail.text = '${(pend != null ? pend['retailerCasePrice'] : p['retailerCasePrice']) ?? ''}';
    _hsn.text = '${p['hsnCode'] ?? ''}';
    _brand = p['brandId'] as String?;
  }

  /// One rule, the same on the server and in the web app: the Brand decides the Manufacturer AND the Category, and both are shown read-only. A new product takes its brand's default
  /// category. An existing product shows the category it has and keeps it until its brand is changed; then it takes the new brand's default. What is shown is exactly what is saved.
  Map<String, dynamic>? _brandRow(String? brandId) {
    if (brandId == null) return null;
    for (final b in ref.read(mastersProvider('brands')).valueOrNull ?? const <Map<String, dynamic>>[]) { if (b['id'] == brandId) return b; }
    return null;
  }
  /// 'Manufacturer' when the chosen brand has none configured (empty when it is complete or nothing is chosen).
  String _missingMapping(Map<String, dynamic>? b) => b == null ? '' : (b['manufacturerId'] == null ? 'Manufacturer' : '');
  bool get _brandChanged => widget.id != null && _orig != null && _brand != null && _brand != _orig!['brandId'];
  bool get _followsBrand => widget.id == null || _brandChanged;   // false: an existing product whose brand is unchanged keeps the category it already has
  Map<String, dynamic>? get _catSource => _followsBrand ? _brandRow(_brand) : _orig;
  String? get _categoryId => _catSource?['categoryId'] as String?;
  String get _categoryName {
    final n = _catSource?['category'] as String?;
    if (n != null && n.isNotEmpty) return n;
    final id = _categoryId;
    if (id == null) return '';
    for (final c in ref.read(mastersProvider('categories')).valueOrNull ?? const <Map<String, dynamic>>[]) { if (c['id'] == id) return '${c['name']}'; }
    return '';
  }
  /// Why the chosen brand cannot give its category to the product now ('' when it can, or when the product keeps the category it has).
  String _categoryProblem() {
    final b = _brandRow(_brand);
    if (b == null || !_followsBrand) return '';
    if (b['categoryId'] == null) return "The brand '${b['name']}' has no default Category configured. Ask an Admin to set it under Catalogue > Brands, then choose the brand again.";
    for (final c in ref.read(mastersProvider('categories')).valueOrNull ?? const <Map<String, dynamic>>[]) {
      if (c['id'] == b['categoryId'] && c['active'] != true) return "The brand '${b['name']}' belongs to the inactive category '${c['name']}', so it cannot be given to a product now. Ask an Admin to activate the category or move the brand to another category.";
    }
    return '';
  }
  void _onBrand(String? next) => setState(() => _brand = next);

  int? _int(String s) => s.trim().isEmpty ? null : int.tryParse(s.trim());

  /// Exact money in paise, or null when empty or not a valid amount.
  static int? paise(String? t) {
    final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch((t ?? '').trim());
    if (m == null) return null;
    return int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '0').padRight(2, '0'));
  }
  /// Case MRP = piece MRP x pieces per case, calculated exactly. Null until both are valid.
  static String? caseMrp(String mrp, String ppc) {
    final a = paise(mrp), n = int.tryParse(ppc.trim());
    if (a == null || n == null || n < 1) return null;
    final t = a * n;
    return '${t ~/ 100}.${(t % 100).toString().padLeft(2, '0')}';
  }

  /// Selling price per piece = retailer price per case ÷ pieces per case (two decimals, display only).
  String? pieceSelling() {
    final r = paise(_retail.text), n = int.tryParse(_ppc.text.trim());
    if (r == null || n == null || n < 1) return null;
    final v = (r / n).round();
    return '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
  }

  Widget _priceBlock({Key? key, required Color color, required Color border, required String tag, required Color tagColor, required String title, required String text, required List<Widget> children, bool dashed = false}) =>
    Container(key: key, margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8),
      border: Border(left: BorderSide(color: border, width: 5), top: BorderSide(color: border, width: dashed ? 2 : 1), right: BorderSide(color: border, width: dashed ? 2 : 1), bottom: BorderSide(color: border, width: dashed ? 2 : 1))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(title, style: InaivoType.textHeading.copyWith(fontSize: 16)),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: tagColor, borderRadius: BorderRadius.circular(99)), child: Text(tag.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600))),
        ]),
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: Text(text, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
        ...children,
      ]));

  /// True when the retailer price differs from what is stored (a new product: when one is entered).
  bool _priceTouched() {
    final p = _orig, pend = (p?['pendingPrice'] as Map?)?.cast<String, dynamic>();
    final curR = (pend != null ? pend['retailerCasePrice'] : p?['retailerCasePrice'])?.toString();
    return paise(_retail.text) != paise(curR);
  }

  /// Before an administrator saves a price it is shown under its own name.
  Future<bool> _confirmPrices() async {
    if (!_priceTouched()) return true;
    final r = _retail.text.trim();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(key: const ValueKey('confirm-prices'), title: const Text('Confirm the price'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Please check the price before it is saved.'), const SizedBox(height: 12),
      Container(width: double.infinity, padding: const EdgeInsets.all(10), decoration: const BoxDecoration(color: Color(0xFFE8F3EC), border: Border(left: BorderSide(color: InaivoColors.forest, width: 5))),
        child: Text('Retail Selling Price (changed)\nThe retailer pays the agency ${r.isEmpty ? '(not set)' : '₹$r'} per case${r.isEmpty || pieceSelling() == null ? '' : ' (₹${pieceSelling()} per piece)'}.')),
      const SizedBox(height: 10),
      Text(_approveNow && r.isNotEmpty ? 'The retailer price will be approved immediately.' : 'The retailer price stays pending until an administrator approves it.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
    ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Go back')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(_approveNow && r.isNotEmpty ? 'Confirm and approve' : 'Confirm and save'))]));
    return ok == true;
  }

  Future<void> _save(bool admin) async {
    if (_submitting) return;
    _submitting = true;
    try { await _saveInner(admin); } finally { _submitting = false; }
  }

  Future<void> _saveInner(bool admin) async {
    if (!_form.currentState!.validate()) return;
    final problem = _categoryProblem();
    if (problem.isNotEmpty) { setState(() => _error = problem); return; }
    final missing = _missingMapping(_brandRow(_brand));
    if (missing.isNotEmpty) { setState(() => _error = 'This brand has no $missing configured. Ask an Admin to set it under Catalogue > Brands.'); return; }
    if (admin && !await _confirmPrices()) return;
    setState(() { _busy = true; _error = null; _pendingSubmitted = false; });
    final api = ref.read(apiProvider), editing = widget.id != null;
    try {
      var pid = widget.id;
      if (!editing) {
        final created = await api.post('/products', {
          'productCode': _code.text.trim(), 'name': _name.text.trim(), 'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(), 'barcode': _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
          'brandId': _brand, 'categoryId': _categoryId, 'piecesPerCase': int.parse(_ppc.text.trim()), 'halfCasePieces': _int(_half.text), 'quarterCasePieces': _int(_quarter.text),
          'pieceMrp': _mrp.text.trim(), 'retailerCasePrice': _retail.text.trim().isEmpty ? null : _retail.text.trim(), 'hsnCode': _hsn.text.trim().isEmpty ? null : _hsn.text.trim(),
          'approveNow': admin && _approveNow && _retail.text.trim().isNotEmpty,
        }) as Map<String, dynamic>;
        pid = created['id'] as String;
      } else {
        final p = _orig!, body = <String, dynamic>{};
        if (_name.text.trim() != p['name']) body['name'] = _name.text.trim();
        if (_desc.text.trim() != (p['description'] ?? '')) body['description'] = _desc.text.trim().isEmpty ? null : _desc.text.trim();
        if (_barcode.text.trim() != (p['barcode'] ?? '')) { if (_barcode.text.trim().isEmpty) { body['clearBarcode'] = true; } else { body['barcode'] = _barcode.text.trim(); } }
        if ((_brand ?? '') != (p['brandId'] ?? '') && _brand != null) {
          body['brandId'] = _brand;   // the manufacturer is never sent: the server takes it from the brand
          final c = _categoryId;
          if (c != null && c != p['categoryId']) body['categoryId'] = c;   // a new brand brings its default category, saved explicitly so it is exactly what was shown
        }   // an unrelated edit never sends a category
        if (_hsn.text.trim() != (p['hsnCode'] ?? '')) { if (_hsn.text.trim().isEmpty) { body['clearHsn'] = true; } else { body['hsnCode'] = _hsn.text.trim(); } }
        bool pendingPart = false;
        bool pendingOf(Object? r) => r is Map && ((r['updateOutcome'] as Map?)?['pending'] as List?)?.isNotEmpty == true;
        if (body.isNotEmpty) pendingPart = pendingOf(await api.patch('/products/$pid', body)) || pendingPart;
        final pk = (p['packaging'] as Map?)?.cast<String, dynamic>() ?? const {};
        final pend = (p['pendingPrice'] as Map?)?.cast<String, dynamic>();
        final pricingChanged = admin && (int.parse(_ppc.text.trim()) != (pk['piecesPerCase'] ?? 0)
          || paise(_mrp.text) != paise('${pend?['pieceMrp'] ?? p['pieceMrp'] ?? '0'}')
          || paise(_retail.text) != paise((pend != null ? pend['retailerCasePrice'] : p['retailerCasePrice'])?.toString()));
        if (pricingChanged) {
          await api.put('/products/$pid/pricing', {'piecesPerCase': int.parse(_ppc.text.trim()), 'halfCasePieces': _int(_half.text), 'quarterCasePieces': _int(_quarter.text), 'pieceMrp': _mrp.text.trim(),
            'retailerCasePrice': _retail.text.trim().isEmpty ? null : _retail.text.trim(), 'approveNow': _approveNow && _retail.text.trim().isNotEmpty});
        } else if (admin ? (_int(_half.text) != pk['halfCasePieces'] || _int(_quarter.text) != pk['quarterCasePieces'])
            : (int.parse(_ppc.text.trim()) != (pk['piecesPerCase'] ?? 0) || _int(_half.text) != pk['halfCasePieces'] || _int(_quarter.text) != pk['quarterCasePieces'])) {
          pendingPart = pendingOf(await api.put('/products/$pid/packaging', {'piecesPerCase': int.parse(_ppc.text.trim()), 'halfCasePieces': _int(_half.text), 'quarterCasePieces': _int(_quarter.text)})) || pendingPart;
        }
        _pendingSubmitted = pendingPart;
      }
      String? imageProblemText;   // the product itself is already saved: a picture that fails must not make the person save it twice
      if (_image != null && pid != null) {
        try {
          final fid = await uploadFile(api, 'product_image', _image!);
          await api.put('/products/$pid/image', {'fileId': fid});
        } catch (e) { imageProblemText = failureText(e); }
      }
      refreshCatalogue(ref, productId: pid);
      if (!mounted) return;
      if (imageProblemText != null) notify(context, 'Saved, but the picture was not uploaded: $imageProblemText Open the product and choose the picture again.', error: true);
      notify(context, editing ? (_pendingSubmitted ? kPendingApprovalMessage : 'Product saved.') : (admin && _approveNow ? 'Product added and approved.' : 'Product added and sent for approval.'));
      context.go('/products/$pid');
    } catch (e) { if (mounted) setState(() { _busy = false; _error = failureText(e); }); }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!, admin = me.can('product:approve'), editing = widget.id != null;
    if (!me.can('product:write')) return const PageScaffold(refreshable: false, title: 'Product', child: EmptyState(title: 'Not available', body: 'Only administrators and office staff can add or edit products.', icon: Icons.lock_outline));
    final existing = editing ? ref.watch(productProvider(widget.id!)) : null;
    if (existing?.valueOrNull != null) _fill(existing!.value!);
    final brands = ref.watch(mastersProvider('brands')), categories = ref.watch(mastersProvider('categories'));
    List<DropdownMenuItem<String>> items(AsyncValue<List<Map<String, dynamic>>> a, String? keep) => [for (final m in a.valueOrNull ?? const <Map<String, dynamic>>[])
      if (m['active'] == true || m['id'] == keep) DropdownMenuItem(value: m['id'] as String, child: Text(m['active'] == true ? m['name'] as String : '${m['name']} (inactive)', overflow: TextOverflow.ellipsis))];
    String? req(String? v, String m) => (v == null || v.trim().isEmpty) ? m : null;
    String? optInt(String? v) => (v == null || v.trim().isEmpty || (int.tryParse(v.trim()) ?? 0) > 0) ? null : 'Whole pieces only';
    Widget field(Widget w) => w;
    final chosen = _brandRow(_brand), missing = _missingMapping(chosen), problem = _categoryProblem();
    final defaultCat = chosen?['category'] as String?;
    final savedDiffers = editing && !_brandChanged && _orig != null && defaultCat != null && (_orig!['category'] as String?) != null && _orig!['category'] != defaultCat;
    final blocked = missing.isNotEmpty || problem.isNotEmpty;
    Widget note(String t, {Key? key, Color color = InaivoColors.inkMuted}) => Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, key: key, style: TextStyle(color: color, fontSize: 13)));
    final required = Text('Fields marked (optional) can be left empty. Every other field is required.', style: TextStyle(color: DashTone.slate.fg, fontSize: 12.5));
    final body = Form(key: _form, autovalidateMode: AutovalidateMode.onUserInteraction, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      required, const SizedBox(height: 10),
      ProdSection(tone: DashTone.blue, icon: Icons.inventory_2_outlined, title: 'Product identity', subtitle: 'What the product is called and how it is found.', child: ResponsiveGrid(maxColumns: 2, children: [
        field(TextFormField(controller: _code, enabled: !editing, decoration: deco('Product code (SKU)', help: editing ? 'The code cannot be changed.' : 'Letters, digits and . _ / - only'), validator: (v) {
          if (editing) return null;
          if (v == null || v.trim().length < 2) return 'Enter a product code';
          return RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\/-]*$').hasMatch(v.trim()) ? null : 'Letters, digits and . _ / - only';
        })),
        field(TextFormField(controller: _name, decoration: deco('Product name'), validator: (v) => req(v, 'Enter the product name'))),
        field(TextFormField(controller: _barcode, decoration: deco('Barcode (optional)'))),
        field(TextFormField(controller: _desc, maxLines: 2, maxLength: 2000, decoration: deco('Description (optional)'))),
      ])),
      const SizedBox(height: 12),
      ProdSection(tone: DashTone.purple, icon: Icons.account_tree_outlined, title: 'Product classification', subtitle: 'The Brand decides the Manufacturer and the Category. They cannot be edited here.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        RelationStrip(brand: chosen?['name'] as String?, manufacturer: chosen?['manufacturer'] as String?, category: _categoryName.isEmpty ? null : _categoryName),
        ResponsiveGrid(maxColumns: 3, children: [
          field(DropdownButtonFormField<String>(key: const ValueKey('brand-field'), initialValue: items(brands, _brand).any((e) => e.value == _brand) ? _brand : null, isExpanded: true, decoration: deco('Brand', help: 'Choosing a Brand sets the Manufacturer and the Category.'),
            items: items(brands, _brand), onChanged: _onBrand, validator: (v) => v == null ? 'Choose a brand' : null)),
          field(InputDecorator(key: const ValueKey('category-readonly'), decoration: deco('Category', help: 'Determined by the selected Brand. Read-only.').copyWith(filled: true, fillColor: DashTone.slate.bg, enabled: false),
            child: Text(_categoryName.isEmpty ? 'Set automatically from the brand' : _categoryName, style: TextStyle(color: _categoryName.isEmpty ? InaivoColors.inkMuted : DashTone.slate.fg, fontWeight: FontWeight.w600)))),
          field(InputDecorator(key: const ValueKey('manufacturer-readonly'), decoration: deco('Manufacturer', help: 'Determined by the selected Brand. Read-only.').copyWith(filled: true, fillColor: DashTone.slate.bg, enabled: false),
            child: Text(chosen == null ? 'Set automatically from the brand' : (chosen['manufacturer'] as String? ?? 'Not configured'), style: TextStyle(color: chosen == null ? InaivoColors.inkMuted : DashTone.slate.fg, fontWeight: FontWeight.w600)))),
        ]),
        if (_brand == null) note('Choose a brand first. Its manufacturer and category are filled in for you.', key: const ValueKey('choose-brand-first')),
        if (_brandChanged && problem.isEmpty && missing.isEmpty) note('The brand was changed, so the Manufacturer and Category now follow the new brand${_categoryName.isEmpty ? '' : ' ($_categoryName)'}. Both are saved together.', key: const ValueKey('brand-change-note'), color: DashTone.purple.fg),
        if (savedDiffers) note("This product's saved category is $_categoryName. The brand's default is $defaultCat. The saved category stays as it is until the brand is changed.", key: const ValueKey('category-differs-note')),
        if (categories.hasError) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          const Expanded(child: Text('The categories could not be loaded, so the category cannot be checked.', key: ValueKey('categories-error'), style: TextStyle(color: InaivoColors.brick))),
          TextButton(key: const ValueKey('categories-retry'), onPressed: () => ref.invalidate(mastersProvider('categories')), child: const Text('Try again'))])),
        if (missing.isNotEmpty) note("The brand '${chosen!['name']}' has no $missing configured. Ask an Admin to set it under Catalogue > Brands, then choose the brand again.", key: const ValueKey('brand-mapping-warning'), color: InaivoColors.brick),
        if (problem.isNotEmpty) note(problem, key: const ValueKey('category-problem'), color: InaivoColors.brick),
      ])),
      const SizedBox(height: 12),
      ProdSection(tone: DashTone.amber, icon: Icons.receipt_long_outlined, title: 'HSN and tax', subtitle: 'The Harmonized System code printed on invoices and kept on every bill. Optional.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextFormField(key: const ValueKey('hsn-field'), controller: _hsn, keyboardType: TextInputType.number, maxLength: 8,
          decoration: deco('HSN code', help: '4, 6 or 8 digits, numbers only. Leave empty if you do not have it yet.'), validator: validateHsn),
        if (editing && _orig?['taxRate'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: InputDecorator(key: const ValueKey('tax-readonly'), decoration: deco('Tax rate', help: 'Tax is not changed on this screen.').copyWith(filled: true, fillColor: DashTone.slate.bg, enabled: false), child: Text('${_orig!['taxRate']}%', style: TextStyle(color: DashTone.slate.fg, fontWeight: FontWeight.w600)))),
      ])),
      const SizedBox(height: 12),
      ProdSection(tone: DashTone.green, icon: Icons.currency_rupee, title: 'Packaging and pricing', subtitle: editing ? (admin ? 'A price change creates a pending version; the approved price and its history are kept until it is approved.' : 'Prices change through the Propose price action so they can be approved.') : 'The first price. An administrator can approve it straight away.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ResponsiveGrid(maxColumns: 2, children: [
          field(TextFormField(controller: _ppc, enabled: true, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: deco('Pieces per case', help: editing && !admin ? 'Packaging changes are sent to an administrator.' : null),
            validator: (v) { final n = int.tryParse((v ?? '').trim()); return n == null || n < 1 ? 'At least 1 whole piece' : (n > 100000 ? 'Too large' : null); })),
          field(TextFormField(controller: _half, enabled: true, keyboardType: TextInputType.number, decoration: deco('Half-case pieces (optional)'), validator: optInt)),
          field(TextFormField(controller: _quarter, enabled: true, keyboardType: TextInputType.number, decoration: deco('Quarter-case pieces (optional)'), validator: optInt)),
          if (!editing || admin) field(TextFormField(controller: _mrp, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: deco('Individual piece MRP', prefix: '₹ '), validator: validateMoney)),
          if (!editing || admin) field(InputDecorator(decoration: deco('Total case MRP', prefix: '₹ ', help: 'Calculated: piece MRP × pieces per case. It cannot be edited.'),
            child: Text(caseMrp(_mrp.text, _ppc.text) ?? '—', key: const ValueKey('case-mrp'), style: const TextStyle(fontWeight: FontWeight.w600)))),
        ]),
        if (editing && _orig?['priceEffectiveFrom'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Current price in force since ${dateText(_orig!['priceEffectiveFrom'])}.', key: const ValueKey('effective-from'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
        if (!editing || admin) ...[
        const SizedBox(height: 12),
        _priceBlock(key: const ValueKey('price-retail'), color: Colors.white, border: DashTone.green.fg, tag: 'Charged to the retailer', tagColor: DashTone.green.fg, title: 'Retail Selling Price',
          text: 'What the retailer pays the agency for one case. Shown to office staff, salesmen and customers once approved.', children: [
          TextFormField(controller: _retail, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}),
            decoration: deco('Retailer selling price per case', prefix: '₹ ', help: 'Leave empty if not decided: it is needed before a price can be approved. It cannot be higher than the case MRP.'),
            validator: (v) {
              final e = validateMoneyOptional(v); if (e != null) return e;
              final r = paise(v), c = paise(caseMrp(_mrp.text, _ppc.text));
              return r != null && c != null && r > c ? 'The retailer price cannot be higher than the case MRP.' : null;
            }),
          const SizedBox(height: 12),
          InputDecorator(decoration: deco('Selling price per piece (calculated)', prefix: '₹ ', help: 'Retailer price per case ÷ pieces per case. Not entered by hand.'),
            child: Text(pieceSelling() ?? '—', key: const ValueKey('piece-selling'), style: const TextStyle(fontWeight: FontWeight.w600))),
          if (editing) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_orig?['pendingPrice'] != null ? 'Pending approval' : _orig?['retailerCasePrice'] != null ? 'Approved' : 'Price not yet approved', style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        ],
      ])),
      const SizedBox(height: 12),
      ProdSection(tone: DashTone.teal, icon: Icons.image_outlined, title: 'Product image', subtitle: _image != null ? 'A new image is ready to save.' : (_orig?['imageFileId'] == null ? 'No image yet. Optional.' : 'The current image. Choose another to replace it.'), child: Wrap(spacing: 14, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (_image != null) ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_image!.bytes, width: 72, height: 72, fit: BoxFit.cover))
        else StoredImage(fileId: _orig?['imageFileId'] as String?, name: _name.text.isEmpty ? 'Product' : _name.text, size: 72),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () async { final f = await pickImage(); if (f == null) return; final problem = imageProblem(f, maxBytes: kProductImageMaxBytes); if (problem != null) { if (context.mounted) notify(context, problem, error: true); return; } setState(() => _image = f); }, icon: const Icon(Icons.image_outlined), label: Text(_image != null ? 'Choose another' : (_orig?['imageFileId'] == null ? 'Choose image' : 'Replace image'))),
        if (_image != null) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text(_image!.name, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted))),
      ])),
      const SizedBox(height: 12),
      if (admin && _retail.text.trim().isNotEmpty) CheckboxListTile(contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _approveNow, onChanged: (v) => setState(() => _approveNow = v ?? false),
        title: Text(editing ? 'Approve the price change immediately' : 'Approve immediately'), subtitle: Text(editing ? 'Skip the approval queue. The new price goes live now and the old one stays in history.' : 'Skip the approval queue. The product and its price go live now.')),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      const SizedBox(height: 16),
      Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(150, 48)), onPressed: _busy || blocked ? null : () => _save(admin), child: Text(_busy ? 'Saving…' : (editing ? 'Save changes' : 'Add product'))),
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(110, 48)), onPressed: _busy ? null : () => context.go(editing ? '/products/${widget.id}' : '/products'), child: const Text('Cancel')),
      ]),
    ]));
    return PageScaffold(refreshable: false, 
      title: editing ? 'Edit product' : 'Add product',
      subtitle: editing && !admin ? 'Your changes are sent to an administrator for approval.' : 'Every product is approved before customers and salesmen can see it.',
      child: existing != null && existing.isLoading ? const LoadingPanel(label: 'Loading product') : existing != null && existing.hasError ? ErrorPanel(existing.error!, onRetry: () => ref.invalidate(productProvider(widget.id!))) : body,
    );
  }
}
