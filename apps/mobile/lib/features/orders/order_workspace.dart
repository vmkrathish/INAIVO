import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import '../catalogue/product_filters.dart';
import 'package:flutter/physics.dart' show Simulation;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../invoices/product_carousel.dart' show ProductCarousel, orderCatalogueProvider, wholeOrderCatalogue;
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';
import '../../data/auth_repository.dart';
import 'cart_store.dart';
import 'create_bill_parts.dart';
import 'quantity_card.dart';
import 'order_prep.dart';
import 'orders_screens.dart' show fullProductName;

/// The ordering workspace shared by Create Bill (staff and salesmen choose the customer) and the customer's own Shop.
/// 1 Customer (staff only) → 2 Select products (any number, at once) → 3 Quantities in one list → 4 Review and Submit Order.
/// Every price on screen is the server's (POST /orders/quote); nothing is calculated here. Submitting creates an ORDER in SUBMITTED state through POST /orders: no invoice, no payment,
/// no vehicle, no stock reserved or deducted. A customer's identity is the signed-in session, never a field.
class ShopScreen extends ConsumerStatefulWidget {
  /// Staff and salesmen placing an order on a customer's behalf (only while order preparation is switched on).
  final bool forCustomer;
  /// Create Bill opened from a customer's profile: the customer to preselect (and the code to look them up by). The server's own customer search must offer them to this user.
  final String? preselectId, preselectQuery;
  const ShopScreen({super.key, this.forCustomer = false, this.preselectId, this.preselectQuery});
  @override ConsumerState<ShopScreen> createState() => _ShopState();
}

class _Sel { Json product; final TextEditingController cases = TextEditingController(), loose = TextEditingController(); _Sel(this.product); void dispose() { cases.dispose(); loose.dispose(); } }

