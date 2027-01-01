import 'package:flutter/material.dart';

import '../domain/print_order.dart';
import 'print_order_sections.dart';

/// Reprints (print.md 6): a reprint is a new order linked to the one it reprints. Whose fault it was decides who
/// pays: the school reprints its own mistakes at the normal price; the printer's mistakes and damage on the way are
/// reported as a problem, and SkulGen reprints those free, delivery included.

/// What a reprint reprints, and the reprints made of an order. [onOpen] opens an order by its id and reference.
class PrintReprintSection extends StatelessWidget {
  const PrintReprintSection({super.key, this.reprint, this.reprints = const [], required this.onOpen});

  final PrintReprintInfo? reprint;
  final List<PrintReprintRef> reprints;
  final void Function(String id, String reference) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final of = reprint;
    return PrintSectionCard(
      title: of != null ? 'Reprint' : 'Reprints of this order',
      children: [
        if (of != null) ...[
          ListTile(
            key: const Key('print-reprint-of'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.replay),
            title: Text('Reprint of ${of.ofReference}'),
            subtitle: Text(of.reasonLabel),
            trailing: of.ofId.isEmpty ? null : const Icon(Icons.chevron_right),
            onTap: of.ofId.isEmpty ? null : () => onOpen(of.ofId, of.ofReference),
          ),
          Text(
            of.free
                ? 'Free: SkulGen reprints it at its own cost, delivery too. Check it and approve it as usual; there is '
                      'nothing to pay.'
                : 'At the normal price, as a new order. Check it and approve it as usual.',
            key: const Key('print-reprint-who-pays'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (of != null && reprints.isNotEmpty) const Divider(),
        for (final made in reprints)
          ListTile(
            key: Key('print-reprint-made-${made.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.replay),
            title: Text(made.reference),
            subtitle: Text([made.stateLabel, if (made.free) 'free'].join(' · ')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onOpen(made.id, made.reference),
          ),
      ],
    );
  }
}

/// What the school chose to reprint: pupils, or a number of sheets, and a note.
typedef PrintReprintChoice = ({List<String> studentIds, int? quantity, String note});

/// Asks what to reprint from [order]: the pupils it printed, or for blank and extra sheets how many. Pops with the
/// choice, or null.
Future<PrintReprintChoice?> askPrintReprint(BuildContext context, PrintOrder order) => showDialog<PrintReprintChoice>(
  context: context,
  builder: (context) => _ReprintDialog(order: order),
);

class _ReprintDialog extends StatefulWidget {
  const _ReprintDialog({required this.order});

  final PrintOrder order;

  @override
  State<_ReprintDialog> createState() => _ReprintDialogState();
}

class _ReprintDialogState extends State<_ReprintDialog> {
  final _quantity = TextEditingController();
  final _note = TextEditingController();
  final Set<String> _chosen = {};

  List<PrintPupil> get _printed => [
    for (final pupil in widget.order.pupils)
      if (!pupil.leftOut) pupil,
  ];

  int? get _count {
    final value = int.tryParse(_quantity.text.trim());
    return value != null && value > 0 ? value : null;
  }

  bool get _ready => widget.order.reprintsByNumber ? _count != null : _chosen.isNotEmpty;

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byNumber = widget.order.reprintsByNumber;
    final printed = _printed;
    return AlertDialog(
      title: const Text('Order a reprint'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "A reprint of the school's own mistake is a new order at the normal price. If the printer made a mistake, "
              'or something was damaged on the way, report a problem instead: SkulGen reprints those free.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (byNumber)
              TextField(
                key: const Key('print-reprint-quantity'),
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'How many ${widget.order.unit.isEmpty ? 'sheets' : '${widget.order.unit}s'}',
                ),
                onChanged: (_) => setState(() {}),
              )
            else if (printed.isEmpty)
              const Text('No pupils were printed in this order.')
            else ...[
              Row(
                children: [
                  Expanded(child: Text('${_chosen.length} of ${printed.length} chosen')),
                  TextButton(
                    key: const Key('print-reprint-all'),
                    onPressed: () => setState(
                      () => _chosen.length == printed.length
                          ? _chosen.clear()
                          : _chosen.addAll(printed.map((p) => p.studentId)),
                    ),
                    child: Text(_chosen.length == printed.length ? 'None' : 'All'),
                  ),
                ],
              ),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final pupil in printed)
                        CheckboxListTile(
                          key: Key('print-reprint-pupil-${pupil.studentId}'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _chosen.contains(pupil.studentId),
                          title: Text(pupil.name),
                          subtitle: Text(pupil.className),
                          onChanged: (on) => setState(
                            () => on == true ? _chosen.add(pupil.studentId) : _chosen.remove(pupil.studentId),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            TextField(
              key: const Key('print-reprint-note'),
              controller: _note,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'What was wrong (optional)'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Back')),
        FilledButton(
          key: const Key('print-reprint-confirm'),
          onPressed: _ready
              ? () => Navigator.of(context).pop((
                  studentIds: byNumber
                      ? const <String>[]
                      : [
                          for (final p in printed)
                            if (_chosen.contains(p.studentId)) p.studentId,
                        ],
                  quantity: byNumber ? _count : null,
                  note: _note.text.trim(),
                ))
              : null,
          child: const Text('Make the reprint'),
        ),
      ],
    );
  }
}
