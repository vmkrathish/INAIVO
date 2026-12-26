// ignore_for_file: curly_braces_in_flow_control_structures
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../orders/discount_input.dart' show DiscountLimit;
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart';
import '../common/qty.dart';
import 'invoice_screens.dart';
import '../orders/order_prep.dart' show orderFlowProvider;
import 'product_carousel.dart';

class _Line {
  final String productId, name, code, key; final String? brand, imageFileId, pieceMrp; final int perCase; final bool complementary; final String? orderItemId, defaultRate;
  /// `qty` holds the cases.pieces notation every rule reads (5.02 = 5 cases + 2 pieces); `cases` and `loose` are the two boxes that edit its halves.
  final TextEditingController qty, rate, cases, loose;
  /// Shown under the boxes when the quantity was cut back to what the godown can still sell.
  String? note;
  /// Ordering units (a new order only).
  String? caseUnitId, pieceUnitId;
  _Line({required this.productId, required this.name, required this.code, required this.perCase, required this.complementary, this.brand, this.imageFileId, this.orderItemId, this.defaultRate, this.pieceMrp, String q = '1', String r = ''})
      : key = '$productId-${complementary ? 'F' : 'O'}', qty = TextEditingController(text: q), rate = TextEditingController(text: r),
        cases = TextEditingController(text: q.contains('.') ? q.substring(0, q.indexOf('.')) : q), loose = TextEditingController(text: q.contains('.') ? '${int.tryParse(q.substring(q.indexOf('.') + 1)) ?? ''}' : '');
  /// Rebuilds the notation from the two boxes (digits only; a case count is at most 6 digits, loose pieces at most 3).
  /// Converts at once with this product's pack size (13 loose at 12 per case becomes 1 case + 1 piece; at 1 per case loose pieces become cases), keeping the total.
  /// With [cap] (what the godown can still sell for this line) the boxes are never left above it: they are rewritten to exactly the maximum, e.g. 500000 cases with room for 300 becomes 300 and 0.
  void normalize({int? cap}) {
    final r = reconcileQty(cases.text, loose.text, perCase, available: cap);
    note = cap != null && r.capped && r.total == cap ? (cap == 0 ? 'Nothing is available in the godown.' : 'Adjusted to the maximum available: ${cap < perCase ? '$cap ${cap == 1 ? 'piece' : 'pieces'}' : describeQty(cap, perCase)}.') : null;
    if (r.cases != cases.text) cases.value = TextEditingValue(text: r.cases, selection: TextSelection.collapsed(offset: r.cases.length));
    if (r.loose != loose.text) loose.value = TextEditingValue(text: r.loose, selection: TextSelection.collapsed(offset: r.loose.length));
    syncQty();
  }
  void syncQty() => qty.text = loose.text.isEmpty ? cases.text : '${cases.text}.${loose.text}';
  /// The Qty text split into whole cases and loose pieces (never multiplied as a number).
  QtyParse get parsed => parseQty(qty.text, perCase);
  int? get caseRatePaise => _paise((rate.text.trim().isNotEmpty ? rate.text.trim() : defaultRate) ?? '');
  String? get pieceRate { if (complementary) return '0.00'; final c = caseRatePaise; return c == null ? null : paiseText(pieceRatePaise(c, perCase)); }
  /// Estimated line amount for the screen only (the server computes the real one): whole cases x case rate + loose pieces x piece rate, whole paise.
  String? get estimate {
    if (complementary) return '0.00';
    final c = caseRatePaise, q = parsed;
    if (c == null || !q.ok) return null;
    return paiseText(lineAmountPaise(c, q.cases, q.loose, perCase));
  }
  void dispose() { qty.dispose(); rate.dispose(); cases.dispose(); loose.dispose(); }
}
/// Mirrors the server and the web rules (packages/contracts discountError). The server remains the authority.
String? discountProblem(String type, String raw, int billPaise) {
  if (type == 'NONE') return null;
  final v = raw.trim();
  if (v.isEmpty) return 'Enter the discount.';
  if (v.startsWith('-')) return 'The discount must be a positive number.';
  final m = RegExp(r'^(\d+)(?:\.(\d*))?$').firstMatch(v);
  if (m == null) return 'Enter a number.';
  if ((m.group(2) ?? '').length > 2) return 'Use at most 2 decimals.';
  final p = _paise(v) ?? 0;
  if (p == 0) return 'The discount must be more than zero. Choose No discount instead.';
  if (type == 'PERCENT' && p > 10000) return 'A percentage cannot be more than 100.';
  if (type == 'FIXED' && p > billPaise) return 'The discount cannot be more than the bill amount.';
  return null;
}
int? _paise(String v) { final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(v.trim()); return m == null ? null : int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '').padRight(2, '0')); }