class _ShopState extends ConsumerState<ShopScreen> {
  String? _customer; Json? _picked, _done;
  String _q = ''; ProductFilters _filters = ProductFilters.none; final _notes = TextEditingController(); String? _error; bool _busy = false; String _key = newKey();
  final _sel = <String, _Sel>{};   // insertion order = the order the person selected them
  String? _notice; String _quoteSig = ''; Json? _quote; final _reviewKey = GlobalKey();
  Json? _draft; String _dkey = newKey(); List<Json> _drafts = const []; bool _draftBusy = false;   // the ORDER draft being edited (id, rev) and the creator's saved drafts
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDrafts());
    if (!widget.forCustomer) { WidgetsBinding.instance.addPostFrameCallback((_) => _restore()); }
    if (widget.forCustomer && widget.preselectId != null && (widget.preselectQuery ?? '').length >= kMinSearch) { WidgetsBinding.instance.addPostFrameCallback((_) => _preselect()); }
  }
  Future<void> _preselect() async {
    try {
      final r = await ref.read(apiProvider).list('/orders/customer-picker', query: {'search': widget.preselectQuery!, 'limit': '$kSearchLimit'});
      final hit = r.where((c) => '${c['id']}' == widget.preselectId).toList();
      if (!mounted || _picked != null) return;
      setState(() { if (hit.isNotEmpty) { _picked = hit.first; _customer = '${hit.first['id']}'; _key = newKey(); } else { _notice = 'That customer cannot be selected here. Only active customers you are allowed to order for are listed, so search for another or ask the office.'; } });
    } catch (_) {/* the search box is still there */}
  }
  String get _me => ref.read(authUserProvider)?.id ?? '';
  Future<void> _restore() async {
    final saved = await ref.read(cartStoreProvider).read(_me);
    if (!mounted || _sel.isNotEmpty || saved.isEmpty) return;
    setState(() { for (final r in saved) { final p = Map<String, dynamic>.from(r['product'] as Map); final x = _Sel(p); x.cases.text = '${r['cases'] ?? ''}'; x.loose.text = '${r['loose'] ?? ''}'; _sel['${p['productId']}'] = x; } });
  }
  void _persist() { if (!widget.forCustomer) { ref.read(cartStoreProvider).write(_me, [for (final x in _sel.values) {'product': x.product, 'cases': x.cases.text, 'loose': x.loose.text}]); } }
  @override void dispose() { _notes.dispose(); for (final v in _sel.values) { v.dispose(); } super.dispose(); }

  ({int? per, Json? caseU, Json? pieceU, int? limit}) _units(Json p) {
    Json? caseU, pieceU;
    for (final x in rows(p['units'])) { if (x['unitCode'] == 'PIECE') { pieceU = x; } else { caseU ??= x; } }
    final per = (caseU?['pieceQuantity'] as num?)?.toInt() ?? (p['casePieces'] as num?)?.toInt();
    return (per: caseU != null && per != null && per > 0 ? per : null, caseU: caseU, pieceU: pieceU, limit: (p['orderablePieces'] as num?)?.toInt());
  }
  /// null when the quantity can be ordered, otherwise the reason (shown under the product).
  String? _problem(_Sel x) {
    final u = _units(x.product), p = stockError(x.cases.text, x.loose.text, u.per, u.limit) ?? checkQty(x.cases.text, x.loose.text, u.per, u.limit);
    if (p != null) return p;
    final n = normalizeQty(x.cases.text, x.loose.text, u.per);
    if (n != null && n.loose > 0 && u.pieceU == null) return 'Loose pieces cannot be ordered for this product';
    return null;
  }
  int _stockRead = 0;
  List<Json> _items() {
    final out = <Json>[];
    for (final x in _sel.values) {
      if (_problem(x) != null) continue;
      final u = _units(x.product), n = normalizeQty(x.cases.text, x.loose.text, u.per)!;
      if (u.caseU != null && n.cases > 0) out.add({'productId': '${x.product['productId']}', 'packagingOptionId': '${u.caseU!['id']}', 'quantity': n.cases});
      if (u.pieceU != null && n.loose > 0) out.add({'productId': '${x.product['productId']}', 'packagingOptionId': '${u.pieceU!['id']}', 'quantity': n.loose});
    }
    return out;
  }
  void _toggle(Json p) {
    final id = '${p['productId']}';
    setState(() { _error = null; _key = newKey(); if (_sel.containsKey(id)) { _sel.remove(id)!.dispose(); } else { _sel[id] = _Sel(p); } });
    _persist();
  }
  void _changed() { setState(() { _error = null; _key = newKey(); }); _persist(); }
  void _onQuote(String sig, Json q) { if (mounted) setState(() { _quoteSig = sig; _quote = q; }); }
  /// The server's line total for one product (its case and piece lines added together), or null while the quote is not current.
  String? _rowTotal(String productId, String sig) {
    if (_quote == null || _quoteSig != sig) return null;
    num sum = 0; var any = false;
    for (final l in ((_quote!['lines'] as List?) ?? const [])) { if (l is Map && '${l['productId']}' == productId && l['lineTotal'] != null) { sum += num.tryParse('${l['lineTotal']}') ?? 0; any = true; } }
    return any ? money(sum.toStringAsFixed(2)) : null;
  }


  // ── Order drafts: saved carts on the server (POST /order-drafts). A draft is not an order: no invoice, payment, reservation or stock movement exists until it is submitted.
  Future<void> _loadDrafts() async {
    try { final r = await ref.read(apiProvider).list('/order-drafts', query: {'status': 'DRAFT'}); if (mounted) setState(() => _drafts = r); } catch (_) {/* the list is optional */}
  }
  Map<String, dynamic> _draftBody() => {if (widget.forCustomer && _customer != null) 'customerId': _customer, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': _items()};
  /// Saves the cart as a draft (creates it, or updates the open one by its revision). Returns false when nothing was saved.
  Future<bool> _saveDraft() async {
    // Never save a cart with a product silently left out: a typed quantity that cannot be accepted stops the save and says why.
    for (final x in _sel.values) { final p = _problem(x); if (p != null && (x.cases.text.isNotEmpty || x.loose.text.isNotEmpty)) { setState(() => _error = '${s(x.product['name'])}: $p'); return false; } }
    if (_items().isEmpty) { setState(() => _error = 'Enter a quantity for at least one product before saving a draft.'); return false; }
    for (final x in _sel.values) { final p = _problem(x); if (p != null) { setState(() => _error = '${s(x.product['name'])}: $p'); return false; } }
    if (_draftBusy) return false;
    setState(() { _draftBusy = true; _error = null; });
    try {
      final api = ref.read(apiProvider);
      final d = (_draft == null ? await api.postWith('/order-drafts', _draftBody(), headers: {'Idempotency-Key': _dkey}) : await api.put('/order-drafts/${_draft!['id']}', {..._draftBody(), 'rev': _draft!['rev']})) as Json;
      if (mounted) setState(() => _draft = {'id': d['id'], 'rev': d['rev'], 'savedAt': DateTime.now().toIso8601String()});
      await _loadDrafts();
      return true;
    } catch (e) { if (mounted) setState(() => _error = ApiFailure.from(e).code == 'STALE_DRAFT' ? 'This draft was changed somewhere else. Reopen it from the list to see the latest.' : failureText(e)); return false; }
    finally { if (mounted) setState(() => _draftBusy = false); }
  }
  Future<void> _openDraft(String id) async {
    try {
      final api = ref.read(apiProvider);
      final d = await api.get('/order-drafts/$id') as Json;
      final all = await wholeOrderCatalogue(api);
      final byId = {for (final p in all) '${p['productId']}': p};
      if (!mounted) return;
      setState(() {
        for (final v in _sel.values) { v.dispose(); }
        _sel.clear(); _error = null; _done = null; _key = newKey();
        for (final l in rows(d['lines'])) {
          final p = byId['${l['productId']}']; if (p == null) { continue; }
          final x = _sel.putIfAbsent('${p['productId']}', () => _Sel(p));
          Json? unit; for (final u in rows(p['units'])) { if ('${u['id']}' == '${l['packagingOptionId']}') { unit = u; } }
          if (unit?['unitCode'] == 'PIECE') { x.loose.text = '${l['quantity']}'; } else { x.cases.text = '${l['quantity']}'; }
        }
        _notes.text = (d['notes'] as String?) ?? '';
        if (widget.forCustomer && d['customerId'] != null) { _picked = {'id': d['customerId'], 'shopName': d['shopName'], 'customerCode': d['customerCode']}; _customer = '${d['customerId']}'; } else if (widget.forCustomer) { _picked = null; _customer = null; }
        _draft = {'id': d['id'], 'rev': d['rev'], 'savedAt': d['updatedAt'], 'blocker': d['blocker']};
      });
      _persist();
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); }
  }
  Future<void> _discardDraft(String id) async {
    try {
      await ref.read(apiProvider).delete('/order-drafts/$id');
      if (mounted && _draft?['id'] == id) { setState(() { _draft = null; _dkey = newKey(); }); }
      await _loadDrafts();
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); }
  }

  Future<void> _place() async {
    if (widget.forCustomer && _customer == null) { setState(() => _error = 'Choose the customer this order is for.'); return; }
    if (_sel.isEmpty) { setState(() => _error = 'Select at least one product.'); return; }
    for (final x in _sel.values) { final p = _problem(x); if (p != null) { setState(() => _error = '${s(x.product['name'])}: $p'); return; } }
    if (widget.forCustomer) {   // staff never bill a product without an approved price (same rule as New order)
      for (final x in _sel.values) { if (x.product['priced'] == false) { setState(() => _error = '${s(x.product['name'])} has no approved price yet. Remove it, or have its price approved, before submitting.'); return; } }
    }
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final api = ref.read(apiProvider);
      final Json o;
      if (_draft != null) {   // an open draft is saved at its latest edit, then that revision is submitted: one order per draft, however often this is pressed
        final d = await api.put('/order-drafts/${_draft!['id']}', {..._draftBody(), 'rev': _draft!['rev']}) as Json;
        o = await api.post('/order-drafts/${d['id']}/submit', {'rev': d['rev']}) as Json;
        _draft = null; _dkey = newKey();
      } else {
        o = await api.postWith('/orders', {if (widget.forCustomer) 'customerId': _customer, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': _items()}, headers: {'Idempotency-Key': _key}) as Json;
      }
      for (final v in _sel.values) { v.dispose(); }
      _sel.clear(); _key = newKey(); _notes.clear(); _quote = null; _persist(); _loadDrafts();
      if (mounted) { notify(context, 'Order ${o['orderNumber']} submitted'); setState(() => _done = o); }
    } catch (e) {   // any other failure keeps the same key, so a retry can never create a second order; only a key the server saw with DIFFERENT items is replaced
      final code = ApiFailure.from(e).code;
      if (code == 'INSUFFICIENT_STOCK' || code == 'OUT_OF_STOCK') { await _reloadStock(); }
      if (mounted) setState(() { if (code == 'IDEMPOTENCY_KEY_REUSED') { _key = newKey(); _error = 'This order was already sent with different items. Check the cart and submit it again as a new order.'; } else { _error = failureText(e); } });
    }
    finally { if (mounted) setState(() => _busy = false); }
  }

  /// Stock moved after the cart was filled: read it again so each card shows what is available now. Typed quantities are never changed.
  Future<void> _reloadStock() async {
    try {
      final byId = {for (final p in await wholeOrderCatalogue(ref.read(apiProvider))) '${p['productId']}': p};
      if (mounted && widget.forCustomer) ref.invalidate(orderCatalogueProvider);
      if (mounted) setState(() { for (final e in _sel.entries) { e.value.product = byId[e.key] ?? e.value.product; } _stockRead++; });
    } catch (_) {/* the server's message is still shown */}
  }

  Widget _steps(int at) {
    final names = widget.forCustomer ? const ['Customer', 'Products', 'Quantities', 'Review & submit'] : const ['Products', 'Quantities', 'Review & submit'];
    return Wrap(key: const Key('order-steps'), spacing: 8, runSpacing: 6, children: [for (var i = 0; i < names.length; i++)
      Chip(visualDensity: VisualDensity.compact, avatar: CircleAvatar(radius: 10, backgroundColor: i <= at ? InaivoColors.forest : InaivoColors.sunk, child: Text('${i + 1}', style: TextStyle(fontSize: 11, color: i <= at ? Colors.white : InaivoColors.inkMuted))),
        label: Text(names[i], style: TextStyle(fontWeight: i == at ? FontWeight.w700 : FontWeight.w500)), side: BorderSide(color: i == at ? InaivoColors.forest : InaivoColors.line))]);
  }

  @override
  Widget build(BuildContext context) {
    final fc = widget.forCustomer, title = fc ? 'Create Bill' : 'Shop';
    final sub = fc ? 'Choose the customer, select the products, enter quantities and submit the order. It goes to the agency for review; nothing is invoiced or deducted from stock here.'
      : 'Select the products you need, set the quantities and submit your order. The agency reviews it and keeps the stock for you once it is approved.';
    if (_done != null) {
      return PageScaffold(title: title, subtitle: sub, child: OrderSubmittedCard(order: _done!, anotherLabel: fc ? 'Create another' : 'Order more', myOrders: !fc,
        onAnother: () => setState(() { _done = null; _picked = null; _customer = null; _key = newKey(); })));
    }
    final items = _items(), allValid = _sel.isNotEmpty && _sel.values.every((x) => _problem(x) == null);
    final typedInvalid = _sel.values.any((x) => (x.cases.text.isNotEmpty || x.loose.text.isNotEmpty) && _problem(x) != null);   // amounts are hidden rather than shown for part of the cart
    final sig = QuoteSummary.sigOf(fc ? _customer : null, fc && _customer == null, items), phone = Screen.isPhone(MediaQuery.sizeOf(context).width), current = !typedInvalid && _quote != null && _quoteSig == sig;
    final at = fc ? (_customer == null ? 0 : _sel.isEmpty ? 1 : !allValid ? 2 : 3) : (_sel.isEmpty ? 0 : !allValid ? 1 : 2);
    final page = PageScaffold(title: title, subtitle: sub, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _steps(at), const SizedBox(height: 12),
      if (_drafts.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: SectionCard(title: 'Your drafts', child: Column(key: const Key('draft-list'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final d in _drafts) Padding(key: Key('draft-row-${d['id']}'), padding: const EdgeInsets.symmetric(vertical: 4), child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          ConstrainedBox(constraints: const BoxConstraints(minWidth: 160), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${d['shopName'] ?? 'No shop chosen'} · ${d['lineCount']} lines · ${d['pieces']} pcs', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (d['blocker'] is Map) Text('Cannot be submitted now: ${(d['blocker'] as Map)['message']}', key: Key('draft-row-blocker-${d['id']}'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12))])),
          OutlinedButton(key: Key('open-draft-${d['id']}'), style: OutlinedButton.styleFrom(minimumSize: const Size(88, 40)), onPressed: () => _openDraft('${d['id']}'), child: const Text('Open')),
          TextButton(key: Key('discard-draft-${d['id']}'), style: TextButton.styleFrom(minimumSize: const Size(72, 40)), onPressed: () => _discardDraft('${d['id']}'), child: const Text('Discard'))]))]))),
      if (_draft?['blocker'] is Map) Padding(padding: const EdgeInsets.only(bottom: 12), child: Container(key: const Key('draft-blocker'), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFFDEBD3), borderRadius: BorderRadius.circular(8)),
        child: Text('This draft cannot be submitted right now. ${(_draft!['blocker'] as Map)['message']}'))),
      if (_draft != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Container(key: const Key('draft-banner'), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(8)),
        child: const Text('Editing a saved draft. It is still a draft: Submit Order sends it to the agency; nothing is invoiced, paid or taken from stock.'))),
      if (fc) ...[CustomerSearchField(selected: _picked, onChanged: (c) => setState(() { _picked = c; _customer = c == null ? null : '${c['id']}'; _key = newKey(); _notice = null; })),
        if (_notice != null && _picked == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_notice!, key: const Key('preselect-notice'), style: const TextStyle(color: InaivoColors.brick))), const SizedBox(height: 12)],
      SectionCard(title: 'Select products', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_sel.isEmpty ? 'Choose as many products as you need, then enter quantities.' : '${_sel.length} selected. Choose more, or enter quantities below.', key: const Key('select-hint'), style: const TextStyle(color: InaivoColors.inkMuted)),
        const SizedBox(height: 8),
        // Create Bill uses the same product cards as Edit order (whole catalogue, searched and filtered on the device); the customer's Shop searches on the server.
        if (fc) ProductCarousel(source: orderCatalogueProvider, selectOnce: true, isSelected: _sel.containsKey, onSelect: (h) { _toggle(h['raw'] as Map<String, dynamic>); return null; })
        else ...[
          SearchField(hint: 'Search by product name, code or brand', onChanged: (v) => setState(() => _q = v)), const SizedBox(height: 8),
          _Catalogue(key: ValueKey('$_q#$_stockRead'), search: _q, filters: _filters, onFilters: (f) => setState(() => _filters = f), selected: _sel.keys.toSet(), onToggle: _toggle),
        ],
      ])),
      const SizedBox(height: 16),
      SectionCard(title: 'Quantities', child: _sel.isEmpty
        ? const Text('Nothing selected yet. Select products above.', key: Key('cart-empty'), style: TextStyle(color: InaivoColors.inkMuted))
        : Column(key: const Key('cart-table'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final e in _sel.entries) _CartRow(key: ValueKey(e.key), sel: e.value, units: _units(e.value.product), problem: _problem(e.value), lineTotal: _rowTotal(e.key, sig), onChanged: _changed, onRemove: () => _toggle(e.value.product))])),
      const SizedBox(height: 16),
      KeyedSubtree(key: _reviewKey, child: SectionCard(title: fc ? 'Review order' : 'Review your cart', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_sel.isEmpty) const Text('Select products to build the order.', style: TextStyle(color: InaivoColors.inkMuted))
        else if (typedInvalid) const Text('Fix the quantities marked above to see the amounts.', key: Key('quote-blocked'), style: TextStyle(color: InaivoColors.brick))
        else if (items.isEmpty) Text('Enter a quantity for each selected product to see the amounts.', key: const Key('quote-wait'), style: TextStyle(color: InaivoColors.inkMuted))
        else QuoteSummary(items: items, customerId: fc ? _customer : null, needsCustomer: fc && _customer == null, onQuote: _onQuote),
        const SizedBox(height: 8), TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note for the agency (optional)')),
        Text(fc ? 'The order goes to the agency for review like any customer order. No invoice is made and no stock is kept or deducted until the agency approves it.' : 'The agency reviews your order and keeps the stock for you once it is approved. You pay only after delivery, as agreed with the agency.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, key: const Key('order-error'), style: const TextStyle(color: InaivoColors.brick))),
        const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(180, 48)), onPressed: _busy || _sel.isEmpty || _draft?['blocker'] is Map ? null : _place, icon: const Icon(Icons.check), label: Text(_busy ? 'Submitting…' : 'Submit Order'))),
        const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: OutlinedButton(key: const Key('save-draft'), style: OutlinedButton.styleFrom(minimumSize: const Size(180, 44)), onPressed: _busy || _draftBusy || _sel.isEmpty ? null : () async { if (await _saveDraft() && mounted) { notify(context, 'Draft saved'); } }, child: Text(_draft == null ? 'Save as draft' : 'Save draft'))),
      ])),),
      if (phone && _sel.isNotEmpty) const SizedBox(height: 84),   // room so the sticky bar never covers the last field
    ]));
    if (!(phone && _sel.isNotEmpty)) return page;
    return Stack(fit: StackFit.expand, children: [page, Positioned(left: 0, right: 0, bottom: 0, child: _StickyCart(
      products: _sel.length, ready: allValid, amount: current ? _quote!['finalAmount'] ?? _quote!['subtotal'] : null, pieces: current ? _quote!['totalPieces'] : null,
      busy: _busy, onReview: () { final c = _reviewKey.currentContext; if (c != null) { Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250), curve: Curves.easeOut); } }))]);
  }
}

