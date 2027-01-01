import 'package:flutter/material.dart';

import '../data/print_orders_api.dart';
import '../domain/print_order.dart';
import '../domain/print_package.dart';
import 'print_pay_sheet.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String printDay(DateTime? day) => day == null ? '-' : '${day.day} ${_months[day.month - 1]} ${day.year}';

String printMoment(DateTime? at) {
  if (at == null) return '-';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${printDay(at)}, ${two(at.hour)}:${two(at.minute)}';
}

/// What the school does next, in a sentence, from the order's state.
String printNextStep(PrintOrder order) => switch (order.state) {
      'draft' => order.problemCount > 0
          ? 'Fix each pupil with a problem (then "Check again"), or leave them out with a reason. Then send it for approval.'
          : 'Send it for approval when it is right. The files are made then.',
      'awaiting_approval' => order.filesMaking
          ? 'The files are being made. This usually takes under a minute: pull down to refresh.'
          : order.filesStatus == 'ready'
              ? 'Open the files and check them. Approving accepts them and the price.'
              : 'Waiting for the files.',
      'awaiting_payment' => (order.payment?.blocked == 'placeholder_price')
          ? 'Approved, but the price is not final yet, so it cannot be paid. SkulGen will set the real price.'
          : 'Approved. Pay the deposit to confirm the order.',
      'confirmed' || 'assigned' || 'in_production' || 'quality_check' =>
        'Confirmed. SkulGen is having it printed and will send it out.',
      'dispatched' => order.isIdCards
          ? 'It is on its way. Say when it arrives: the cards are valid from then, and scanning one says so.'
          : 'It is on its way. Say when it arrives, or report a problem with what came.',
      'delivered' => order.isIdCards
          ? "Delivered: the cards are valid now, and each pupil's older card stopped being valid. Report a problem "
              'if something is wrong with them.'
          : 'Delivered. Report a problem if something is wrong with it.',
      'disputed' => 'SkulGen is looking into the problem you reported.',
      'on_hold' => 'SkulGen has put this order on hold. See the history for why.',
      'cancelled' => 'This order was cancelled.',
      'closed' => 'This order is finished.',
      _ => '',
    };

class PrintSectionCard extends StatelessWidget {
  const PrintSectionCard({super.key, required this.title, required this.children, this.trailing});

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (trailing != null) trailing!,
            ]),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );
}

class PrintLine extends StatelessWidget {
  const PrintLine(this.label, this.value, {super.key, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w700) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: style)),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end, style: style)),
      ]),
    );
  }
}

/// The school's SkulGen Print package for a term: what it includes, and what is left. An order for the term uses it
/// first, and only the extra is charged; delivery always is, and what is left at the end of the term is lost.
class PrintPackageCard extends StatelessWidget {
  const PrintPackageCard({super.key, required this.package});

  final PrintPackage package;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PrintSectionCard(
      key: const Key('print-package'),
      title: 'Your ${package.name} package · ${package.term}',
      children: [
        Text(
          'For ${package.pupils} pupils. An order for this term uses what is left first, and only the extra is '
          'charged. Delivery is always charged, and what is left at the end of the term is not carried over.',
          style: theme.textTheme.bodySmall,
        ),
        if (package.placeholder)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'SkulGen has not set these quantities yet, so prices that use them are not final.',
              key: const Key('print-package-placeholder'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
            ),
          ),
        const SizedBox(height: 8),
        if (package.items.isEmpty) Text('This package includes no printing.', style: theme.textTheme.bodyMedium),
        for (final item in package.items)
          PrintLine(item.name, '${item.left} of ${item.included} left', key: Key('print-package-${item.product}')),
      ],
    );
  }
}

/// When the order should arrive, and the term's order deadline: an order approved after it is not refused, but the
/// school is told it may arrive after the term ends.
class PrintTimingNote extends StatelessWidget {
  const PrintTimingNote({super.key, required this.timing, required this.approved});

  final PrintTiming timing;
  final bool approved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final term = timing.termEndsOn == null ? '' : 'the term ends ${printDay(timing.termEndsOn)}';
    final warning = timing.afterDeadline
        ? (approved
            ? 'Approved after the order deadline for this term (${printDay(timing.orderBy)}; $term). It may arrive '
                'after the term ends.'
            : 'It is past the order deadline for this term (${printDay(timing.orderBy)}; $term). You can still order, '
                'but it may arrive after the term ends.')
        : timing.mayArriveAfterTermEnds
            ? 'It may arrive after the term ends on ${printDay(timing.termEndsOn)}.'
            : null;
    return PrintSectionCard(key: const Key('print-timing'), title: 'When it arrives', children: [
      Text(
        timing.arrivesAbout == null
            ? 'SkulGen will say when it is given to a printer.'
            : 'Should arrive about ${printDay(timing.arrivesAbout)}.',
        key: const Key('print-timing-arrives'),
      ),
      if (warning != null)
        Container(
          key: const Key('print-timing-late'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: theme.colorScheme.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
          child: Text(warning, style: TextStyle(color: theme.colorScheme.onTertiaryContainer)),
        )
      else if (!approved && timing.orderBy != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Approve it by ${printDay(timing.orderBy)} to be sure of it before $term.',
            key: const Key('print-timing-order-by'),
            style: theme.textTheme.bodySmall,
          ),
        ),
    ]);
  }
}

