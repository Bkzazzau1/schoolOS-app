import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/print_order_choices.dart';
import '../data/print_orders_api.dart';
import '../domain/print_order.dart';
import '../domain/print_package.dart';
import 'new_print_order_page.dart';
import 'new_sheet_order_page.dart';
import 'print_order_page.dart';
import 'print_order_sections.dart';

/// SkulGen Print orders: the school's orders, newest first, and a new one. Whoever only pays sees approved orders,
/// and no "New order" button. Everything here needs a connection: the server counts, checks and prices each order.
class PrintOrdersPage extends StatefulWidget {
  const PrintOrdersPage({
    super.key,
    required this.membership,
    required this.api,
    required this.loadChoices,
    this.canPrepare = true,
    this.printer = printPdfBytes,
    this.pickProof,
    this.openLink,
  });

  final SchoolMembership membership;
  final PrintOrdersApi? api;
  final PrintChoicesLoader loadChoices;

  /// Whether to offer "New order" (the server refuses anyone who may not prepare orders anyway).
  final bool canPrepare;
  final PdfPrinter printer;
  final ProofPicker? pickProof;
  final LinkOpener? openLink;

  @override
  State<PrintOrdersPage> createState() => _PrintOrdersPageState();
}

class _PrintOrdersPageState extends State<PrintOrdersPage> {
  List<PrintOrder>? _orders;
  PrintPackage? _package;
  String? _problem;
  bool _notOpen = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final orders = await api.orders(widget.membership);
      final package = await _latestPackage(api);
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _package = package;
        _problem = null;
        _notOpen = false;
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Print orders need a connection.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _notOpen = error.code == 'print_not_open';
        _problem = _notOpen ? null : error.message;
      });
    } catch (_) {
      if (mounted) setState(() => _problem = 'The orders could not be loaded.');
    }
  }

  /// The school's package for its latest term, if SkulGen gave it one. A server without packages yet, or any
  /// trouble reading them, shows none: the orders matter more.
  Future<PrintPackage?> _latestPackage(PrintOrdersApi api) async {
    try {
      final packages = await api.packages(widget.membership);
      return packages.isEmpty ? null : packages.first;
    } catch (_) {
      return null;
    }
  }

  Future<void> _open(PrintOrder order) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PrintOrderPage(
        membership: widget.membership,
        api: widget.api!,
        orderId: order.id,
        title: order.reference,
        loadChoices: widget.loadChoices,
        printer: widget.printer,
        pickProof: widget.pickProof ?? pickProofFile,
        openLink: widget.openLink ?? openExternalLink,
      ),
    ));
    await _load();
  }

  Future<void> _new() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              key: const Key('print-order-new-cards'),
              leading: const Icon(Icons.description_outlined),
              title: const Text('Report cards'),
              subtitle: const Text("The term's released cards, class by class."),
              onTap: () => Navigator.of(context).pop('report_card'),
            ),
            ListTile(
              key: const Key('print-order-new-sheets'),
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('Exam sheets'),
              subtitle: const Text('Answer booklets and sheets, objective and graph sheets, blank or named.'),
              onTap: () => Navigator.of(context).pop('exam_sheet'),
            ),
            ListTile(
              key: const Key('print-order-new-id-cards'),
              leading: const Icon(Icons.badge_outlined),
              title: const Text('Plastic ID cards'),
              subtitle: const Text("PVC cards in the school's ID card design, class by class."),
              onTap: () => Navigator.of(context).pop(printIdCardKind),
            ),
          ]),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final made = await Navigator.of(context).push<PrintOrder>(MaterialPageRoute(
      builder: (_) => kind == 'exam_sheet'
          ? NewSheetOrderPage(membership: widget.membership, api: widget.api!, loadChoices: widget.loadChoices)
          : NewPrintOrderPage(
              membership: widget.membership,
              api: widget.api!,
              loadChoices: widget.loadChoices,
              kind: kind,
            ),
    ));
    await _load();
    if (made != null && mounted) await _open(made);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.api == null) {
      return const _Message(
        key: Key('print-orders-no-server'),
        icon: Icons.cloud_off_outlined,
        text: "Print orders need your school's server. Connect this app to it to order printed report cards and exam "
            'sheets.',
      );
    }
    if (_notOpen) {
      return const _Message(
        key: Key('print-orders-not-open'),
        icon: Icons.lock_clock_outlined,
        text: 'SkulGen Print orders are not open for your school yet. Ask SkulGen to turn them on.',
      );
    }
    final orders = _orders;
    if (orders == null) {
      return _problem == null
          ? const Center(child: CircularProgressIndicator())
          : _Message(key: const Key('print-orders-problem'), icon: Icons.error_outline, text: _problem!, onRetry: _load);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
        Row(children: [
          Expanded(
            child: Text(
              widget.canPrepare
                  ? 'Order printed report cards and exam sheets. The server checks and prices the order; you approve '
                      'the files before paying.'
                  : 'Approved print orders waiting for payment, and their progress.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (widget.canPrepare) ...[
            const SizedBox(width: 12),
            FilledButton.icon(
              key: const Key('print-order-new'),
              onPressed: _new,
              icon: const Icon(Icons.add),
              label: const Text('New order'),
            ),
          ],
        ]),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        if (_package != null) ...[const SizedBox(height: 12), PrintPackageCard(package: _package!)],
        const SizedBox(height: 12),
        if (orders.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text('No print orders yet.', key: const Key('print-orders-empty'), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
          ),
        for (final order in orders)
          Card(
            child: ListTile(
              key: Key('print-order-${order.id}'),
              leading: Icon(_icon(order.state)),
              title: Text('${order.reference} · ${order.productName}'),
              subtitle: Text([
                order.classNames,
                '${order.termName} ${order.sessionName}'.trim(),
                order.units,
                if (order.isReprint) 'reprint',
                if (order.totalMinor != null) printMoney(order.totalMinor),
                if (order.balanceMinor > 0 && order.approvedAt != null) '${printMoney(order.balanceMinor)} to pay',
              ].where((part) => part.isNotEmpty).join(' · ')),
              trailing: PrintStateChip(state: order.state, label: order.stateLabel),
              onTap: () => _open(order),
            ),
          ),
      ]),
    );
  }
}

IconData _icon(String state) => switch (state) {
      'draft' => Icons.edit_note_outlined,
      'awaiting_approval' => Icons.fact_check_outlined,
      'awaiting_payment' => Icons.payments_outlined,
      'dispatched' => Icons.local_shipping_outlined,
      'delivered' || 'closed' => Icons.inventory_2_outlined,
      'cancelled' => Icons.cancel_outlined,
      'disputed' => Icons.report_problem_outlined,
      'on_hold' => Icons.pause_circle_outline,
      _ => Icons.print_outlined,
    };

class _Message extends StatelessWidget {
  const _Message({super.key, required this.icon, required this.text, this.onRetry});

  final IconData icon;
  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 42, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ]),
          ),
        ),
      );
}