/// A new ORDER for a shop (POST /orders: no invoice and no payment here), or the edit of an existing draft invoice. The server computes every amount.
class InvoiceEditorScreen extends ConsumerStatefulWidget {
  final String? id;
  const InvoiceEditorScreen({super.key, this.id});
  @override ConsumerState<InvoiceEditorScreen> createState() => _EditorState();
}
class _EditorState extends ConsumerState<InvoiceEditorScreen> {
  String _key = newKey(), _sent = '';   // the same order sent twice keeps its key (no second order); a changed order gets a new one
  final List<_Line> _lines = []; Json? _customer, _loaded; Object? _error; bool _loading = false, _saving = false, _touched = false, _notDraft = false;
  final _vehicle = TextEditingController(), _notes = TextEditingController();
  bool get _isOrder => widget.id == null;
  /// Pieces the godown can still sell per product (a bill made from an order draws on stock the order already reserved, so only manual bills are limited).
  final Map<String, int> _stock = {}; Timer? _stockTimer;
  bool get _checkStock => _isOrder || _loaded?['sourceType'] == 'MANUAL';
  // Discount: offered only while converting an order into an invoice, never on Create Bill. Sent only when changed, so a save can never apply it twice.
  String _discType = 'NONE'; final _discValue = TextEditingController(), _discReason = TextEditingController(); bool _discDirty = false;
  bool get _discountAllowed => widget.id != null && _loaded?['sourceType'] == 'ORDER';
  /// Whole-rupee-and-paise estimate of the bill for the screen only; the server computes the real discount.
  int get _estSubtotalPaise { var t = 0; for (final l in _lines) { if (l.complementary) continue; final e = _paise(l.estimate ?? ''); if (e != null) t += e; } return t; }
  String? get _discountError => discountProblem(_discType, _discValue.text, _estSubtotalPaise);
  int get _estDiscountPaise {
    if (_discType == 'NONE' || _discountError != null || _discValue.text.trim().isEmpty) return 0;
    final v = _paise(_discValue.text.trim()) ?? 0;
    return _discType == 'PERCENT' ? (_estSubtotalPaise * v + 5000) ~/ 10000 : v;
  }
  @override void initState() { super.initState(); if (widget.id != null) _load(); _stockTimer = Timer.periodic(const Duration(seconds: 30), (_) { ref.invalidate(_isOrder ? orderCatalogueProvider : invoiceCatalogueProvider); if (!_isOrder) _refreshStock(); }); }
  @override void dispose() { _stockTimer?.cancel(); for (final l in _lines) { l.dispose(); } _discValue.dispose(); _discReason.dispose(); _vehicle.dispose(); _notes.dispose(); super.dispose(); }

  Future<void> _refreshStock() async {
    if (!_checkStock || _lines.isEmpty) return;
    for (final code in {for (final l in _lines) l.code}.where((c) => c.isNotEmpty)) {
      try {
        final hits = await ref.read(apiProvider).list('/invoices/lookup/products', query: {'search': code});
        if (!mounted) return;
        setState(() { for (final h in hits) { if (h['sellablePieces'] != null) _stock['${h['productId']}'] = n(h['sellablePieces']); } _refit(); });
      } catch (_) {/* the server re-checks on save */}
    }
  }
  int? _avail(_Line l) {
    if (!_checkStock) return null;
    final av = _stock[l.productId];
    if (av == null) return null;
    var others = 0;
    for (final x in _lines) { if (!identical(x, l) && x.productId == l.productId) { final p = x.parsed; if (p.ok) others += p.total; } }
    return av - others < 0 ? 0 : av - others;   // the server adds a product's lines together too
  }
  /// Brings lines already on the bill within the stock figures that have just arrived (idempotent: a fitted line is left alone).
  void _refit() {
    for (final l in _lines) { final p = l.parsed, cap = _avail(l); if (p.ok && cap != null && p.total > cap) l.normalize(cap: cap); }
  }

