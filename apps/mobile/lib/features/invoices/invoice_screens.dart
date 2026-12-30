import 'package:flutter/material.dart';
import '../../data/auth_repository.dart';
import '../share/document_share.dart';
import '../payments/payment_rules.dart';
import '../payments/pay_rules.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart';
import '../common/qty.dart';
import 'pdf_actions.dart';
import '../payments/payment_screens.dart';
import '../payments/payments_pause.dart';

// Same labels as the web list: the ISSUED filter reads "Unpaid"; drafts are staff-only.
const _statusOptions = <(String?, String)>[(null, 'All'), ('DRAFT', 'Drafts'), ('ISSUED', 'Unpaid'), ('PARTIALLY_PAID', 'Part paid'), ('PAID', 'Paid'), ('CANCELLED', 'Cancelled')];
const _methodLabel = {'RETURN_CREDIT': 'Return credit', 'CASH': 'Cash', 'UPI': 'UPI', 'BANK_TRANSFER': 'Bank transfer', 'OTHER': 'Other'};
/// The three kinds of bill, each with its own name, colour and icon.
(String, Color, IconData) billKind(Object? number, Object? source) => '${number ?? ''}'.startsWith('LS-') ? ('Line sale', const Color(0xFFB45309), Icons.point_of_sale_outlined)
    : source == 'ORDER' ? ('Order bill', InaivoColors.forest, Icons.assignment_outlined) : ('Manual bill', const Color(0xFF3C5A78), Icons.edit_note_outlined);
String rs(Object? v) => money(v);   // one rupee presentation (₹) across the app; amounts are untouched

final invoiceProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/invoices/$id'));

// ---------------------------------------------------------------- list
class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key});
  @override ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}
class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  String? _status, _source, _from, _to; String _search = '';
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'invoice:manage');
    final customer = !canDo(ref, 'order:manage') && !manage && !canDo(ref, 'sale:read');
    return PageScaffold(title: customer ? 'My invoices' : 'Invoices',
      subtitle: manage ? 'Create a draft from an order or by hand, check it, then issue it. An issued invoice is never edited: cancel and re-issue instead. Invoices never change stock.' : 'Invoices issued to your shops. Open one to view, print, download or share it.',
      actions: [if (manage && canDo(ref, 'order:create')) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/invoices/new'), icon: const Icon(Icons.add), label: const Text('New order'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: customer ? 'Search invoice number' : 'Search invoice number, shop or order', onChanged: (v) => setState(() => _search = v)),
        const SizedBox(height: 10),
        ChoiceRow(options: [for (final o in _statusOptions) if (o.$1 != 'DRAFT' || manage) o], value: _status, onChanged: (v) => setState(() => _status = v)),
        const SizedBox(height: 8),
        if (!customer) ...[PickBoxes(value: _source ?? 'ALL', onChanged: (v) => setState(() => _source = v == 'ALL' ? null : v), options: const [
            ('ALL', 'All bills', Icons.receipt_long_outlined, Color(0xFF4A5548), null), ('ORDER', 'Order bills', Icons.assignment_outlined, InaivoColors.forest, null),
            ('LINE', 'Line sales', Icons.point_of_sale_outlined, Color(0xFFB45309), null), ('MANUAL', 'Manual bills', Icons.edit_note_outlined, Color(0xFF3C5A78), null)]),
          const SizedBox(height: 10)],
        DateRangeRow(from: _from, to: _to, onFrom: (d) => setState(() => _from = d), onTo: (d) => setState(() => _to = d), onClear: () => setState(() { _from = null; _to = null; })),
        const SizedBox(height: 14),
        // Line sales are numbered LS-…; "kind" tells a newer server to filter them, and the rows are checked here too for an older one.
        PagedList(path: '/invoices', query: {'status': _status, 'source': _source == 'LINE' ? 'MANUAL' : _source, 'kind': _source == 'LINE' ? 'LINE' : _source == 'MANUAL' ? 'DIRECT' : null,
            'search': _source == 'LINE' && _search.isEmpty ? 'LS-' : _search, 'dateFrom': _from, 'dateTo': _to}..removeWhere((_, v) => v == null || v == ''),
          combine: _source == 'LINE' ? (l) => [for (final r in l) if ('${r['invoiceNumber']}'.startsWith('LS-')) r] : _source == 'MANUAL' ? (l) => [for (final r in l) if (!'${r['invoiceNumber']}'.startsWith('LS-')) r] : null,
          emptyTitle: 'No invoices match', emptyBody: manage ? 'Create a draft from an order or start a manual invoice.' : 'Nothing to show for these filters.',
          header: (raw) => Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), decoration: BoxDecoration(color: const Color(0xFFE9F2E2), borderRadius: BorderRadius.circular(10)),
            child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [Text(plural(n(raw['total']), 'invoice'), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text.rich(TextSpan(children: [const TextSpan(text: 'Issued in this view: ', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), TextSpan(text: rs(raw['issuedTotal']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: InaivoColors.forest))]))])),
          itemBuilder: (c, r) {
            final (kind, color, icon) = billKind(r['invoiceNumber'], r['sourceType']);
            final payable = r['amountPayable'] == null ? '—' : rs(r['amountPayable']), gross = r['grandTotal'] == null ? '—' : rs(r['grandTotal']);
            return StripCard(color: color, onTap: () => context.go('/invoices/${r['id']}'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 6, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [Tag(kind, color, icon: icon), const SizedBox(width: 8), Flexible(child: Text(s(r['invoiceNumber'], 'Draft (not numbered)'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5), maxLines: 1, overflow: TextOverflow.ellipsis))]),
                chip(r['displayStatus'] as String?),
              ]),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (!customer) Text(s(r['shopName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  Text([dateText(r['invoiceDate']), if (r['orderNumber'] != null) 'Order ${r['orderNumber']}', if (!customer && r['customerCode'] != null) '${r['customerCode']}'].join(' · '), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
                ])),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(payable, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: color)), Text('Gross $gross', style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted))]),
              ]),
            ]));
          }),
      ]));
  }
}