class PrintPriceSection extends StatelessWidget {
  const PrintPriceSection({super.key, required this.price});

  final PrintPrice price;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PrintSectionCard(title: price.isFinal ? 'Price (approved)' : 'Price', children: [
      if (price.placeholder)
        Container(
          key: const Key('print-price-placeholder'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: theme.colorScheme.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
          child: Text(
            'This price is not final: SkulGen has not set its real prices yet. Nobody can pay it.',
            style: TextStyle(color: theme.colorScheme.onTertiaryContainer),
          ),
        ),
      if (price.free)
        Container(
          key: const Key('print-price-free'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
          child: Text(
            'A free reprint: SkulGen pays for it, delivery too. There is nothing to pay.',
            style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
          ),
        ),
      if (price.free)
        PrintLine('${price.quantity} reprinted', 'Free')
      else if (price.includedQuantity > 0)
        PrintLine(
          'In your ${price.packageName} package${price.packageTerm.isEmpty ? '' : ' (${price.packageTerm})'}',
          '${price.includedQuantity} free',
          key: const Key('print-price-included'),
        )
      else if (price.packageName.isNotEmpty)
        Padding(
          key: const Key('print-price-package-used'),
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Nothing of this is left in your ${price.packageName} package for ${price.packageTerm}, so all of it is '
            'charged.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      if (!price.free && (price.chargedQuantity > 0 || price.includedQuantity == 0))
        PrintLine('${price.chargedQuantity} × ${printMoney(price.unitPriceMinor)}',
            printMoney(price.chargedQuantity * price.unitPriceMinor)),
      if (price.setupMinor > 0) PrintLine('Setup', printMoney(price.setupMinor)),
      if (price.rushMinor > 0) PrintLine('Rush', printMoney(price.rushMinor)),
      if (price.deliveryMinor > 0) PrintLine('Delivery', printMoney(price.deliveryMinor)),
      if (price.discountMinor > 0) PrintLine('Discount', '-${printMoney(price.discountMinor)}'),
      const Divider(),
      PrintLine('Total', printMoney(price.totalMinor), bold: true),
      if (!price.free) PrintLine('Deposit (${price.depositPercent}%)', printMoney(price.depositMinor)),
    ]);
  }
}

class PrintPaymentSection extends StatelessWidget {
  const PrintPaymentSection({super.key, required this.payment, required this.actions});

  final PrintPaymentInfo payment;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PrintSectionCard(title: 'Payment', children: [
      PrintLine('Paid', printMoney(payment.paidMinor)),
      if (payment.depositDueMinor > 0) PrintLine('Deposit still due', printMoney(payment.depositDueMinor), bold: true),
      PrintLine('Left to pay', printMoney(payment.balanceMinor)),
      if (payment.depositWaived) const Text('SkulGen let the deposit go for now.'),
      if (payment.balanceWaived) const Text('SkulGen let it go out before the rest is paid. It is still owed.'),
      if (payment.blocked.isNotEmpty && payment.blocked != 'paid' && payment.blockedMessage.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(payment.blockedMessage, key: const Key('print-payment-blocked'), style: theme.textTheme.bodySmall),
        ),
      if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
      for (final item in payment.items)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(item.method == 'transfer' ? Icons.account_balance_outlined : Icons.credit_card),
          title: Text('${printMoney(item.amountMinor)} · ${item.statusLabel}'),
          subtitle: Text([
            item.method == 'transfer' ? 'Bank transfer' : 'Online',
            item.part == 'deposit' ? 'deposit' : 'the rest',
            printMoment(item.paidAt ?? item.createdAt),
            if (item.by.isNotEmpty) item.by,
            if (item.problem.isNotEmpty) item.problem,
          ].join(' · ')),
        ),
    ]);
  }
}

class PrintDeliverySection extends StatelessWidget {
  const PrintDeliverySection({super.key, required this.delivery, required this.actions});

  final PrintDelivery delivery;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => PrintSectionCard(title: 'Delivery', children: [
        PrintLine('To go out by', printDay(delivery.dueOn)),
        if (delivery.dispatchedAt != null) PrintLine('Sent out', printMoment(delivery.dispatchedAt)),
        if (delivery.carrier.isNotEmpty) PrintLine('Sent with', delivery.carrier),
        if (delivery.tracking.isNotEmpty) PrintLine('Tracking', delivery.tracking),
        if (delivery.note.isNotEmpty) PrintLine('Note', delivery.note),
        if (delivery.deliveredAt != null) PrintLine('Delivered', printMoment(delivery.deliveredAt)),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
      ]);
}

class PrintProblemSection extends StatelessWidget {
  const PrintProblemSection({super.key, required this.problem});

  final PrintProblem problem;

