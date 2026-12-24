import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/physics.dart' show Simulation;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../invoices/product_carousel.dart' show PickBox, wholeOrderCatalogue;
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

class _Sel { final Json product; final TextEditingController cases = TextEditingController(), loose = TextEditingController(); _Sel(this.product); void dispose() { cases.dispose(); loose.dispose(); } }

class _ShopState extends ConsumerState<ShopScreen> {
  String? _customer; Json? _picked, _done;
  String _q = ''; final _notes = TextEditingController(); String? _error; bool _busy = false; String _key = newKey();
  final _sel = <String, _Sel>{};   // insertion order = the order the person selected them
  String? _notice; String _quoteSig = ''; Json? _quote; final _reviewKey = GlobalKey();
  String? _refused;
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
    final u = _units(x.product), p = checkQty(x.cases.text, x.loose.text, u.per, u.limit);
    if (p != null) return p;
    final n = normalizeQty(x.cases.text, x.loose.text, u.per);
    if (n != null && n.loose > 0 && u.pieceU == null) return 'Loose pieces cannot be ordered for this product';
    return null;
  }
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
  /// Create Bill's checkbox: one more case (one piece for a product sold loose only), never past what is available to order. The product keeps a single line.
  String? _addOne(Json p) {
    final id = '${p['productId']}', name = s(p['name']), u = _units(p), x = _sel[id];
    final have = x == null ? 0 : (int.tryParse(x.cases.text) ?? 0) * (u.per ?? 0) + (int.tryParse(x.loose.text) ?? 0), avail = u.limit, step = u.per ?? 1;
    String? why;
    var cases = 0, loose = 0;
    if (p['priced'] == false) {
      why = '$name has no approved price yet.';
    } else if (avail != null && have >= avail) {
      why = avail <= 0 ? '$name: nothing is available to order.' : '$name: all the available stock is already on the bill.';
    } else if (avail != null && have > 0 && avail - have < step) {   // a line is never topped up with a part case
      why = '$name: only ${avail - have} more pieces available, less than a case. Enter loose pieces to add them.';
    } else {   // under a case left: the first tick takes what exists (there is no line to type it on)
      final total = have + (avail == null ? step : math.min<int>(step, avail - have));
      cases = u.per == null ? 0 : total ~/ u.per!;
      loose = u.per == null ? total : total % u.per!;
      if (loose > 0 && u.pieceU == null) why = '$name: less than a full case is available.';
    }
    if (why != null) { setState(() => _refused = why); return why; }
    setState(() {
      _error = null; _refused = null; _key = newKey();
      final line = _sel.putIfAbsent(id, () => _Sel(p));
      line.cases.text = cases > 0 ? '$cases' : ''; line.loose.text = loose > 0 ? '$loose' : '';
    });
    _persist();
    return null;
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
    if (_items().isEmpty) { setState(() => _error = 'Enter a quantity for at least one product before saving a draft.'); return false; }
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
      if (mounted) setState(() { if (ApiFailure.from(e).code == 'IDEMPOTENCY_KEY_REUSED') { _key = newKey(); _error = 'This order was already sent with different items. Check the cart and submit it again as a new order.'; } else { _error = failureText(e); } });
    }
    finally { if (mounted) setState(() => _busy = false); }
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
    final sig = QuoteSummary.sigOf(fc ? _customer : null, fc && _customer == null, items), phone = Screen.isPhone(MediaQuery.sizeOf(context).width), current = _quote != null && _quoteSig == sig;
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
        SearchField(hint: 'Search by product name, code or brand', onChanged: (v) => setState(() => _q = v)), const SizedBox(height: 12),
        if (fc && _refused != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(liveRegion: true, child: Text(_refused!, key: const Key('select-message'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: InaivoColors.brick)))),
        // Create Bill loads the whole catalogue once and filters it here; the customer's Shop searches on the server.
        _Catalogue(key: ValueKey(fc ? 'all' : _q), search: fc ? '' : _q, filter: fc ? _q.trim().toLowerCase() : '', selected: _sel.keys.toSet(), onToggle: _toggle, onAdd: fc ? _addOne : null),
      ])),
      const SizedBox(height: 16),
      SectionCard(title: 'Quantities', child: _sel.isEmpty
        ? const Text('Nothing selected yet. Select products above.', key: Key('cart-empty'), style: TextStyle(color: InaivoColors.inkMuted))
        : Column(key: const Key('cart-table'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final e in _sel.entries) _CartRow(key: ValueKey(e.key), sel: e.value, units: _units(e.value.product), problem: _problem(e.value), lineTotal: _rowTotal(e.key, sig), onChanged: _changed, onRemove: () => _toggle(e.value.product))])),
      const SizedBox(height: 16),
      KeyedSubtree(key: _reviewKey, child: SectionCard(title: fc ? 'Review order' : 'Review your cart', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_sel.isEmpty) const Text('Select products to build the order.', style: TextStyle(color: InaivoColors.inkMuted))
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
    final p = sel.product, id = '${p['productId']}', total = problem == null ? (normalizeQty(sel.cases.text, sel.loose.text, units.per)?.total ?? 0) : 0;
    final untouched = sel.cases.text.isEmpty && sel.loose.text.isEmpty;
    return Padding(padding: const EdgeInsets.only(bottom: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 44, viewable: false), const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(fullProductName(p), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${s(p['productCode'])} · ${units.per != null ? '${units.per} pieces / case' : 'pieces only'}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
        if (lineTotal != null) Padding(padding: const EdgeInsets.only(right: 6), child: Text(lineTotal!, key: Key('row-total-$id'), style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton(key: Key('remove-$id'), tooltip: 'Remove ${s(p['name'])}', icon: const Icon(Icons.delete_outline), onPressed: onRemove)]),
      const SizedBox(height: 8),
      QtyFields(cases: sel.cases, loose: sel.loose, perCase: units.per, available: units.limit, where: 'to order', casesDisabled: units.caseU == null, looseDisabled: units.pieceU == null, hideSummary: true, onChanged: onChanged,
        casesLabel: 'Cases of ${s(p['name'])}', looseLabel: 'Loose pieces of ${s(p['name'])}'),
      Padding(padding: const EdgeInsets.only(top: 4), child: Text(problem != null && !untouched ? problem! : total > 0 ? '${piecesText(total)} in total' : 'Enter cases or loose pieces', key: Key('row-note-$id'),
        style: TextStyle(color: problem != null && !untouched ? InaivoColors.brick : InaivoColors.inkMuted, fontSize: 12.5))),
    ]));
  }
}