/// A compact cart summary pinned to the bottom of a phone screen: how many products are selected, the server's amount once it has priced them, and a way to jump to the review.
class _StickyCart extends StatelessWidget {
  final int products; final bool ready, busy; final Object? amount, pieces; final VoidCallback onReview;
  const _StickyCart({required this.products, required this.ready, required this.busy, required this.amount, required this.pieces, required this.onReview});
  @override
  Widget build(BuildContext context) => Material(key: const Key('sticky-cart'), elevation: 8, color: Colors.white, child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: Row(children: [
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('$products ${products == 1 ? 'product' : 'products'} in cart', key: const Key('sticky-count'), style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(amount != null ? 'Amount ${money(amount)}${pieces != null ? ' · ${piecesText(n(pieces))}' : ''}' : ready ? 'Pricing…' : 'Enter quantities', key: const Key('sticky-amount'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
    ])),
    FilledButton(key: const Key('sticky-review'), style: FilledButton.styleFrom(minimumSize: const Size(0, 48), visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.padded), onPressed: busy ? null : onReview, child: const Text('Review & submit')),
  ]))));
}

class _CartRow extends StatelessWidget {
  final _Sel sel; final ({int? per, Json? caseU, Json? pieceU, int? limit}) units; final String? problem, lineTotal; final VoidCallback onChanged, onRemove;
  const _CartRow({super.key, required this.sel, required this.units, required this.problem, this.lineTotal, required this.onChanged, required this.onRemove});
  @override
  Widget build(BuildContext context) {
    final p = sel.product, id = '${p['productId']}', total = totalFor(sel.cases.text, sel.loose.text, units.per) ?? 0;
    final untouched = sel.cases.text.isEmpty && sel.loose.text.isEmpty;
    return QuantityCard(key: Key('cart-row-$id'), id: id, name: fullProductName(p), code: s(p['productCode']), imageFileId: p['imageFileId'] as String?, perCase: units.per, available: units.limit,
      amount: lineTotal == null ? null : Text(lineTotal!, key: Key('row-total-$id'), style: const TextStyle(fontWeight: FontWeight.w700)),
      removeKey: Key('remove-$id'), removeTip: 'Remove ${s(p['name'])}', onRemove: onRemove, total: total,
      error: problem != null && !untouched ? problem : null,
      child: QtyFields(cases: sel.cases, loose: sel.loose, perCase: units.per, casesDisabled: units.caseU == null, looseDisabled: units.pieceU == null, hideSummary: true, strict: true, onChanged: onChanged));
  }
}

