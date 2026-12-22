import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../staff_clock/data/gate_terminal_repository.dart';
import '../../staff_clock/domain/gate_terminal_models.dart';
import '../domain/fingerprint_models.dart';

/// "7:20 am", as parents and the gate read times.
String fingerprintTime(DateTime at) {
  final local = at.toLocal();
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  return '$hour:${local.minute.toString().padLeft(2, '0')} ${local.hour < 12 ? 'am' : 'pm'}';
}

/// "3 Mar 2026", for when something was registered.
String fingerprintDate(DateTime at) => gateDate(at.toLocal());

class FingerprintNotice extends StatelessWidget {
  const FingerprintNotice({super.key, required this.message, required this.problem});

  final String message;
  final bool problem;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('fingerprint-notice'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: problem ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            problem ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: problem ? scheme.onErrorContainer : scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: problem ? scheme.onErrorContainer : scheme.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// One titled card on the Fingerprint Reader screen.
class FingerprintSection extends StatelessWidget {
  const FingerprintSection({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// The readers SkulGen activated for the school, the ones in use, and the owner's orders.
class FingerprintReadersCard extends StatelessWidget {
  const FingerprintReadersCard({
    super.key,
    required this.snapshot,
    required this.orders,
    required this.busy,
    this.onOrder,
    this.onCancelOrder,
  });

  final FingerprintSnapshot snapshot;
  final List<GateOrder> orders;
  final bool busy;
  final VoidCallback? onOrder;
  final void Function(GateOrder order)? onCancelOrder;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final open = orders.where((order) => order.isOpen || !order.confirmed).toList();
    final shown = [...open, ...orders.where((order) => !(order.isOpen || !order.confirmed)).take(3)];
    return FingerprintSection(
      title: 'The school\'s readers',
      children: [
        Text(
          snapshot.hasPlaces
              ? '${snapshot.readersAllowed} reader${snapshot.readersAllowed == 1 ? '' : 's'} activated by SkulGen · '
                  '${snapshot.readers.length} in use.'
              : 'Fingerprint readers are an add-on, priced separately from your SkulGen plan. SkulGen supplies '
                  'the reader, activates it for your school and shows you how to use it. It plugs into an Android '
                  'phone or tablet, or connects by Bluetooth.',
        ),
        for (final reader in snapshot.readers)
          ListTile(
            key: ValueKey('fingerprint-reader-${reader.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(switch (reader.kind) {
              'bluetooth' => Icons.bluetooth_rounded,
              'pc' => Icons.computer_rounded,
              _ => Icons.usb_rounded,
            }),
            title: Text(reader.label.isEmpty ? reader.id : reader.label),
            subtitle: Text(
              reader.confirmed
                  ? [
                      reader.id,
                      if (reader.registeredByName.isNotEmpty) 'connected by ${reader.registeredByName}',
                    ].join(' · ')
                  : 'Waiting to reach the school. It is sent as soon as this device is online.',
            ),
          ),
        for (final order in shown)
          ListTile(
            key: ValueKey('fingerprint-order-${order.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              order.isOpen || !order.confirmed ? Icons.local_shipping_outlined : Icons.receipt_long_outlined,
            ),
            title: Text('Order: ${order.headline}'),
            subtitle: Text(
              [order.progress, if (order.statusNote.isNotEmpty) 'SkulGen: ${order.statusNote}'].join('\n'),
            ),
            trailing: onCancelOrder != null && order.cancellable
                ? IconButton(
                    tooltip: 'Cancel this order',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: busy ? null : () => onCancelOrder!(order),
                  )
                : null,
          ),
        const SizedBox(height: 8),
        if (onOrder != null)
          OutlinedButton.icon(
            key: const ValueKey('fingerprint-order'),
            onPressed: busy ? null : onOrder,
            icon: const Icon(Icons.add_shopping_cart_rounded),
            label: Text(snapshot.hasPlaces || open.isNotEmpty ? 'Order more readers' : 'Order fingerprint readers'),
          )
        else if (!snapshot.hasPlaces)
          Text('The school owner can order readers from SkulGen in the app.', style: text.bodySmall),
      ],
    );
  }
}

/// Asks the owner how many readers and how SkulGen reaches them. Null when they cancel.
Future<({int quantity, String phone, String note})?> showFingerprintOrderDialog(BuildContext context) async {
  final phone = TextEditingController(), note = TextEditingController();
  var quantity = 1;
  final send = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: const Text('Order fingerprint readers'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SkulGen supplies the readers and activates them for your school. They are priced separately '
                'from your subscription. SkulGen will call you with the price before anything is delivered; '
                'placing an order does not charge you anything.',
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(child: Text('How many readers')),
                  DropdownButton<int>(
                    key: const ValueKey('fingerprint-order-quantity'),
                    value: quantity,
                    onChanged: (value) => setDialogState(() => quantity = value ?? 1),
                    items: [
                      for (var n = 1; n <= GateTerminalRepository.maxTerminals; n++)
                        DropdownMenuItem(value: n, child: Text('$n')),
                    ],
                  ),
                ],
              ),
              TextField(
                key: const ValueKey('fingerprint-order-phone'),
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone number SkulGen should call'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Anything SkulGen should know',
                  hintText: 'Which gates, USB or Bluetooth, best time to call',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('fingerprint-order-send'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Send order'),
          ),
        ],
      ),
    ),
  );
  // Not disposed here: the dialog is still animating away and uses them until it is gone.
  return send == true ? (quantity: quantity, phone: phone.text, note: note.text) : null;
}