// ---------------------------------------------------------------- detail
class InvoiceDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const InvoiceDetailScreen({super.key, required this.id});
  @override ConsumerState<InvoiceDetailScreen> createState() => _InvoiceDetailState();
}
class _InvoiceDetailState extends ConsumerState<InvoiceDetailScreen> {
  String? _busy;
  void _refresh() { ref.invalidate(invoiceProvider(widget.id)); }

  Future<void> _pdf(Json inv, String mode) async {
    setState(() => _busy = mode);
    try {
      final actions = ref.read(pdfActionsProvider), bytes = await actions.fetch(ref.read(apiProvider), widget.id, download: mode == 'download'), name = invoiceFileName(inv['invoiceNumber'] as String?);
      if (!mounted) return;
      final buyer = (inv['buyer'] as Map?) ?? const {}, agency = (inv['agency'] as Map?) ?? const {};
      final to = ref.read(authUserProvider)?.role == 'CUSTOMER' || inv['status'] == 'DRAFT' || inv['displayStatus'] == 'CANCELLED' ? null
          : ShareTarget(phone: '${buyer['phone'] ?? ''}', kind: 'invoice', company: '${agency['displayName'] ?? agency['display_name'] ?? agency['legalName'] ?? agency['legal_name'] ?? 'Agency'}');
      if (mode == 'whatsapp') { if (to != null) await shareToCustomer(context, ref.read(documentShareProvider), () async => bytes, name, to); return; }
      actions.customer = to;
      if (mode == 'download') { final where = await actions.save(bytes, name); if (mounted && where != null) notify(context, 'Saved $name'); }
      else if (mode == 'print') { await actions.print(bytes, name); }
      else { await actions.view(context, bytes, name); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _post(String what, String ok, {Object? body}) async {
    setState(() => _busy = what);
    final done = await runAction(context, () => ref.read(apiProvider).post('/invoices/${widget.id}/$what', body), success: ok, done: _refresh);
    if (mounted) setState(() => _busy = null);
    if (!done) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(invoiceProvider(widget.id));
    return AsyncView<Json>(value: async, onRetry: _refresh, builder: (inv) {
      final manage = canDo(ref, 'invoice:manage'), cancelAny = canDo(ref, 'invoice:cancel'), shareOk = canDo(ref, 'invoice:share');
      final st = inv['displayStatus'] as String, draft = inv['status'] == 'DRAFT', cancelled = st == 'CANCELLED', live = !draft && !cancelled;
      final blockers = (inv['blockers'] as List?)?.cast<String>() ?? const [], canCancel = manage && (draft || (live && cancelAny));
      return PageScaffold(title: s(inv['invoiceNumber'], 'Draft invoice'), subtitle: '${s(inv['shopName'])} · ${inv['sourceType'] == 'ORDER' ? 'Order ${s(inv['orderNumber'])}' : billKind(inv['invoiceNumber'], inv['sourceType']).$1} · ${dateText(inv['createdAt'], time: true)}',
        actions: [TextButton.icon(onPressed: () => context.go('/invoices'), icon: const Icon(Icons.arrow_back), label: const Text('Invoices'))],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              chip(st), Text('Current invoice ${rs(inv['grandTotal'])}'), if (inv['previousOutstanding'] != null) Text('Previous outstanding ${rs(inv['previousOutstanding'])}'),
              Text('Total payable ${rs(inv['totalPayable'] ?? inv['amountPayable'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (live) Text('Paid ${rs(inv['paidTotal'])}'), if (live && inv['outstanding'] != null) Text('This invoice still due ${rs(inv['outstanding'])}'),
              if (live && inv['remainingBalance'] != null) Text('Remaining balance ${rs(inv['remainingBalance'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (inv['orderId'] != null) TextButton(key: const Key('invoice-order-link'), style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 24)), onPressed: () => context.go('/orders/${inv['orderId']}'), child: Text('Order ${s(inv['orderNumber'], '')}')),
            ]),
            if (manage && live && (num.tryParse('${inv['pendingOnInvoice']}') ?? 0) > 0) Padding(padding: const EdgeInsets.only(top: 12), child: _Banner(tone: Tone.info, title: '${rs(inv['pendingOnInvoice'])} collected by a salesman is waiting for verification. It does not reduce the balance yet.')),
            if (draft && inv['canIssue'] != true && blockers.isNotEmpty && manage) Padding(padding: const EdgeInsets.only(top: 12), child: _Banner(tone: Tone.wait, title: 'This draft cannot be issued yet.', lines: blockers)),
            if (draft) const Padding(padding: EdgeInsets.only(top: 12), child: _Banner(tone: Tone.info, title: 'This is a draft preview. It has no invoice number and is not a tax invoice until it is issued. Issuing freezes it and does not change stock.')),
            if (cancelled) Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Banner(tone: Tone.bad, title: 'Cancelled${inv['cancelledAt'] != null ? ' on ${dateText(inv['cancelledAt'], time: true)}' : ''}${inv['cancelReason'] != null ? ': ${inv['cancelReason']}' : ''}.${inv['replacedById'] != null ? ' Replaced by a newer invoice.' : ''}'),
              if (inv['replacedById'] != null) TextButton(key: const Key('invoice-replaced-link'), onPressed: () => context.go('/invoices/${inv['replacedById']}'), child: const Text('Open the newer invoice'))])),
            if (inv['replacesInvoiceId'] != null) Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Banner(tone: Tone.info, title: 'This replaces ${s(inv['replacesNumber'], 'an earlier invoice')}.'),
              TextButton(key: const Key('invoice-replaces-link'), onPressed: () => context.go('/invoices/${inv['replacesInvoiceId']}'), child: Text('Open ${s(inv['replacesNumber'], 'the earlier invoice')}'))])),
            if (manage && inv['notes'] != null && '${inv['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Note: ${inv['notes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
            const SizedBox(height: 14),
            ActionRow([
              if (manage && draft) actionButton('Edit draft', () => context.go('/invoices/${widget.id}/edit'), icon: Icons.edit_outlined),
              if (manage && draft) actionButton('Issue invoice', inv['canIssue'] == true ? () => _post('issue', 'Invoice issued.') : null, icon: Icons.check, primary: true, busy: _busy == 'issue'),
              if (manage && live && st != 'PAID' && (num.tryParse('${inv['pendingOnInvoice']}') ?? 0) <= 0) actionButton('Record payment', () => _payment(inv), icon: Icons.currency_rupee, primary: true),
              if (!kPaymentsPaused && !manage && canDo(ref, 'payment:collect') && live && st != 'PAID' && inv['moneyWaiting'] != true && (num.tryParse('${inv['pendingOnInvoice']}') ?? 0) <= 0) actionButton('Record collection', () => _collect(inv), icon: Icons.currency_rupee, primary: true),
              actionButton('Print', () => _pdf(inv, 'print'), icon: Icons.print_outlined, busy: _busy == 'print'),
              actionButton('Download PDF', () => _pdf(inv, 'download'), icon: Icons.download_outlined, busy: _busy == 'download'),
              actionButton(draft ? 'Preview PDF' : 'Open PDF', () => _pdf(inv, 'view'), icon: Icons.visibility_outlined, busy: _busy == 'view'),
              if (live && ref.read(authUserProvider)?.role != 'CUSTOMER') actionButton('Share on WhatsApp', () => _pdf(inv, 'whatsapp'), icon: Icons.send_outlined, primary: true, busy: _busy == 'whatsapp'),
              if (shareOk && live) actionButton(ref.read(authUserProvider)?.role == 'CUSTOMER' ? 'Share' : 'Share link', () => showDialog<void>(context: context, builder: (_) => _ShareDialog(id: widget.id, number: s(inv['invoiceNumber'], ''), manage: manage)), icon: Icons.share_outlined),
              if (manage && cancelled) actionButton('Re-issue as new draft', () => _reissue(), icon: Icons.undo, busy: _busy == 'reissue'),
              if (canCancel) actionButton(draft ? 'Discard draft' : 'Cancel invoice', () => _cancel(draft), icon: Icons.block, danger: true, busy: _busy == 'cancel'),
            ]),
          ])),
          const SizedBox(height: 16),
          _Parties(inv: inv),
          const SizedBox(height: 16),
          SectionCard(title: 'Items', child: _Lines(inv: inv)),
          const SizedBox(height: 16),
          SectionCard(title: 'Totals', child: _Totals(inv: inv)),
          if (rows(inv['payments']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Payments', child: SimpleTable(headers: const ['Reference', 'Method', 'Received', 'Amount'], numeric: const {3},
            data: [for (final p in rows(inv['payments'])) ['${p['paymentReference']}${p['reference'] != null ? ' · ${p['reference']}' : ''}', _methodLabel['${p['method']}'] ?? '${p['method']}', dateText(p['receivedAt'], time: true), rs(p['amount'])]]))],
        ]));
    });
  }

  Future<void> _cancel(bool draft) async {
    final reason = draft ? (await confirmDialog(context, title: 'Discard this draft?', body: 'The draft is cancelled and never receives an invoice number.', confirm: 'Discard draft', danger: true) ? '' : null)
        : await reasonDialog(context, title: 'Cancel this invoice?', label: 'Reason for cancelling', min: 5, confirm: 'Cancel invoice', danger: true,
            body: 'The invoice stays on record as cancelled, its number is not reused, and nothing changes in stock. You can re-issue it as a new draft. An invoice with payments cannot be cancelled.');
    if (reason == null) return;
    await _post('cancel', draft ? 'Draft discarded.' : 'Invoice cancelled.', body: {'reason': reason.isEmpty ? null : reason});
  }

  Future<void> _reissue() async {
    setState(() => _busy = 'reissue');
    try {
      final d = await ref.read(apiProvider).postWith('/invoices/${widget.id}/reissue', null, headers: {'Idempotency-Key': newKey()}) as Json;
      _refresh();
      if (mounted) { notify(context, 'A new draft was created from the cancelled invoice.'); context.go('/invoices/${d['id']}/edit'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _collect(Json inv) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => CollectionDialog(invoiceId: widget.id, outstanding: inv['outstanding'] as String?));
    if (ok == true) _refresh();
  }
  Future<void> _payment(Json inv) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _PaymentDialog(id: widget.id, outstanding: inv['outstanding'] as String?));
    if (ok == true) _refresh();
  }
}

