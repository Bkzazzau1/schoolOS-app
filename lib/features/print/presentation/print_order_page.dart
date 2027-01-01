import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/print_order_choices.dart';
import '../data/print_orders_api.dart';
import '../domain/print_order.dart';
import 'new_print_order_page.dart';
import 'new_sheet_order_page.dart';
import 'print_order_sections.dart';
import 'print_pay_sheet.dart';
import 'print_reprint.dart';

export 'print_pay_sheet.dart' show LinkOpener, PickedProof, ProofPicker, openExternalLink, pickProblemPhoto, pickProofFile;

/// One print order, as the server sees it now: its price, pupils, files, payment, delivery and history, with only the
/// buttons the server says this person may use. Every button asks the server, which checks again.
class PrintOrderPage extends StatefulWidget {
  const PrintOrderPage({
    super.key,
    required this.membership,
    required this.api,
    required this.orderId,
    this.title = 'Print order',
    this.loadChoices,
    this.printer = printPdfBytes,
    this.pickProof = pickProofFile,
    this.pickPhoto = pickProblemPhoto,
    this.openLink = openExternalLink,
    this.photoRetryDelay = const Duration(seconds: 2),
  });

  final SchoolMembership membership;
  final PrintOrdersApi api;
  final String orderId;
  final String title;

  /// For changing a draft's classes; without it, "Change" is not offered.
  final PrintChoicesLoader? loadChoices;
  final PdfPrinter printer;
  final ProofPicker pickProof;

  /// A photo to send with a reported problem.
  final ProofPicker pickPhoto;
  final LinkOpener openLink;

  /// How long to wait while the media service checks a problem's photo, before sending the problem again.
  final Duration photoRetryDelay;

  @override
  State<PrintOrderPage> createState() => _PrintOrderPageState();
}

class _PrintOrderPageState extends State<PrintOrderPage> {
  PrintOrder? _order;
  String? _problem;
  String? _notice;
  bool _busy = false;

  SchoolMembership get _m => widget.membership;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final order = await widget.api.order(_m, widget.orderId);
      if (mounted) setState(() => _order = order);
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Print orders need a connection.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  /// Runs one server call; shows [done] when it worked, or the server's own words when it did not.
  Future<void> _run(Future<PrintOrder> Function() call, {String? done}) async {
    setState(() {
      _busy = true;
      _problem = null;
      _notice = null;
    });
    try {
      final order = await call();
      if (!mounted) return;
      setState(() {
        _order = order;
        _notice = done;
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Try again when you are connected.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _problem = error.message);
      if (error.code == 'price_changed' || error.code == 'files_out_of_date') await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve(PrintOrder order) async {
    final total = order.price?.totalMinor;
    if (total == null) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Approve this order?'),
        content: Text(
          'You accept the files and the price: ${printMoney(total)} for ${order.units}'
          '${order.price!.depositMinor > 0 ? ', with a deposit of ${printMoney(order.price!.depositMinor)}' : ''}.'
          '${order.price!.placeholder ? '\n\nThe price is not final yet, so it cannot be paid until SkulGen sets the real price.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Back')),
          FilledButton(key: const Key('print-approve-confirm'), onPressed: () => Navigator.of(context).pop(true), child: const Text('Approve')),
        ],
      ),
    );
    if (sure == true) await _run(() => widget.api.approve(_m, order.id, total), done: 'Approved.');
  }

  Future<void> _reasoned(
    String title,
    String label,
    String confirm,
    Future<PrintOrder> Function(String reason) call, {
    bool required = true,
    String? hint,
    String? done,
  }) async {
    final reason = await askPrintReason(context, title: title, label: label, confirm: confirm, required: required, hint: hint);
    if (reason != null) await _run(() => call(reason), done: done);
  }

  Future<void> _pay(PrintOrder order) async {
    final paid = await showModalBottomSheet<PrintOrder>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PrintPaySheet(
        membership: _m,
        api: widget.api,
        order: order,
        pickProof: widget.pickProof,
        openLink: widget.openLink,
      ),
    );
    if (paid == null || !mounted) return;
    final started = paid.startedPayment;
    setState(() {
      _order = paid;
      _notice = started == null
          ? null
          : started.method == 'transfer'
              ? 'Transfer sent for SkulGen to check. It counts once they accept it.'
              : 'Finish paying on the Paystack page, then come back and tap "I have paid: check now".';
    });
  }