  @override
  Widget build(BuildContext context) => PrintSectionCard(
        title: problem.isOpen ? 'Problem reported' : 'Problem answered',
        children: [
          PrintLine('What', problem.kindLabel),
          Text(problem.description),
          PrintLine('Reported', [problem.raisedBy, printMoment(problem.raisedAt)].where((p) => p.isNotEmpty).join(', ')),
          if (problem.hasPhoto)
            const Text('A photo went with it.', key: Key('print-problem-has-photo')),
          if (problem.isOpen)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('SkulGen will answer it here.'))
          else ...[
            const Divider(),
            PrintLine('SkulGen', problem.outcomeLabel, bold: true),
            Text(problem.resolution, key: const Key('print-problem-resolution')),
          ],
        ],
      );
}

class PrintHistorySection extends StatelessWidget {
  const PrintHistorySection({super.key, required this.events});

  final List<PrintEvent> events;

  @override
  Widget build(BuildContext context) => PrintSectionCard(title: 'History', children: [
        for (final event in events.reversed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(event.label),
            subtitle: Text([
              printMoment(event.at),
              if (event.by.isNotEmpty) event.by,
              if (event.reason.isNotEmpty) '"${event.reason}"',
            ].join(' · ')),
          ),
      ]);
}

/// Asks for a reason (required or not). Pops with the trimmed text, or null when cancelled.
Future<String?> askPrintReason(
  BuildContext context, {
  required String title,
  required String label,
  required String confirm,
  bool required = true,
  String? hint,
}) =>
    showDialog<String>(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        return StatefulBuilder(builder: (context, setState) {
          final ready = !required || controller.text.trim().isNotEmpty;
          return AlertDialog(
            title: Text(title),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (hint != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(hint)),
              TextField(
                key: const Key('print-reason'),
                controller: controller,
                autofocus: true,
                maxLength: 500,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(labelText: label),
                onChanged: (_) => setState(() {}),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Back')),
              FilledButton(
                key: const Key('print-reason-confirm'),
                onPressed: ready ? () => Navigator.of(context).pop(controller.text.trim()) : null,
                child: Text(confirm),
              ),
            ],
          );
        });
      },
    );

/// What went wrong with what came. Pops with (kind, description), or null.
/// What went wrong, in the school's words, and a photo of it if it adds one ([pickPhoto]: a JPEG or PNG up to 8 MB).
Future<(String, String, PickedProof?)?> askPrintProblem(BuildContext context, {ProofPicker? pickPhoto}) =>
    showDialog<(String, String, PickedProof?)>(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        var kind = 'missing';
        PickedProof? photo;
        String? photoProblem;
        return StatefulBuilder(builder: (context, setState) => AlertDialog(
              title: const Text('Report a problem'),
              content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final entry in printProblemKinds.entries)
                      ChoiceChip(
                        key: Key('print-problem-kind-${entry.key}'),
                        label: Text(entry.value),
                        selected: kind == entry.key,
                        onSelected: (_) => setState(() => kind = entry.key),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('print-problem-description'),
                    controller: controller,
                    maxLength: 2000,
                    maxLines: 4,
                    minLines: 2,
                    decoration: const InputDecoration(labelText: 'What went wrong', hintText: "For example: Primary 5A's box had 30 cards, not 32"),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (pickPhoto != null)
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                      OutlinedButton.icon(
                        key: const Key('print-problem-photo'),
                        onPressed: () async {
                          final picked = await pickPhoto();
                          if (picked == null) return;
                          final type = proofMimeType(picked.bytes);
                          setState(() {
                            final fits = (type == 'image/jpeg' || type == 'image/png') &&
                                picked.bytes.length <= PrintOrdersApi.problemPhotoMaxBytes;
                            photo = fits ? picked : null;
                            photoProblem = fits ? null : 'Choose a JPEG or PNG photo of up to 8 MB.';
                          });
                        },
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: Text(photo == null ? 'Add a photo' : 'Change the photo'),
                      ),
                      if (photo != null) ...[
                        Text(photo!.name, key: const Key('print-problem-photo-name')),
                        IconButton(
                          key: const Key('print-problem-photo-remove'),
                          tooltip: 'Remove the photo',
                          onPressed: () => setState(() => photo = null),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ]),
                  if (photoProblem != null)
                    Text(photoProblem!, key: const Key('print-problem-photo-refused'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ]),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Back')),
                FilledButton(
                  key: const Key('print-problem-send'),
                  onPressed: controller.text.trim().isEmpty
                      ? null
                      : () => Navigator.of(context).pop((kind, controller.text.trim(), photo)),
                  child: const Text('Send to SkulGen'),
                ),
              ],
            ));
      },
    );

/// The order's state as a small coloured label.
class PrintStateChip extends StatelessWidget {
  const PrintStateChip({super.key, required this.state, required this.label});

  final String state;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (state) {
      'awaiting_payment' || 'on_hold' => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      'disputed' => (scheme.errorContainer, scheme.onErrorContainer),
      'dispatched' || 'delivered' || 'confirmed' || 'assigned' || 'in_production' || 'quality_check' =>
        (scheme.primaryContainer, scheme.onPrimaryContainer),
      _ => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
      child: Text(label, style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}