class _Banner extends StatelessWidget {
  final Tone tone; final String title; final List<String> lines;
  const _Banner({required this.tone, required this.title, this.lines = const []});
  @override
  Widget build(BuildContext context) => InfoBanner(tone: tone, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), for (final l in lines) Padding(padding: const EdgeInsets.only(top: 3), child: Text('• $l'))]));
}

/// Seller and buyer exactly as the API resolves them (the same data the web sheet and every PDF print): a DRAFT shows the current Agency Profile, an ISSUED invoice its frozen snapshot, so bank details never differ between views. A missing value shows as a dash, never as made-up text.
class _Parties extends StatelessWidget {
  final Json inv;
  const _Parties({required this.inv});
  @override
  Widget build(BuildContext context) {
    final a = (inv['agency'] as Map?)?.cast<String, dynamic>() ?? {}, b = (inv['buyer'] as Map?)?.cast<String, dynamic>() ?? {};
    final addr = [a['addressLine1'], a['addressLine2'], a['village'], a['city'], a['district'], a['state'], a['pincode']].where((e) => e != null && '$e'.isNotEmpty).join(', ');
    return ResponsiveGrid(maxColumns: 2, children: [
      SectionCard(title: 'Seller', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (a['logoFileId'] != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: _Logo(fileId: '${a['logoFileId']}')),   // no logo saved: nothing is drawn
        FactList([('Agency', txt(a['displayName'] ?? a['legalName'])), ('Address', txt(addr)), ('Phone', txt(a['phone'])), ('Email', txt(a['email'])), ('GSTIN', txt(a['gstin'])), ('FSSAI', txt(a['fssaiNumber'])), ('UPI', txt(a['upiId'])),
          for (final (k, v) in [('Account Number', a['bankAccountNumber']), ('Bank Name', a['bankName']), ('IFSC Code', a['bankIfsc'])]) if (v != null && '$v'.trim().isNotEmpty) (k, txt(v))]),   // bank rows only for what the saved profile / snapshot has
      ])),
      SectionCard(title: 'Bill to', child: FactList([('Shop', txt(b['shopName'] ?? inv['shopName'])), ('Owner', txt(b['ownerName'] ?? inv['ownerName'])), ('Phone', txt(b['phone'])), ('Address', txt(b['address'] ?? b['addressLine1'])), ('GSTIN', txt(b['gstin'])), ('Customer ID', txt(inv['customerCode']))])),
    ]);
  }
}