Future<bool> confirmFingerprintAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Keep')),
          FilledButton(
            key: const ValueKey('fingerprint-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ==
    true;

/// Somebody's own registration (or, for a parent, their child's): which fingers, who agreed,
/// and the way to have them removed.
class OwnFingerprintCard extends StatelessWidget {
  const OwnFingerprintCard({
    super.key,
    required this.person,
    required this.busy,
    this.onRemove,
    this.title = 'Your fingerprints',
    this.removeLabel = 'Remove my fingerprints',
  });

  final FingerprintPerson person;
  final bool busy;
  final VoidCallback? onRemove;
  final String title;
  final String removeLabel;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return FingerprintSection(
      title: title,
      children: [
        Text(
          'Registered at the school\'s fingerprint reader: ${person.fingers.map((f) => f.label.toLowerCase()).join(' and ')}. '
          'It is kept locked on the school\'s server and used only to record arriving and leaving.',
        ),
        if (person.consentFrom.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              [
                'Agreed by ${person.consentFrom}',
                if (person.consentAt != null) 'on ${fingerprintDate(person.consentAt!)}',
                if (person.consentRecordedByName.isNotEmpty) '(recorded by ${person.consentRecordedByName})',
              ].join(' '),
              style: text.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        if (onRemove != null)
          OutlinedButton.icon(
            key: const ValueKey('fingerprint-remove-own'),
            onPressed: busy ? null : onRemove,
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(removeLabel),
          )
        else
          Text('Removing it needs a connection to the school.', style: text.bodySmall),
      ],
    );
  }
}

/// A recognised person's passport photograph, or their initials when there is none.
class FingerprintFace extends StatelessWidget {
  const FingerprintFace({super.key, required this.name, this.photo, this.size = 72});

  final String name;
  final Uint8List? photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final initials = name
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: size,
        height: size * 4 / 3,
        child: photo != null
            ? Image.memory(photo!, fit: BoxFit.cover, gaplessPlayback: true)
            : ColoredBox(
                color: scheme.primaryContainer,
                child: Center(
                  child: Text(
                    initials.isEmpty ? '?' : initials,
                    style: TextStyle(
                      fontSize: size / 3,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