class _Catalogue extends ConsumerStatefulWidget {
  final String search, filter; final Set<String> selected; final void Function(Json product) onToggle; final String? Function(Json product)? onAdd;
  const _Catalogue({super.key, required this.search, required this.filter, required this.selected, required this.onToggle, this.onAdd});
  @override ConsumerState<_Catalogue> createState() => _CatalogueState();
}
class _CatalogueState extends ConsumerState<_Catalogue> {
  final _scroll = ScrollController();
  @override void dispose() { _scroll.dispose(); super.dispose(); }
  late Future<List<Json>> _f = _go();
  Future<List<Json>> _go() => widget.onAdd != null ? wholeOrderCatalogue(ref.read(apiProvider)) : ref.read(apiProvider).list('/orders/catalogue', query: {'search': widget.search, 'inStockOnly': 'false'});
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = _go()));
    if (!snap.hasData) return const LoadingPanel();
    if (snap.data!.isEmpty) return const EmptyState(title: 'No products found', icon: Icons.search_off);
    final items = [for (final p in snap.data!) if (widget.filter.isEmpty || [p['name'], p['productCode'], p['brand']].any((v) => '${v ?? ''}'.toLowerCase().contains(widget.filter))) p];
    if (items.isEmpty) return const EmptyState(title: 'No products found', icon: Icons.search_off);
    // One row that scrolls sideways (touch, trackpad and mouse drag), snapping to cards without blocking free scrolling.
    return LayoutBuilder(builder: (c, box) {
      final cardW = box.maxWidth < 600 ? (box.maxWidth * 0.72).clamp(200.0, 250.0) : 240.0, extent = cardW + 12;
      return ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus}),
        child: SizedBox(height: widget.onAdd != null ? 440 : 419, child: Scrollbar(controller: _scroll, child: ListView.separated(
          key: const Key('product-scroller'), controller: _scroll, scrollDirection: Axis.horizontal, physics: _SnapPhysics(extent), padding: const EdgeInsets.only(bottom: 14),
          itemCount: items.length, separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (c, i) { final p = items[i]; return SizedBox(width: cardW, child: ProductPickCard(key: ValueKey('${p['productId']}'), p: p, selected: widget.selected.contains('${p['productId']}'), onToggle: () => widget.onToggle(p), onAdd: widget.onAdd == null ? null : () => widget.onAdd!(p))); }))));
    });
  });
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
  return '${n(c)} ${c == 1 ? 'case' : 'cases'}${r > 0 ? ' + ${n(r)} ${r == 1 ? 'piece' : 'pieces'}' : ''} (${n(pieces)} pieces)';
}