  bool _isSelected(String productId) => _lines.any((l) => l.productId == productId);
  /// "Select" on a product card: a new line of one case (or what is left of it). Returns why it could not be added.
  String? _select(Json h) {
    final id = '${h['productId']}', name = s(h['name']), per = n(h['piecesPerCase']) < 1 ? 1 : n(h['piecesPerCase']);
    final sellable = h['sellablePieces'] == null ? null : n(h['sellablePieces']);
    if (sellable != null) _stock[id] = sellable;
    final av = _checkStock ? sellable : null;
    if (av != null && av <= 0) return '$name: nothing is available in the godown.';
    for (final have in _lines) {
      if (have.productId != id || have.complementary) continue;
      final q = have.parsed;
      final onBill = q.ok ? q.total : 0;   // a tick is one WHOLE case: a part case is typed as loose pieces, never added by the box
      // With nothing on the bill yet and under a case left, the tick still adds what exists (there is no line to type it on); it never tops a line up with a part case.
      if (av != null && av - onBill < have.perCase) return av <= onBill ? '$name: all the available stock is already on the bill.' : '$name: only ${av - onBill} more pieces available, less than a case. Enter loose pieces to add them.';
      setState(() { _touched = true; have.cases.text = '${(int.tryParse(have.cases.text) ?? 0) + 1}'; have.normalize(cap: av); });
      return null;
    }
    setState(() {
      _touched = true;
      final line = _Line(productId: id, name: name, code: s(h['productCode'], ''), brand: h['brand'] as String?, imageFileId: h['imageFileId'] as String?, perCase: per, complementary: false, defaultRate: h['ratePerCase'] as String?, pieceMrp: h['pieceMrp'] as String?)
        ..caseUnitId = h['caseUnitId'] as String? ..pieceUnitId = h['pieceUnitId'] as String?;
      _lines.add(line);
      line.normalize(cap: av);
    });
    return null;
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final d = await ref.read(apiProvider).map('/invoices/${widget.id}');
      if (!mounted) return;
      setState(() {
        _loaded = d; _notDraft = d['status'] != 'DRAFT'; _lines.clear(); _vehicle.text = s(d['vehicleNumber'], ''); _notes.text = s(d['notes'], '');
        if (d['discountType'] == 'FIXED' || d['discountType'] == 'PERCENT') { _discType = '${d['discountType']}'; _discValue.text = '${d['discountValue'] ?? ''}'; _discReason.text = s(d['discountReason'], ''); }
        for (final l in rows(d['lines'])) {
          final per = l['piecesPerCase'] == null ? 1 : n(l['piecesPerCase']), q = n(l['quantityPieces']), free = l['lineType'] == 'COMPLEMENTARY';
          _lines.add(_Line(productId: '${l['productId']}', name: s(l['productName']), code: s(l['productCode'], ''), perCase: per, complementary: free, orderItemId: l['orderItemId'] as String?, q: formatQty(q, per), pieceMrp: l['pieceMrp'] as String?, r: free ? '' : '${l['ratePerCase'] ?? ''}'));
        }
        _loading = false;
      });
      _refreshStock();
    } catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }

  List<String> get _problems {
    final out = <String>[];
    if (widget.id == null && _customer == null) out.add('Choose a shop.');
    if (_lines.isEmpty) out.add('Add at least one product.');
    for (final l in _lines) {
      final q = l.parsed;
      if (!q.ok) out.add('${l.name}: ${q.message}.');
      else { final av = _avail(l); if (av != null && q.total > av) out.add('${l.name}: only ${describeQty(av, l.perCase)} available in the godown.'); }
      final r = l.rate.text.trim(); if (!l.complementary && r.isNotEmpty && !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(r)) out.add('${l.name}: rate with at most 2 decimals.');
      if (_isOrder && q.ok && q.loose > 0 && l.pieceUnitId == null) out.add('${l.name}: loose pieces cannot be ordered for this product.');
    }
    if (_discountAllowed && _discDirty) { final e = _discountError; if (e != null) out.add(e); }
    return out;
  }

  /// The on-screen estimate (the server prices the order, and later the invoice).
  Widget _summaryCard() {
    final gross = _estSubtotalPaise, disc = _estDiscountPaise;
    Widget row(String k, String v, {Key? key, bool strong = false, Color? color}) => Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
      Expanded(child: Text(k, style: TextStyle(color: InaivoColors.inkMuted, fontSize: strong ? 14 : 13.5, fontWeight: strong ? FontWeight.w600 : FontWeight.w400))),
      Text(v, key: key, style: TextStyle(fontSize: strong ? 20 : 14, fontWeight: strong ? FontWeight.w700 : FontWeight.w600, color: color ?? InaivoColors.ink))]));
    return SectionCard(key: const Key('bill-summary'), title: _isOrder ? 'Order summary' : 'Bill summary', subtitle: '${_lines.length} product ${_lines.length == 1 ? 'line' : 'lines'}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (disc > 0) row('Gross amount', rs(paiseText(gross)), key: const Key('sum-gross')),
      if (disc > 0) row('Discount applied', '− ${rs(paiseText(disc))}', key: const Key('sum-discount')),
      row(_isOrder ? 'Order total (estimate)' : 'Payable (estimate)', rs(paiseText(gross - disc)), key: const Key('sum-payable'), strong: true, color: InaivoColors.forest),
      const Padding(padding: EdgeInsets.only(top: 8), child: Text('Prices are GST-inclusive. The server calculates the final figures.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12))),
    ]));
  }

  Future<void> _save() async {
    if (_saving) return;   // never submit twice
    setState(() { _saving = true; _touched = true; });
    final notes = _notes.text.trim();
    try {
      final api = ref.read(apiProvider);
      final items = [for (final l in _lines) ...[
        if (l.parsed.cases > 0) {'productId': l.productId, 'packagingOptionId': l.caseUnitId, 'quantity': l.parsed.cases},
        if (l.parsed.loose > 0) {'productId': l.productId, 'packagingOptionId': l.pieceUnitId, 'quantity': l.parsed.loose},
      ]];
      if (_isOrder) {
        final body = {'customerId': _customer!['id'], if (notes.isNotEmpty) 'notes': notes, 'items': items};
        final signature = '$body';
        if (_sent.isNotEmpty && _sent != signature) _key = newKey();
        _sent = signature;
        final o = await api.postWith('/orders', body, headers: {'Idempotency-Key': _key}) as Json;
        ref.invalidate(orderCatalogueProvider);
        if (mounted) { notify(context, 'Order ${s(o['orderNumber'], '')} placed'); context.go('/orders/${o['id']}'); }
      } else {
        final lines = [for (final l in _lines) {'productId': l.productId, 'cases': l.parsed.cases, 'pieces': l.parsed.loose, 'lineType': l.complementary ? 'COMPLEMENTARY' : 'ORDERED', if (!l.complementary && l.rate.text.trim().isNotEmpty) 'ratePerCase': l.rate.text.trim(), if (l.orderItemId != null) 'orderItemId': l.orderItemId}];
        final d = await api.put('/invoices/${widget.id}', {'lines': lines, 'vehicleNumber': _vehicle.text.trim().isEmpty ? null : _vehicle.text.trim(), 'notes': notes.isEmpty ? null : notes, 'expectedUpdatedAt': _loaded?['updatedAt'],
          if (_discountAllowed && _discDirty) 'discount': {'type': _discType, if (_discType != 'NONE') 'value': _discValue.text.trim(), if (_discType != 'NONE' && _discReason.text.trim().isNotEmpty) 'reason': _discReason.text.trim()}}) as Json;
        ref.invalidate(invoiceProvider('${d['id']}'));
        if (mounted) { notify(context, 'Draft saved'); context.go('/invoices/${d['id']}'); }
      }
    } catch (e) {
      if (mounted) notify(context, failureText(e), error: true);
      // Someone else changed this draft since it was opened: load the current version (the web editor does the same) so the next save is not refused again.
      if (mounted && widget.id != null && ApiFailure.from(e).code == 'STALE_DRAFT') { _touched = false; await _load(); }
    }
    finally { if (mounted) setState(() => _saving = false); }
  }

  Widget _discountCard() {
    final err = _discDirty || _discValue.text.isNotEmpty ? _discountError : null, est = _estDiscountPaise;
    return SectionCard(key: const Key('discount-card'), title: 'Discount', subtitle: 'Optional. A fixed amount or a percentage off this shop’s bill. It is shown separately on the invoice and recorded with your name and the time.', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(key: const Key('discount-type'), initialValue: _discType, decoration: deco('Discount type'),
        items: const [DropdownMenuItem(value: 'NONE', child: Text('No discount')), DropdownMenuItem(value: 'FIXED', child: Text('Fixed amount (₹)')), DropdownMenuItem(value: 'PERCENT', child: Text('Percentage (%)'))],
        onChanged: (v) => setState(() { _discType = v ?? 'NONE'; _discDirty = true; _touched = true; })),
      if (_discType != 'NONE') ...[
        const SizedBox(height: 10),
        TextField(key: const Key('discount-value'), controller: _discValue, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [DiscountLimit(_discType == 'PERCENT' ? 100 : _estSubtotalPaise > 0 ? _estSubtotalPaise / 100 : 99999999.99)],
          onChanged: (_) => setState(() { _discDirty = true; _touched = true; }), decoration: deco(_discType == 'PERCENT' ? 'Percentage off (%)' : 'Amount off (₹)').copyWith(errorText: err, errorMaxLines: 3)),
        const SizedBox(height: 10),
        TextField(key: const Key('discount-reason'), controller: _discReason, maxLength: 300, onChanged: (_) => setState(() { _discDirty = true; _touched = true; }), decoration: deco('Reason or remarks', help: 'Optional, e.g. festival offer.')),
      ],
      Text('Bill amount ${rs(paiseText(_estSubtotalPaise))}${est > 0 ? ' · discount ${rs(paiseText(est))} · after discount ${rs(paiseText(_estSubtotalPaise - est))}' : ''}. The server calculates the final figures.', key: const Key('discount-estimate'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      if (_loaded?['discountSource'] == 'CUSTOMER_POLICY' && !_discDirty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('This is the shop’s standing discount, copied onto this bill. Change or remove it here if this bill is different.', style: TextStyle(color: InaivoColors.slate, fontSize: 12.5))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final title = _isOrder ? 'New order' : 'Edit draft';
    final flow = _isOrder ? ref.watch(orderFlowProvider) : null;
    final flowOff = flow != null && !flow.isLoading && flow.valueOrNull != true;
    if (_loading) return PageScaffold(refreshable: false, title: title, child: const LoadingPanel());
    if (_error != null) return PageScaffold(refreshable: false, title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (_notDraft) return PageScaffold(refreshable: false, title: title, child: Column(children: [const EmptyState(icon: Icons.description_outlined, title: 'This invoice is no longer a draft', body: 'An issued invoice is never edited. Cancel it and re-issue it as a new draft if something is wrong.'), FilledButton(onPressed: () => context.go('/invoices/${widget.id}'), child: const Text('View invoice'))]));
    if (_isOrder ? !canDo(ref, 'order:create') : !canDo(ref, 'invoice:manage')) {
      return PageScaffold(refreshable: false, title: title, child: EmptyState(icon: Icons.lock_outline, title: _isOrder ? 'Ordering is not available for this account' : 'Not allowed',
          body: _isOrder ? 'The server has not given this account permission to create orders. Sign out and in again; if it stays, the server needs to be updated.' : 'Your role cannot edit invoices.'));
    }
    if (_isOrder) {
      ref.listen(orderCatalogueProvider, (_, next) {
        final hits = next.valueOrNull;
        if (hits == null || !mounted) return;
        setState(() { for (final h in hits) { if (h['sellablePieces'] != null) _stock['${h['productId']}'] = n(h['sellablePieces']); } _refit(); });
      });
    }
    final problems = _problems;
    return PageScaffold(refreshable: false, title: title, subtitle: _isOrder ? 'Choose the shop and the products, then proceed: the order goes to Orders. No invoice or payment is made here.' : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Shop', child: widget.id != null ? Text('${s(_loaded?['shopName'])} · ${s(_loaded?['customerCode'], '')}', style: const TextStyle(fontWeight: FontWeight.w600))
          : _CustomerPicker(value: _customer, onChanged: (c) => setState(() { _customer = c; _touched = true; }))),
        const SizedBox(height: 16),
        SectionCard(title: 'Products', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ProductCarousel(source: _isOrder ? orderCatalogueProvider : invoiceCatalogueProvider, onSelect: _select, isSelected: _isSelected),
          const SizedBox(height: 12),
          if (_lines.isEmpty) const EmptyState(title: 'No products selected yet', body: 'Press Select on a product above.', icon: Icons.inventory_2_outlined)
          else for (var i = 0; i < _lines.length; i++) _LineEditor(key: ObjectKey(_lines[i]), line: _lines[i], available: _avail(_lines[i]), editRate: !_isOrder, onChanged: () => setState(() => _touched = true), onRemove: () => setState(() { _touched = true; _lines.removeAt(i).dispose(); })),
        ])),
        const SizedBox(height: 16),
        if (_discountAllowed) ...[_discountCard(), const SizedBox(height: 16)],
        if (_lines.isNotEmpty) ...[_summaryCard(), const SizedBox(height: 16)],
        SectionCard(title: 'Details', child: Column(children: [
          if (!_isOrder) ...[_VehiclePicker(controller: _vehicle, onChanged: () => setState(() => _touched = true)), const SizedBox(height: 12)],
          TextField(controller: _notes, maxLength: 500, maxLines: 3, decoration: deco('Note or reference', help: _isOrder ? 'Optional. Saved on the order.' : 'Optional. Only staff see this; it is not printed.')),
        ])),
        if (_touched && problems.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: InfoBanner(tone: Tone.wait, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final p in problems) Text('• $p')]))),
        const SizedBox(height: 16),
        if (flowOff) const Padding(padding: EdgeInsets.only(bottom: 12), child: InfoBanner(tone: Tone.wait, text: 'Orders for a shop are not switched on yet for this agency, so this order cannot be placed.')),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(key: const Key('proceed-order'), style: FilledButton.styleFrom(minimumSize: const Size(200, 48)), onPressed: problems.isEmpty && !_saving && !flowOff && (flow == null || !flow.isLoading) && (widget.id != null || _customer != null) ? _save : null,
          icon: Icon(_isOrder ? Icons.arrow_forward : Icons.save_outlined), label: Text(_saving ? (_isOrder ? 'Placing…' : 'Saving…') : (_isOrder ? 'Proceed Order' : 'Save draft and preview')))),
      ]));
  }
}