class _Catalogue extends ConsumerStatefulWidget {
  final String search; final ProductFilters filters; final ValueChanged<ProductFilters> onFilters; final Set<String> selected; final void Function(Json product) onToggle;
  const _Catalogue({super.key, required this.search, required this.filters, required this.onFilters, required this.selected, required this.onToggle});
  @override ConsumerState<_Catalogue> createState() => _CatalogueState();
}
class _CatalogueState extends ConsumerState<_Catalogue> {
  final _scroll = ScrollController();
  @override void dispose() { _scroll.dispose(); super.dispose(); }
  late Future<List<Json>> _f = _go();
  Future<List<Json>> _go() => ref.read(apiProvider).list('/orders/catalogue', query: {'search': widget.search, 'inStockOnly': 'false'});
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _go(); }));
    if (!snap.hasData) return const LoadingPanel();
    if (snap.data!.isEmpty) return const EmptyState(title: 'No products found', icon: Icons.search_off);
    final items = filterProducts(snap.data!, widget.filters);
    final bar = QuickFilters(products: snap.data!, value: widget.filters, onChanged: widget.onFilters);
    if (items.isEmpty) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bar, const EmptyState(title: 'No products found', icon: Icons.search_off)]);
    // One row that scrolls sideways (touch, trackpad and mouse drag), snapping to cards without blocking free scrolling.
    // Laid out like Create Bill: a count with arrows, then cards that are only as tall as their content.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bar,
      Row(children: [
        Expanded(child: Text('${items.length} ${items.length == 1 ? 'product' : 'products'} · swipe sideways', key: const Key('product-count'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        IconButton(tooltip: 'Scroll products left', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
        IconButton(tooltip: 'Scroll products right', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
      ]),
      LayoutBuilder(builder: (c, box) {
        final cardW = math.min(236.0, box.maxWidth * .74), extent = cardW + 12;
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus}),
          child: Scrollbar(controller: _scroll, child: SingleChildScrollView(
            key: const Key('product-scroller'), controller: _scroll, scrollDirection: Axis.horizontal, physics: _SnapPhysics(extent), padding: const EdgeInsets.only(bottom: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final p in items) Padding(padding: const EdgeInsets.only(right: 12), child: SizedBox(width: cardW,
              child: ProductPickCard(key: ValueKey('${p['productId']}'), p: p, selected: widget.selected.contains('${p['productId']}'), onToggle: () => widget.onToggle(p))))]))));
      })]);
  });

  void _move(int dir) {
    if (!_scroll.hasClients) return;
    final to = (_scroll.offset + dir * _scroll.position.viewportDimension * .8).clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }
}