class _Logo extends ConsumerWidget {
  final String fileId;
  const _Logo({required this.fileId});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(fileUrlProvider(fileId)).valueOrNull;
    if (url == null) return const SizedBox(height: 80);
    return SizedBox(height: 80, child: Align(alignment: Alignment.centerLeft, child: Image.network(url, height: 80, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox(height: 80))));
  }
}

/// The seven invoice columns, in this order on every screen size: Sno. | Product Description | Qty | Piece MRP | Piece Rate | Case Rate | Amount.
/// Fixed column widths inside a sideways scroller keep the columns aligned however narrow the screen is.
class _Lines extends StatelessWidget {
  final Json inv;
  const _Lines({required this.inv});
  @override
  Widget build(BuildContext context) {
    final lines = rows(inv['lines']);
    if (lines.isEmpty) return const Text('No products yet.', style: TextStyle(color: InaivoColors.inkMuted));
    return InvoiceLinesTable(lines: lines);
  }
}

class InvoiceLinesTable extends StatelessWidget {
  final List<Json> lines;
  const InvoiceLinesTable({super.key, required this.lines});
  static const headers = ['Sno.', 'Product Description', 'Qty', 'Piece MRP', 'Piece Rate', 'Case Rate', 'Amount'];
  static const _widths = <int, TableColumnWidth>{0: FixedColumnWidth(44), 1: FixedColumnWidth(210), 2: FixedColumnWidth(66), 3: FixedColumnWidth(84), 4: FixedColumnWidth(84), 5: FixedColumnWidth(92), 6: FixedColumnWidth(104)};
  /// Piece rate of a line written before per-piece figures were stored: case rate / pieces per case, to the paisa (display only).
  static String _pieceRate(Json l) {
    if (l['pieceRate'] != null) return rs(l['pieceRate']);
    final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch('${l['ratePerCase'] ?? ''}');
    if (m == null) return '—';
    final frac = (m.group(2) ?? '').padRight(2, '0');
    return rs(paiseText(pieceRatePaise(int.parse(m.group(1)!) * 100 + int.parse(frac.isEmpty ? '0' : frac), l['piecesPerCase'] == null ? 1 : n(l['piecesPerCase']))));
  }
  static List<String> cells(Json l, int i) {
    final per = l['piecesPerCase'] == null ? null : n(l['piecesPerCase']), free = l['lineType'] == 'COMPLEMENTARY';
    return ['${l['lineNo'] ?? i + 1}', describeProduct(s(l['productName']), per, complementary: free), qtyText(n(l['quantityPieces']), per), l['pieceMrp'] == null ? '—' : rs(l['pieceMrp']), _pieceRate(l), rs(l['ratePerCase']), rs(l['lineTotal'])];
  }
  @override
  Widget build(BuildContext context) {
    const head = TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5);
    Widget cell(String t, int col, {TextStyle? style}) => Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), child: Text(t, textAlign: col == 0 ? TextAlign.center : col == 1 ? TextAlign.start : TextAlign.end, softWrap: true, style: style));
    return SingleChildScrollView(key: const Key('invoice-lines-scroll'), scrollDirection: Axis.horizontal, child: Table(key: const Key('invoice-lines-table'), columnWidths: _widths, defaultVerticalAlignment: TableCellVerticalAlignment.top,
      border: const TableBorder(horizontalInside: BorderSide(color: InaivoColors.line), bottom: BorderSide(color: InaivoColors.line)),
      children: [
        TableRow(decoration: const BoxDecoration(color: InaivoColors.forestTint), children: [for (var c = 0; c < headers.length; c++) cell(headers[c], c, style: head)]),
        for (var i = 0; i < lines.length; i++) TableRow(children: [for (final e in cells(lines[i], i).indexed) cell(e.$2, e.$1, style: e.$1 == 6 ? const TextStyle(fontWeight: FontWeight.w600) : null)]),
      ]));
  }
}