class _LineEditor extends StatefulWidget {
  final _Line line; final int? available; final bool editRate; final VoidCallback onChanged, onRemove;
  const _LineEditor({super.key, required this.line, required this.available, required this.editRate, required this.onChanged, required this.onRemove});
  @override State<_LineEditor> createState() => _LineEditorState();
}
class _LineEditorState extends State<_LineEditor> {
  /// Cases on the left, loose pieces on the right; one short line under them.
  Widget _qtyBoxes(_Line line, bool bad, String hint) {
    Widget box(Key k, TextEditingController c, String label, Color accent, {bool enabled = true}) => Expanded(child: TextField(key: k, controller: c, enabled: enabled, keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], style: const TextStyle(fontWeight: FontWeight.w700),
      onChanged: (_) { line.normalize(cap: widget.available); setState(() {}); widget.onChanged(); },
      decoration: deco(label).copyWith(isDense: true, floatingLabelBehavior: FloatingLabelBehavior.always, fillColor: accent.withValues(alpha: .07), filled: true)));
    final noPieces = line.caseUnitId != null && line.pieceUnitId == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [box(const Key('cases-field'), line.cases, 'Cases', InaivoColors.forest), const SizedBox(width: 10),
        box(const Key('loose-field'), line.loose, 'Loose pieces', const Color(0xFFC9871C), enabled: !noPieces)]),
      const SizedBox(height: 6),
      Text('1 case = ${line.perCase} ${line.perCase == 1 ? 'piece' : 'pieces'}${line.defaultRate == null ? '' : ' · ${rs(line.defaultRate)} / case'}', key: const Key('pack-size'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
      if (line.note != null && !bad) Text(line.note!, key: const Key('qty-note'), style: const TextStyle(color: Color(0xFF8A5300), fontSize: 12.5)),
      Text(hint, key: const Key('qty-hint'), style: TextStyle(color: bad ? InaivoColors.brick : InaivoColors.inkMuted, fontSize: 12.5, fontWeight: bad ? FontWeight.w600 : FontWeight.w400)),
    ]);
  }
  @override
  Widget build(BuildContext context) {
    final line = widget.line, q = line.parsed, est = line.estimate, av = widget.available, over = q.ok && av != null && q.total > av, bad = !q.ok || over;
    final hint = !q.ok ? q.message! : over ? 'Only ${describeQty(av, line.perCase)} available in the godown. You asked for ${describeQty(q.total, line.perCase)}; reduce it to the maximum or less.' : '${q.cases} ${q.cases == 1 ? 'case' : 'cases'}${q.loose > 0 ? ' + ${q.loose} ${q.loose == 1 ? 'piece' : 'pieces'}' : ''} = ${piecesText(q.total)}';
    return Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: bad ? InaivoColors.brickTint : null, border: Border.all(color: bad ? InaivoColors.brick : InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StoredImage(fileId: line.imageFileId, name: line.name, size: 36, viewable: false), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(describeProduct(line.name, line.perCase, complementary: line.complementary), key: const Key('line-description'), softWrap: true, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${line.code}${line.brand != null ? ' · ${line.brand}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ])),
          IconButton(tooltip: 'Remove ${line.name}', onPressed: widget.onRemove, icon: const Icon(Icons.delete_outline, color: InaivoColors.brick)),
        ]),
        const SizedBox(height: 8),
        _qtyBoxes(line, bad, hint),
        if (widget.editRate && !line.complementary) ...[const SizedBox(height: 8),
          TextField(key: const Key('case-rate-field'), controller: line.rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), textAlign: TextAlign.end, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) { setState(() {}); widget.onChanged(); },
            decoration: deco('Case rate', hint: line.defaultRate == null ? 'Approved price' : 'Approved ${rs(line.defaultRate)}', prefix: '₹ ').copyWith(isDense: true))],
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(line.complementary ? 'Free' : 'Amount', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          Text(est == null ? '—' : rs(est), key: const Key('line-total'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        ]),
      ]));
  }
}