  Future<void> _openFile(PrintOrder order, PrintFileItem file) async {
    setState(() => _busy = true);
    try {
      final bytes = await widget.api.file(_m, order.id, file.id);
      await widget.printer(bytes, '${order.reference} ${file.label}');
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. The files need a connection.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Another of the school's orders (a reprint, or the order it reprints), on its own page.
  Future<void> _openOrder(String id, String reference) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PrintOrderPage(
        membership: _m,
        api: widget.api,
        orderId: id,
        title: reference,
        loadChoices: widget.loadChoices,
        printer: widget.printer,
        pickProof: widget.pickProof,
        pickPhoto: widget.pickPhoto,
        openLink: widget.openLink,
        photoRetryDelay: widget.photoRetryDelay,
      ),
    ));
    if (mounted) await _load();
  }

  /// A reprint of the school's own mistake: a new draft, at the normal price, opened at once to check and send.
  Future<void> _reprint(PrintOrder order) async {
    final choice = await askPrintReprint(context, order);
    if (choice == null || !mounted) return;
    final requestId = newPrintRequestId();
    PrintOrder? made;
    await _run(() async {
      made = await widget.api.reprint(_m, order.id,
          requestId: requestId, studentIds: choice.studentIds, quantity: choice.quantity, note: choice.note);
      return widget.api.order(_m, order.id);
    }, done: 'Reprint made. Check it, then send it for approval.');
    final reprint = made;
    if (reprint != null && mounted) await _openOrder(reprint.id, reprint.reference);
  }

  Future<void> _change(PrintOrder order) async {
    final loader = widget.loadChoices;
    if (loader == null) return;
    final changed = await Navigator.of(context).push<PrintOrder>(MaterialPageRoute(
      builder: (_) => order.isSheets
          ? NewSheetOrderPage(membership: _m, api: widget.api, loadChoices: loader, editing: order)
          : NewPrintOrderPage(membership: _m, api: widget.api, loadChoices: loader, editing: order),
    ));
    if (changed != null && mounted) setState(() => _order = changed);
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    return Scaffold(
      appBar: AppBar(title: Text(order?.reference ?? widget.title)),
      body: order == null
          ? Center(
              child: _problem == null
                  ? const CircularProgressIndicator()
                  : Padding(padding: const EdgeInsets.all(24), child: Text(_problem!, key: const Key('print-order-problem'))),
            )
          : RefreshIndicator(onRefresh: _load, child: _body(context, order)),
    );
  }

  Widget _body(BuildContext context, PrintOrder order) {
    final theme = Theme.of(context);
    final may = order.may;
    final payment = order.payment;
    final open = payment?.openCheckout;
    final next = printNextStep(order);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
      Row(children: [
        Expanded(child: Text('${order.productName} × ${order.quantity}', style: theme.textTheme.titleLarge)),
        PrintStateChip(state: order.state, label: order.stateLabel),
      ]),
      const SizedBox(height: 4),
      Text([order.classNames, '${order.termName} ${order.sessionName}'.trim(), if (order.rush) 'rush']
          .where((part) => part.isNotEmpty)
          .join(' · ')),
      if (order.sheet != null)
        Text(order.sheet!.summary, key: const Key('print-sheet-summary'), style: theme.textTheme.bodySmall),
      if (order.options.isNotEmpty)
        Text(
          order.options.entries
              .map((e) => switch ((e.key, e.value)) {
                    ('pages', final pages) => '$pages pages',
                    ('sides', 'one') => 'One side',
                    ('sides', 'two') => 'Both sides',
                    (_, final value) => value,
                  })
              .join(', '),
          style: theme.textTheme.bodySmall,
        ),
      if (next.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(next, key: const Key('print-next-step'))),
      if (_notice != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_notice!, key: const Key('print-order-notice'), style: TextStyle(color: theme.colorScheme.primary)),
        ),
      if (_problem != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_problem!, key: const Key('print-order-problem'), style: TextStyle(color: theme.colorScheme.error)),
        ),
      if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
      const SizedBox(height: 12),
      _actions(order),
      if (order.reprint != null || order.reprints.isNotEmpty)
        PrintReprintSection(reprint: order.reprint, reprints: order.reprints, onOpen: _openOrder),
      if (order.price != null) PrintPriceSection(price: order.price!),
      if (order.timing != null && !order.timing!.isEmpty)
        PrintTimingNote(timing: order.timing!, approved: order.approvedAt != null),
      if (payment != null && order.approvedAt != null)
        PrintPaymentSection(payment: payment, actions: [
          if (may.pay)
            FilledButton.icon(
              key: const Key('print-pay'),
              onPressed: _busy ? null : () => _pay(order),
              icon: const Icon(Icons.payments_outlined),
              label: Text(payment.depositDueMinor > 0 ? 'Pay the deposit' : 'Pay'),
            ),
          if (open != null) ...[
            OutlinedButton(
              key: const Key('print-pay-reopen'),
              onPressed: () => widget.openLink(Uri.parse(open.checkoutUrl)),
              child: const Text('Go back to the checkout'),
            ),
            FilledButton.tonal(
              key: const Key('print-pay-check'),
              onPressed: _busy
                  ? null
                  : () => _run(() => widget.api.checkPayment(_m, order.id, open.id), done: 'Checked with Paystack.'),
              child: const Text('I have paid: check now'),
            ),
          ],
        ]),
      if (order.delivery != null)
        PrintDeliverySection(delivery: order.delivery!, actions: [
          if (may.confirmDelivery)
            FilledButton.icon(
              key: const Key('print-confirm-delivery'),
              onPressed: _busy
                  ? null
                  : () => _reasoned('It arrived', 'Note (optional)', 'It arrived',
                      (note) => widget.api.confirmDelivery(_m, order.id, note: note),
                      required: false, done: 'Thank you. Marked as delivered.'),
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('It arrived'),
            ),
          if (may.reportProblem)
            OutlinedButton.icon(
              key: const Key('print-report-problem'),
              onPressed: _busy
                  ? null
                  : () async {
                      final found = await askPrintProblem(context, pickPhoto: widget.pickPhoto);
                      if (found == null) return;
                      await _run(() => _reportProblem(order, found.$1, found.$2, found.$3),
                          done: 'Sent. SkulGen will answer it here.');
                    },
              icon: const Icon(Icons.report_problem_outlined),
              label: const Text('Report a problem'),
            ),
        ]),
      if (order.problem != null) PrintProblemSection(problem: order.problem!),
      if (order.seesContents && (order.sheet == null || order.sheet!.isNamed)) _pupils(order),
      if (order.seesContents) _files(order),
      if (order.seesContents && order.events.isNotEmpty) PrintHistorySection(events: order.events),
    ]);
  }

  /// Sends the problem, with its photo uploaded first. The media service checks a new photo before it counts, so a
  /// `photo_not_ready` answer waits a moment and sends it again.
  Future<PrintOrder> _reportProblem(PrintOrder order, String kind, String description, PickedProof? photo) async {
    if (photo == null) return widget.api.reportProblem(_m, order.id, kind: kind, description: description);
    final assetId = await widget.api.uploadProblemPhoto(_m, order.id,
        bytes: photo.bytes, fileName: photo.name, mimeType: proofMimeType(photo.bytes) ?? 'image/jpeg');
    for (var attempt = 0;; attempt++) {
      try {
        return await widget.api.reportProblem(_m, order.id, kind: kind, description: description, photoAssetId: assetId);
      } on ApiException catch (error) {
        if (error.code != 'photo_not_ready' || attempt >= 4) rethrow;
        await Future<void>.delayed(widget.photoRetryDelay);
      }
    }
  }

  Widget _actions(PrintOrder order) {
    final may = order.may;
    final buttons = <Widget>[
      if (may.change && widget.loadChoices != null)
        OutlinedButton.icon(
          key: const Key('print-change'),
          onPressed: _busy ? null : () => _change(order),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Change'),
        ),
      if (may.submit)
        FilledButton.icon(
          key: const Key('print-submit'),
          onPressed: _busy || order.problemCount > 0
              ? null
              : () => _run(() => widget.api.submit(_m, order.id), done: 'Sent for approval. The files are being made.'),
          icon: const Icon(Icons.send_outlined),
          label: const Text('Send for approval'),
        ),
      if (may.approve)
        FilledButton.icon(
          key: const Key('print-approve'),
          onPressed: _busy ? null : () => _approve(order),
          icon: const Icon(Icons.verified_outlined),
          label: const Text('Approve'),
        ),
      if (may.returnToDraft)
        OutlinedButton(
          key: const Key('print-return'),
          onPressed: _busy
              ? null
              : () => _reasoned('Back to draft', 'Why (optional)', 'Back to draft',
                  (reason) => widget.api.returnToDraft(_m, order.id, reason: reason),
                  required: false, done: 'Back to draft. Change it, then send it again.'),
          child: const Text('Back to draft'),
        ),
      if (may.withdrawApproval)
        OutlinedButton(
          key: const Key('print-withdraw-approval'),
          onPressed: _busy
              ? null
              : () => _reasoned('Take back the approval', 'Why (optional)', 'Take it back',
                  (reason) => widget.api.withdrawApproval(_m, order.id, reason: reason),
                  required: false,
                  hint: 'The order waits for approval again, at the price in force then.',
                  done: 'Approval taken back.'),
          child: const Text('Take back the approval'),
        ),
      if (may.reprint)
        OutlinedButton.icon(
          key: const Key('print-reprint'),
          onPressed: _busy ? null : () => _reprint(order),
          icon: const Icon(Icons.replay),
          label: const Text('Order a reprint'),
        ),
      if (may.cancel)
        TextButton(
          key: const Key('print-cancel'),
          onPressed: _busy
              ? null
              : () => _reasoned('Cancel this order?', 'Why', 'Cancel the order',
                  (reason) => widget.api.cancel(_m, order.id, reason), done: 'Cancelled.'),
          child: const Text('Cancel the order'),
        ),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: Wrap(spacing: 8, runSpacing: 8, children: buttons));
  }

  Widget _pupils(PrintOrder order) {
    // Named exam sheets: any pupil may be left out (sitting elsewhere, say), so every pupil is listed.
    final flagged = order.isSheets
        ? order.pupils
        : order.pupils.where((p) => p.problems.isNotEmpty || p.leftOut || p.copyReplaced).toList();
    return PrintSectionCard(
      title: 'Pupils',
      trailing: order.may.pupils
          ? TextButton(
              key: const Key('print-check-again'),
              onPressed: _busy ? null : () => _run(() => widget.api.check(_m, order.id), done: 'Checked again.'),
              child: const Text('Check again'),
            )
          : null,
      children: [
        Text(order.isSheets
            ? '${order.pupils.length} pupils · ${order.leftOutCount} left out'
            : '${order.pupils.length} pupils · ${order.problemCount} with a problem · ${order.leftOutCount} left out'),
        if (flagged.isEmpty) Text(order.isSheets ? "Nobody is on these classes' lists for the term." : 'Every card is ready.'),
        for (final pupil in flagged)
          ListTile(
            key: Key('print-pupil-${pupil.studentId}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(pupil.leftOut
                ? Icons.person_off_outlined
                : order.isSheets
                    ? Icons.person_outline
                    : pupil.copyReplaced
                        ? Icons.published_with_changes
                        : Icons.warning_amber_rounded),
            title: Text('${pupil.name} (${pupil.className})'),
            subtitle: Text(pupil.leftOut
                ? 'Left out: ${pupil.leftOutReason}'
                : order.isSheets
                    ? pupil.admissionNumber
                    : pupil.copyReplaced
                        ? order.isIdCards
                            ? "This pupil's card was replaced or cancelled since the files were made."
                            : 'The card was reopened for correction after approval. The printed copy is out of date.'
                        : pupil.problems.map((p) => p.message).join(' ')),
            trailing: !order.may.pupils
                ? null
                : pupil.leftOut
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => widget.api.include(_m, order.id, pupil.studentId), done: '${pupil.name} put back.'),
                        child: const Text('Put back'),
                      )
                    : TextButton(
                        onPressed: _busy
                            ? null
                            : () => _reasoned('Leave out ${pupil.name}?', 'Why', 'Leave out',
                                (reason) => widget.api.leaveOut(_m, order.id, pupil.studentId, reason),
                                done: '${pupil.name} left out.'),
                        child: const Text('Leave out'),
                      ),
          ),
      ],
    );
  }

  Widget _files(PrintOrder order) => PrintSectionCard(title: 'Files', children: [
        Text(switch (order.filesStatus) {
          'making' => 'Being made...',
          'ready' => 'Ready. Open each file to check it before approving.',
          'failed' => 'Could not be made. ${order.filesError}',
          _ => 'Made when the order is sent for approval.',
        }),
        for (final file in order.files)
          ListTile(
            key: Key('print-file-${file.id}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(file.isLabels ? Icons.label_outline : Icons.picture_as_pdf_outlined),
            title: Text(file.label),
            subtitle: Text(file.detail(order.unit)),
            trailing: const Icon(Icons.open_in_new),
            onTap: _busy ? null : () => _openFile(order, file),
          ),
      ]);
}