/// "5.00" -> "5", "7.50" -> "7.5": a percentage reads naturally on the invoice.
String trimPercent(String v) => v.contains('.') ? v.replaceFirst(RegExp(r'\.?0+$'), '') : v;

class _Totals extends StatelessWidget {
  final Json inv;
  const _Totals({required this.inv});
  @override
  Widget build(BuildContext context) {
    final tax = inv['taxEnabled'] == true;
    Widget row(String k, Object? v, {bool bold = false}) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Flexible(child: Text(k, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))), const SizedBox(width: 12), Text(rs(v), style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))]));
    double d(Object? v) => double.tryParse('${v ?? ''}') ?? 0;
    final disc = d(inv['discountTotal']), received = d(inv['receivedOnInvoice']);
    final dtype = inv['discountType'], dval = inv['discountValue'];
    final discLabel = dtype == 'PERCENT' && dval != null ? 'Discount (${trimPercent('$dval')}%)' : 'Discount';
    // Same order and wording as the invoice PDF and the web sheet. The figures come from the server; nothing is recalculated here.
    final previous = inv['previousOutstanding'] ?? inv['balancePayable'], payable = inv['totalPayable'] ?? inv['amountPayable'];
    final remaining = inv['remainingBalance'] ?? payable;
    final gst = d(inv['cgstTotal']) + d(inv['sgstTotal']) + d(inv['igstTotal']);
    return Column(key: const Key('invoice-totals'), children: [
      const Align(alignment: Alignment.centerLeft, child: Text('Prices Inclusive of GST', style: TextStyle(fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, fontSize: 12.5))),
      row('Gross Product Amount', inv['subtotal']),
      if (disc > 0) row(discLabel, '-${inv['discountTotal']}'),
      // Prices include GST: the taxable value and the GST inside the price are shown, never added again (same rows as the PDF and the web sheet).
      if (tax && gst > 0) ...[row('Taxable Value', (d(inv['subtotal']) - disc - gst).toStringAsFixed(2)),
        if (d(inv['igstTotal']) != 0) row('IGST (incl.)', inv['igstTotal']) else ...[row('CGST (incl.)', inv['cgstTotal']), row('SGST (incl.)', inv['sgstTotal'])]],
      row('Round Off', inv['roundOff']), row('Current Invoice Amount', inv['grandTotal'], bold: true),
      row('Previous Outstanding', previous),
      row('Total Payable', payable, bold: true),
      row('Payment Received', received > 0 ? '-${inv['receivedOnInvoice']}' : '0.00'),
      if (d(inv['returnCredit']) > 0) row('Return Credit', '-${inv['returnCredit']}'),
      row('Remaining Balance', remaining, bold: true),
      if (inv['amountInWords'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: Text('${inv['amountInWords']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)))),
    ]);
  }
}

// ---------------------------------------------------------------- dialogs
class _PaymentDialog extends ConsumerStatefulWidget {
  final String id; final String? outstanding;
  const _PaymentDialog({required this.id, this.outstanding});
  @override ConsumerState<_PaymentDialog> createState() => _PaymentDialogState();
}
class _PaymentDialogState extends ConsumerState<_PaymentDialog> {
  late final _amount = TextEditingController(text: widget.outstanding ?? ''), _ref = TextEditingController(); String _method = 'CASH'; bool _busy = false;
  Payable? _payable; String? _capped;
  @override void initState() {
    super.initState();
    _payable = widget.outstanding == null ? null : Payable(thisDue: toPaise(widget.outstanding));
    fetchPayable(ref.read(apiProvider), widget.id).then((p) { if (mounted && p != null) setState(() { _payable = p; _capped = capNonCash(_amount, _method, p); }); });
  }
  void _check() => _capped = capNonCash(_amount, _method, _payable);
  @override void dispose() { _amount.dispose(); _ref.dispose(); super.dispose(); }
  bool get _amountOk => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(_amount.text.trim()) && (double.tryParse(_amount.text.trim()) ?? 0) > 0;
  bool get _needsRef => _method == 'UPI' && (ref.watch(paymentRulesProvider).value ?? defaultPaymentRules).upiReference;
  bool get _valid => _amountOk && (_method != 'UPI' || (_ref.text.trim().isEmpty ? !_needsRef : validUpiRef(_ref.text)));
  final _key = newKey();   // one key per dialog: a retry never records the payment twice
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Record payment'), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, children: [
    TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => setState(_check),
      decoration: deco('Amount received', prefix: '₹ ', help: widget.outstanding == null ? null : 'This invoice still due: ${rs(widget.outstanding)}.${(_payable?.older ?? 0) > 0 ? ' Older bills: ${rs(plainAmount(_payable!.older))}.' : ''}').copyWith(errorText: _amount.text.isNotEmpty && !_amountOk ? 'Enter an amount with at most 2 decimals' : null)),
    if (_capped != null) PayNote(_capped!, warn: true)
    else if (extraNote(toPaise(_amount.text), _payable) != null) PayNote(extraNote(toPaise(_amount.text), _payable)!),
    const SizedBox(height: 12),
    const Align(alignment: Alignment.centerLeft, child: Text('Paid by', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: InaivoColors.inkMuted))),
    const SizedBox(height: 6),
    Row(children: [for (final (value, label, icon) in const [('CASH', 'Cash', Icons.payments_outlined), ('UPI', 'UPI', Icons.qr_code_2), ('OTHER', 'Other', Icons.more_horiz)]) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3),
      child: InkWell(key: Key('pay-$value'), borderRadius: BorderRadius.circular(12), onTap: () => setState(() { _method = value; _check(); }),
        child: Container(padding: const EdgeInsets.symmetric(vertical: 12), decoration: BoxDecoration(color: _method == value ? const Color(0xFFEDF4E8) : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: _method == value ? InaivoColors.forest : InaivoColors.line, width: _method == value ? 2 : 1)),
          child: Column(children: [Icon(icon, color: _method == value ? InaivoColors.forest : InaivoColors.inkMuted), const SizedBox(height: 4), Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: _method == value ? InaivoColors.forest : InaivoColors.ink))]))))),
    ]),
    const SizedBox(height: 12),
    TextField(controller: _ref, maxLength: 150, onChanged: (_) => setState(() {}), decoration: deco(_method == 'UPI' ? 'UPI transaction reference' : 'Reference', help: _method == 'UPI' ? (_needsRef ? 'Required: 6-40 letters or digits.' : 'Optional: 6-40 letters or digits.') : 'Optional: cheque number, and so on.').copyWith(errorText: _method == 'UPI' && _ref.text.isNotEmpty && !validUpiRef(_ref.text) ? '6-40 letters or digits (. _ @ / - allowed)' : null)),
  ]), actions: [
    TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Close')),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _valid && !_busy ? () async {
      setState(() => _busy = true);
      final ok = await runAction(context, () => ref.read(apiProvider).postWith('/invoices/${widget.id}/payments', {'amount': _amount.text.trim(), 'method': _method, if (_ref.text.trim().isNotEmpty) 'reference': _ref.text.trim()}, headers: {'Idempotency-Key': _key}), success: 'Payment recorded.');
      if (!context.mounted) return;
      if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
    } : null, child: Text(_busy ? 'Saving…' : 'Record payment')),
  ]);
}