/// Shops show only after something is typed (never the whole customer list); a route narrows the matches and both work together.
class _CustomerPicker extends ConsumerStatefulWidget {
  final Json? value; final ValueChanged<Json?> onChanged;
  const _CustomerPicker({required this.value, required this.onChanged});
  @override ConsumerState<_CustomerPicker> createState() => _CustomerPickerState();
}
class _CustomerPickerState extends ConsumerState<_CustomerPicker> {
  String _q = '', _route = ''; Future<List<Json>>? _f; int _gen = 0;
  late final Future<List<Json>> _routes = ref.read(apiProvider).list('/routes');
  void _search() => _f = _q.isEmpty ? null : ref.read(apiProvider).list('/invoices/lookup/customers', query: {'search': _q, if (_route.isNotEmpty) 'routeId': _route});
  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    if (v != null) return _ShopSummary(shop: v, onChange: () => widget.onChanged(null));
    final routeBox = FutureBuilder<List<Json>>(future: _routes, builder: (c, snap) => DropdownButtonFormField<String>(key: ValueKey('route-$_gen'), initialValue: '', isExpanded: true, decoration: deco('Route', help: snap.hasError ? 'Routes could not be loaded' : null),
      items: [const DropdownMenuItem(value: '', child: Text('All Routes')), for (final r in (snap.data ?? const <Json>[]).where((r) => r['active'] == true)) DropdownMenuItem(value: '${r['id']}', child: Text('${s(r['name'])}${r['code'] != null ? ' (${r['code']})' : ''}', overflow: TextOverflow.ellipsis))],
      onChanged: (x) => setState(() { _route = x ?? ''; _search(); })));
    final clear = OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(110, 44)), onPressed: _q.isEmpty && _route.isEmpty ? null : () => setState(() { _q = ''; _route = ''; _f = null; _gen++; }), icon: const Icon(Icons.restart_alt, size: 18), label: const Text('Clear'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SearchField(key: ValueKey('search-$_gen'), hint: 'Shop, owner, phone or customer ID', onChanged: (t) => setState(() { _q = t; _search(); })),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (c, box) => box.maxWidth >= 560 ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: routeBox), const SizedBox(width: 10), Padding(padding: const EdgeInsets.only(top: 4), child: clear)])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [routeBox, const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: clear)])),
      const SizedBox(height: 8),
      if (_q.isEmpty) const Text('Type a shop name, owner, phone number or customer ID to find a shop.', key: Key('shop-hint'), style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))
      else FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(_search));
        if (!snap.hasData) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
        if (snap.data!.isEmpty) return Padding(padding: const EdgeInsets.all(8), child: Text('No shop matches${_route.isNotEmpty ? ' on this route' : ''}.', style: const TextStyle(color: InaivoColors.inkMuted)));
        return Column(children: [for (final h in snap.data!) InkWell(key: ValueKey('shop-${h['id']}'), onTap: () => widget.onChanged(h), child: Padding(padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(h['shopName']), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text([h['ownerName'], h['phone'], h['customerCode'], h['routeName']].where((x) => x != null && '$x'.isNotEmpty).join(' · '), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ]))])))]);
      }),
    ]);
  }
}

