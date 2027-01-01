import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../data/print_orders_api.dart';
import '../domain/print_order.dart';

/// A picked proof of payment: its name and bytes.
class PickedProof {
  const PickedProof({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

typedef ProofPicker = Future<PickedProof?> Function();
typedef LinkOpener = Future<bool> Function(Uri url);

Future<PickedProof?> pickProofFile() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    dialogTitle: 'Proof of the transfer',
  );
  if (file == null) return null;
  return PickedProof(name: file.name, bytes: await file.readAsBytes());
}

/// A photo of what was wrong with an order, sent with the problem the school reports.
Future<PickedProof?> pickProblemPhoto() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png'],
    dialogTitle: 'Photo of the problem',
  );
  if (file == null) return null;
  return PickedProof(name: file.name, bytes: await file.readAsBytes());
}

Future<bool> openExternalLink(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

/// Paying for an approved order: SkulGen's Paystack checkout, or a bank transfer to SkulGen's account with its
/// proof. The server sets the amount. Pops with the order as it now is, or null when nothing was started.
class PrintPaySheet extends StatefulWidget {
  const PrintPaySheet({
    super.key,
    required this.membership,
    required this.api,
    required this.order,
    required this.pickProof,
    required this.openLink,
    this.proofRetryDelay = const Duration(seconds: 2),
  });

  final SchoolMembership membership;
  final PrintOrdersApi api;
  final PrintOrder order;
  final ProofPicker pickProof;
  final LinkOpener openLink;
  final Duration proofRetryDelay;

  @override
  State<PrintPaySheet> createState() => _PrintPaySheetState();
}

class _PrintPaySheetState extends State<PrintPaySheet> {
  late String _part = 'due';
  String? _problem;
  bool _busy = false;
  PickedProof? _proof;
  final _note = TextEditingController();

  PrintPaymentInfo get _payment => widget.order.payment!;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  int get _amount {
    if (_part == 'full') return _payment.balanceMinor;
    return _payment.depositDueMinor > 0 ? _payment.depositDueMinor : _payment.balanceMinor;
  }

  String? get _partForServer => _part == 'full' ? 'full' : null;

  Future<void> _run(Future<PrintOrder> Function() work, {required bool openCheckout}) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final order = await work();
      final started = order.startedPayment;
      if (openCheckout && started != null && started.checkoutUrl.isNotEmpty) {
        // If it does not open, the order's page offers "Go back to the checkout".
        await widget.openLink(Uri.parse(started.checkoutUrl));
      }
      if (mounted) Navigator.of(context).pop(order);
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Try again when you are connected.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _payOnline() => _run(
        () => widget.api.pay(widget.membership, widget.order.id, method: 'paystack', part: _partForServer),
        openCheckout: true,
      );

  Future<void> _chooseProof() async {
    final picked = await widget.pickProof();
    if (picked == null || !mounted) return;
    if (proofMimeType(picked.bytes) == null) {
      setState(() => _problem = 'Choose a PDF, JPEG or PNG of the transfer.');
      return;
    }
    if (picked.bytes.length > PrintOrdersApi.proofMaxBytes) {
      setState(() => _problem = 'That file is larger than 10 MB. Choose a smaller one.');
      return;
    }
    setState(() {
      _proof = picked;
      _problem = null;
    });
  }

  Future<void> _sendTransfer() async {
    final proof = _proof;
    if (proof == null) {
      setState(() => _problem = 'Add the proof of the transfer first.');
      return;
    }
    await _run(() async {
      final type = proofMimeType(proof.bytes)!;
      final assetId = await widget.api.uploadProof(widget.membership, widget.order.id,
          bytes: proof.bytes, fileName: proof.name, mimeType: type);
      // The media service checks a new file before it counts; wait a moment for it.
      for (var attempt = 0;; attempt++) {
        try {
          return await widget.api.pay(widget.membership, widget.order.id,
              method: 'transfer', part: _partForServer, proofAssetId: assetId, note: _note.text.trim());
        } on ApiException catch (error) {
          if (error.code != 'proof_not_ready' || attempt >= 4) rethrow;
          await Future<void>.delayed(widget.proofRetryDelay);
        }
      }
    }, openCheckout: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final payment = _payment;
    final transfer = payment.transfer;
    final canChooseFull = payment.depositDueMinor > 0 && payment.balanceMinor > payment.depositDueMinor;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('Pay for ${widget.order.reference}', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (canChooseFull)
            Wrap(spacing: 8, children: [
              ChoiceChip(
                key: const Key('print-pay-deposit'),
                label: Text('Deposit ${printMoney(payment.depositDueMinor)}'),
                selected: _part == 'due',
                onSelected: (_) => setState(() => _part = 'due'),
              ),
              ChoiceChip(
                key: const Key('print-pay-full'),
                label: Text('Everything ${printMoney(payment.balanceMinor)}'),
                selected: _part == 'full',
                onSelected: (_) => setState(() => _part = 'full'),
              ),
            ])
          else
            Text(
              payment.depositDueMinor > 0 ? 'The deposit: ${printMoney(_amount)}' : 'What is left to pay: ${printMoney(_amount)}',
              key: const Key('print-pay-amount'),
              style: theme.textTheme.titleMedium,
            ),
          const SizedBox(height: 4),
          Text(
            payment.depositDueMinor > 0
                ? 'The order is confirmed as soon as the deposit is in. The rest is paid before it is sent out.'
                : 'The order is sent out once everything is paid.',
            style: theme.textTheme.bodySmall,
          ),
          if (!payment.online && transfer == null) ...[
            const SizedBox(height: 16),
            const Text('SkulGen has not switched on paying yet. Try again later.', key: Key('print-pay-none')),
          ],
          if (payment.online) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('print-pay-online'),
              onPressed: _busy ? null : _payOnline,
              icon: const Icon(Icons.credit_card),
              label: Text('Pay ${printMoney(_amount)} online'),
            ),
            Text('Card, bank app or USSD, on SkulGen\'s Paystack page.', style: theme.textTheme.bodySmall),
          ],
          if (transfer != null) ...[
            const Divider(height: 32),
            Text('Or pay by bank transfer', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            _AccountLine(label: 'Bank', value: transfer.bank),
            _AccountLine(label: 'Account name', value: transfer.accountName),
            _AccountLine(label: 'Account number', value: transfer.accountNumber, copy: true),
            _AccountLine(label: 'Write on the transfer', value: transfer.narration, copy: true),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('print-pay-proof'),
              onPressed: _busy ? null : _chooseProof,
              icon: const Icon(Icons.attach_file),
              label: Text(_proof == null ? 'Add the proof (PDF or picture)' : _proof!.name),
            ),
            TextField(
              key: const Key('print-pay-note'),
              controller: _note,
              maxLength: 300,
              decoration: const InputDecoration(labelText: "Payer's name or note (optional)"),
            ),
            FilledButton(
              key: const Key('print-pay-transfer'),
              onPressed: _busy || _proof == null ? null : _sendTransfer,
              child: Text(_busy ? 'Sending...' : 'I have made the transfer'),
            ),
            Text('SkulGen checks the transfer, then it counts.', style: theme.textTheme.bodySmall),
          ],
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_problem!, key: const Key('print-pay-problem'), style: TextStyle(color: theme.colorScheme.error)),
            ),
        ]),
      ),
    );
  }
}

class _AccountLine extends StatelessWidget {
  const _AccountLine({required this.label, required this.value, this.copy = false});

  final String label;
  final String value;
  final bool copy;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(width: 150, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w600))),
        if (copy)
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$label copied.')));
            },
          ),
      ]);
}