/// One product in the catalogue: picture, name, code, approved price per case, pieces per case, availability and a Select toggle. Selecting never asks for a quantity.
class ProductPickCard extends StatelessWidget {
  final Json p; final bool selected; final VoidCallback onToggle; final String? Function()? onAdd;
  const ProductPickCard({super.key, required this.p, required this.selected, required this.onToggle, this.onAdd});
  @override
  Widget build(BuildContext context) {
    final id = '${p['productId']}', units = rows(p['units']), out = p['availability'] == 'OUT_OF_STOCK';
    if (units.isEmpty) return RecordCard(title: fullProductName(p), subtitle: s(p['productCode']), lines: const ['Not available to order yet.']);
    Json? caseU; for (final x in units) { if (x['unitCode'] != 'PIECE') { caseU ??= x; } }
    final price = caseU?['unitPrice'], per = (p['casePieces'] as num?)?.toInt(), pieces = (p['orderablePieces'] as num?)?.toInt(), stock = pieces == null ? null : stockText(pieces, per);
    return Card(key: Key('product-card-$id'), margin: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? InaivoColors.forest : InaivoColors.line, width: selected ? 2 : 1)),
      child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 96, viewable: false, neutralPlaceholder: true)),
        const SizedBox(height: 8),
        Text(s(p['name']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('Code: ${s(p['productCode'])}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        if (p['brand'] != null || onAdd != null) Text('Brand: ${s(p['brand'], 'No brand')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        if (per != null) Text('$per pieces per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        const SizedBox(height: 4),
        Text(price != null ? '${onAdd != null ? 'Retail price per case' : 'Approved case price'}: ${money(price)}' : 'Price to be confirmed', maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        if (stock != null) Text('Available to order: $stock', key: Key('card-stock-$id'), maxLines: 2, style: const TextStyle(fontSize: 12)),
        if (p['godownPhysicalPieces'] != null) Text('In godown: ${stockText((p['godownPhysicalPieces'] as num).toInt(), per)} · Reserved: ${p['godownReservedPieces'] ?? 0} pieces', key: Key('card-godown-$id'), maxLines: 2, style: const TextStyle(fontSize: 11, color: InaivoColors.inkMuted)),
        if (p['availability'] != null) ...[const SizedBox(height: 4), Align(alignment: Alignment.centerLeft, child: out ? const StatusChip('Out of stock', tone: Tone.bad) : const StatusChip('Available', tone: Tone.good))],  // staff see the stock line only; the badge is the customer's availability
        const SizedBox(height: 8),
        if (onAdd != null) PickBox(key: Key('select-$id'), name: s(p['name']), label: out ? 'Out of stock' : p['priced'] == false ? 'No price yet' : selected ? 'Add more' : 'Add to bill', onPick: out || p['priced'] == false ? null : onAdd)
        else selected
          ? FilledButton.icon(key: Key('select-$id'), onPressed: onToggle, icon: const Icon(Icons.check, size: 18), label: const Text('Selected'))
          : OutlinedButton(key: Key('select-$id'), onPressed: out ? null : onToggle, child: const Text('Select')),
      ])));
  }
}