/// The chosen shop: every fact on its own full-width line, so a long name or ID wraps normally. (The old layout put a theme-wide-minimum "Change" button in a Row next to the
/// name; the button took all the width and left the name a few pixels, one letter per line.)
class _ShopSummary extends StatelessWidget {
  final Json shop; final VoidCallback onChange;
  const _ShopSummary({required this.shop, required this.onChange});
  Widget _fact(String label, String? value) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(width: 118, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
    Expanded(child: Text(value == null || value.isEmpty ? 'Not recorded' : value, softWrap: true, style: const TextStyle(fontWeight: FontWeight.w600)))]));
  @override
  Widget build(BuildContext context) {
    final route = shop['routeName'] == null ? null : '${shop['routeName']}${shop['routeCode'] != null ? ' (${shop['routeCode']})' : ''}';
    return Container(key: const Key('shop-summary'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint.withValues(alpha: .45), borderRadius: BorderRadius.circular(10), border: Border.all(color: InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(s(shop['shopName']), softWrap: true, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)), const SizedBox(height: 8),
        _fact('Contact / owner', shop['ownerName'] as String?), _fact('Phone', shop['phone'] as String?), _fact('Customer ID', shop['customerCode'] as String?), _fact('Route', route),
        Align(alignment: Alignment.centerLeft, child: OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: onChange, child: const Text('Change shop'))),
      ]));
  }
}