/// Settles on a card edge after a fling, but any position can still be reached by dragging slowly.
class _SnapPhysics extends ScrollPhysics {
  final double extent;
  const _SnapPhysics(this.extent, {super.parent});
  @override _SnapPhysics applyTo(ScrollPhysics? ancestor) => _SnapPhysics(extent, parent: buildParent(ancestor));
  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) || (velocity >= 0 && position.pixels >= position.maxScrollExtent)) return super.createBallisticSimulation(position, velocity);
    final target = ((position.pixels + velocity * 0.12) / extent).roundToDouble() * extent, t = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((t - position.pixels).abs() < 1) return null;
    return ScrollSpringSimulation(spring, position.pixels, t, velocity, tolerance: toleranceFor(position));
  }
}

/// "1,040 cases (12,480 pieces)"; a loose remainder reads "3 cases + 5 pieces (41 pieces)".
String stockText(int pieces, int? per) {
  String n(int x) => x.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  if (per == null || per <= 0) return '${n(pieces)} pieces';
  final c = pieces ~/ per, r = pieces % per;
  return '${n(c)} ${c == 1 ? 'case' : 'cases'}${r > 0 ? ' + ${n(r)} ${r == 1 ? 'piece' : 'pieces'}' : ''}';
}

/// One product in the customer's Shop, laid out like the Create Bill card: picture on the left, name on the right, the facts below and Select at the bottom.
class ProductPickCard extends StatelessWidget {
  final Json p; final bool selected; final VoidCallback onToggle;
  const ProductPickCard({super.key, required this.p, required this.selected, required this.onToggle});
  @override
  Widget build(BuildContext context) {
    final id = '${p['productId']}', units = rows(p['units']), out = p['availability'] == 'OUT_OF_STOCK';
    if (units.isEmpty) return RecordCard(title: fullProductName(p), subtitle: s(p['productCode']), lines: const ['Not available to order yet.']);
    Json? caseU; for (final x in units) { if (x['unitCode'] != 'PIECE') { caseU ??= x; } }
    final price = caseU?['unitPrice'], per = (p['casePieces'] as num?)?.toInt(), pieces = (p['orderablePieces'] as num?)?.toInt(), stock = pieces == null ? null : stockText(pieces, per);
    final scale = MediaQuery.textScalerOf(context);
    Widget fact(String label, String value, {Key? key, double size = 13.5, Color? color, int lines = 1}) => Padding(padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
      ConstrainedBox(constraints: BoxConstraints(minHeight: scale.scale(size) * 1.35 * lines), child: Text(value, key: key, maxLines: lines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: size, height: 1.3, fontWeight: FontWeight.w700, color: color ?? InaivoColors.ink))),
    ]));
    return Container(key: Key('product-card-$id'), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: selected ? InaivoColors.forest : InaivoColors.line, width: selected ? 2 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 56, neutralPlaceholder: true), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ConstrainedBox(constraints: BoxConstraints(minHeight: scale.scale(14) * 2.7), child: Align(alignment: Alignment.bottomLeft, heightFactor: 1, child: Text(s(p['name']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, height: 1.3)))),
            Text(s(p['productCode']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)),
          ])),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: fact('Brand', s(p['brand'], 'No brand'))), const SizedBox(width: 8), Expanded(child: fact('Per case', per == null ? 'No case size' : piecesText(per))),
        ]),
        if (stock != null) fact('Available to order', stock, key: Key('card-stock-$id'), lines: 2),
        if (p['godownPhysicalPieces'] != null) Text('In godown: ${stockText((p['godownPhysicalPieces'] as num).toInt(), per)} · Reserved: ${stockText(((p['godownReservedPieces'] ?? 0) as num).toInt(), per)}', key: Key('card-godown-$id'), maxLines: 2, style: const TextStyle(fontSize: 11, color: InaivoColors.inkMuted)),
        fact('Case price', price != null ? '${money(price)} / case' : 'Price to be confirmed', size: price != null ? 16 : 13.5, color: InaivoColors.forest),
        if (p['availability'] != null) ...[const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: out ? const StatusChip('Out of stock', tone: Tone.bad) : const StatusChip('Available', tone: Tone.good))],
        const SizedBox(height: 10),
        if (selected) FilledButton.icon(key: Key('select-$id'), style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: onToggle, icon: const Icon(Icons.check, size: 18), label: const Text('Selected'))
        else OutlinedButton(key: Key('select-$id'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: out ? null : onToggle, child: const Text('Select')),
      ]));
  }
}