class _ShareDialog extends ConsumerStatefulWidget {
  final String id, number; final bool manage;
  const _ShareDialog({required this.id, required this.number, required this.manage});
  @override ConsumerState<_ShareDialog> createState() => _ShareDialogState();
}
class _ShareDialogState extends ConsumerState<_ShareDialog> {
  String _hours = '72'; Json? _link; bool _busy = false;
  Future<void> _make() async {
    setState(() => _busy = true);
    try { final l = await ref.read(apiProvider).post('/invoices/${widget.id}/share', {'hours': int.parse(_hours)}) as Json; if (mounted) setState(() => _link = l); }
    catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Share invoice'), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Anyone with the link can open this one invoice as a PDF until it expires. The link cannot be guessed, shows nothing else, and you can revoke it at any time.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
    const SizedBox(height: 12),
    if (_link == null) ...[
      DropdownButtonFormField<String>(initialValue: _hours, decoration: deco('Link stays valid for'), items: const [DropdownMenuItem(value: '24', child: Text('1 day')), DropdownMenuItem(value: '72', child: Text('3 days')), DropdownMenuItem(value: '168', child: Text('7 days')), DropdownMenuItem(value: '720', child: Text('30 days'))], onChanged: (v) => setState(() => _hours = v ?? '72')),
      const SizedBox(height: 12), FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(160, 44)), onPressed: _busy ? null : _make, icon: const Icon(Icons.link), label: Text(_busy ? 'Creating…' : 'Create secure link')),
    ] else ...[
      SelectableText('${_link!['url']}', style: const TextStyle(fontSize: 13)), const SizedBox(height: 4), Text('Expires ${dateText(_link!['expiresAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      const SizedBox(height: 10), ActionRow([
        actionButton('Copy link', () async { await Clipboard.setData(ClipboardData(text: '${_link!['url']}')); if (context.mounted) notify(context, 'Link copied.'); }, icon: Icons.copy),
        actionButton('Copy WhatsApp text', () async { await Clipboard.setData(ClipboardData(text: '${_link!['message']}\n${_link!['url']}')); if (context.mounted) notify(context, 'Message copied. Paste it into WhatsApp.'); }, icon: Icons.chat_outlined),
        if (widget.manage) actionButton('Revoke all links', () async {
          final ok = await runAction(context, () => ref.read(apiProvider).delete('/invoices/${widget.id}/share'), success: 'All share links for this invoice were revoked.');
          if (ok && mounted) setState(() => _link = null);
        }, icon: Icons.link_off, danger: true),
      ]),
    ],
  ]), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
}