/// The active vehicles in a searchable list (plus "No vehicle"). The choice is saved as the vehicle number printed on the invoice; a number typed on an older draft stays selectable.
class _VehiclePicker extends ConsumerStatefulWidget {
  final TextEditingController controller; final VoidCallback onChanged;
  const _VehiclePicker({required this.controller, required this.onChanged});
  @override ConsumerState<_VehiclePicker> createState() => _VehiclePickerState();
}
class _VehiclePickerState extends ConsumerState<_VehiclePicker> {
  late final Future<List<Json>> _f = ref.read(apiProvider).list('/inventory/vehicles');
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
    final active = [for (final v in snap.data ?? const <Json>[]) if (v['active'] == true) v], value = widget.controller.text.trim();
    final known = active.where((v) => s(v['registrationNumber']) == value).toList();
    final label = value.isEmpty ? 'No vehicle' : (known.isNotEmpty ? '${s(known.first['registrationNumber'])} · ${s(known.first['vehicleName'])}' : value);
    return InkWell(key: const Key('vehicle-field'), borderRadius: BorderRadius.circular(8), onTap: () async {
      final pick = await showModalBottomSheet<String>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _VehicleSheet(vehicles: active, current: value, failed: snap.hasError));
      if (pick != null) { setState(() => widget.controller.text = pick); widget.onChanged(); }
    }, child: InputDecorator(decoration: deco('Vehicle', help: snap.hasError ? 'Vehicles could not be loaded. Optional; printed on the invoice.' : 'Optional. Printed on the invoice.').copyWith(suffixIcon: const Icon(Icons.arrow_drop_down)), child: Text(label, softWrap: true)));
  });
}

class _VehicleSheet extends StatefulWidget {
  final List<Json> vehicles; final String current; final bool failed;
  const _VehicleSheet({required this.vehicles, required this.current, required this.failed});
  @override State<_VehicleSheet> createState() => _VehicleSheetState();
}
class _VehicleSheetState extends State<_VehicleSheet> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final needle = _q.trim().toLowerCase(), shown = widget.vehicles.where((v) => needle.isEmpty || s(v['registrationNumber']).toLowerCase().contains(needle) || s(v['vehicleName']).toLowerCase().contains(needle)).toList();
    final unknown = widget.current.isNotEmpty && !widget.vehicles.any((v) => s(v['registrationNumber']) == widget.current);
    return Padding(padding: EdgeInsets.only(left: 16, right: 16, bottom: MediaQuery.viewInsetsOf(context).bottom + 16), child: SizedBox(height: MediaQuery.sizeOf(context).height * .6, child: Column(children: [
      TextField(key: const Key('vehicle-search'), autofocus: false, decoration: const InputDecoration(hintText: 'Search vehicle number or name', prefixIcon: Icon(Icons.search), isDense: true), onChanged: (t) => setState(() => _q = t)),
      const SizedBox(height: 8),
      Expanded(child: ListView(children: [
        ListTile(key: const Key('vehicle-none'), title: const Text('No vehicle'), selected: widget.current.isEmpty, onTap: () => Navigator.pop(context, '')),
        if (unknown) ListTile(title: Text(widget.current), subtitle: const Text('Entered earlier'), selected: true, onTap: () => Navigator.pop(context, widget.current)),
        for (final v in shown) ListTile(key: ValueKey('vehicle-${v['id']}'), title: Text(s(v['registrationNumber'])), subtitle: Text(s(v['vehicleName'])), selected: s(v['registrationNumber']) == widget.current, onTap: () => Navigator.pop(context, s(v['registrationNumber']))),
        if (shown.isEmpty && !widget.failed) const Padding(padding: EdgeInsets.all(12), child: Text('No vehicle matches.', style: TextStyle(color: InaivoColors.inkMuted))),
        if (widget.failed) const Padding(padding: EdgeInsets.all(12), child: Text('Vehicles could not be loaded.', style: TextStyle(color: InaivoColors.brick))),
      ])),
    ])));
  }
}
