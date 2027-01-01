import 'dart:math';

import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../data/print_order_choices.dart';
import '../data/print_orders_api.dart';
import '../domain/print_order.dart';

/// Starts a report card print order: what to print, for which term and classes, and the product's choices. (Exam
/// sheets have their own form, new_sheet_order_page.dart.) The server makes a
/// draft, counts the pupils and checks every card; the school fixes or leaves out any problem before sending it for
/// approval. Pops with the new order. Given [editing] (a draft), it changes that draft's classes, choices, rush and
/// note instead; the product and term stay.
class NewPrintOrderPage extends StatefulWidget {
  const NewPrintOrderPage({
    super.key,
    required this.membership,
    required this.api,
    required this.loadChoices,
    this.editing,
  });

  final SchoolMembership membership;
  final PrintOrdersApi api;
  final PrintChoicesLoader loadChoices;
  final PrintOrder? editing;

  @override
  State<NewPrintOrderPage> createState() => _NewPrintOrderPageState();
}

String newPrintRequestId() {
  final random = Random.secure();
  return 'print-${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(0x7fffffff).toRadixString(36)}';
}

class _NewPrintOrderPageState extends State<NewPrintOrderPage> {
  List<PrintProduct>? _products;
  PrintOrderChoices? _choices;
  String? _problem;
  bool _busy = false;

  PrintProduct? _product;
  String? _termId;
  final Set<String> _classIds = {};
  final Map<String, String> _options = {};
  bool _rush = false;
  final _note = TextEditingController();

  /// One id for this form, so tapping "Start the order" twice makes one order.
  final String _requestId = newPrintRequestId();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final products = [for (final p in await widget.api.products(widget.membership)) if (!p.isSheet) p];
      final choices = await widget.loadChoices();
      if (!mounted) return;
      final editing = widget.editing;
      setState(() {
        _products = products;
        _choices = choices;
        _problem = products.isEmpty ? 'SkulGen has nothing on sale to print just now.' : null;
        _termId = editing?.termId ?? choices.currentTerm?.id;
        final product = editing == null ? products.firstOrNull : products.where((p) => p.code == editing.product).firstOrNull;
        if (product != null) _choose(product);
        if (editing != null) {
          _classIds.addAll(editing.classes.map((c) => c.id));
          _options.addAll(editing.options);
          _rush = editing.rush;
          _note.text = editing.note;
        }
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Print orders need a connection.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  void _choose(PrintProduct product) {
    _product = product;
    _options
      ..clear()
      ..addAll({for (final option in product.options) option.key: option.defaultChoice});
  }

  Future<void> _start() async {
    final product = _product;
    final termId = _termId;
    if (product == null || termId == null || _classIds.isEmpty) {
      setState(() => _problem = 'Choose the term and at least one class.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final editing = widget.editing;
      final order = editing != null
          ? await widget.api.change(widget.membership, editing.id,
              classIds: _classIds.toList(), options: Map.of(_options), rush: _rush, note: _note.text.trim())
          : await widget.api.create(
              widget.membership,
              requestId: _requestId,
              product: product.code,
              termId: termId,
              classIds: _classIds.toList(),
              options: Map.of(_options),
              rush: _rush,
              note: _note.text.trim(),
            );
      if (mounted) Navigator.of(context).pop(order);
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Try again when you are connected.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final products = _products;
    final choices = _choices;
    return Scaffold(
      appBar: AppBar(title: Text(widget.editing == null ? 'New print order' : 'Change ${widget.editing!.reference}')),
      body: products == null || choices == null
          ? Center(
              child: _problem == null
                  ? const CircularProgressIndicator()
                  : Padding(padding: const EdgeInsets.all(24), child: Text(_problem!, key: const Key('new-print-problem'))),
            )
          : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
              if (products.length > 1 && widget.editing == null) ...[
                Text('What to print', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final product in products)
                    ChoiceChip(
                      key: Key('new-print-product-${product.code}'),
                      label: Text(product.name),
                      selected: _product?.code == product.code,
                      onSelected: (_) => setState(() => _choose(product)),
                    ),
                ]),
              ] else
                Text(_product?.name ?? products.first.name, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              if (widget.editing != null)
                Text('Term: ${widget.editing!.termName} ${widget.editing!.sessionName}'.trim())
              else if (choices.terms.isEmpty)
                const Text('This device has no terms yet. Sync, then try again.')
              else
                DropdownButtonFormField<String>(
                  key: const Key('new-print-term'),
                  isExpanded: true,
                  initialValue: _termId,
                  decoration: const InputDecoration(labelText: 'Term'),
                  items: [
                    for (final term in choices.terms)
                      DropdownMenuItem(
                        value: term.id,
                        child: Text([term.name, term.detail].where((p) => p.isNotEmpty).join(', '), overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => setState(() => _termId = value),
                ),
              const SizedBox(height: 16),
              Text('Classes', style: theme.textTheme.titleSmall),
              Text('Each class gets its own file, with its cards in order.', style: theme.textTheme.bodySmall),
              if (choices.classes.isEmpty) const Text('This device has no classes yet. Sync, then try again.'),
              for (final item in choices.classes)
                CheckboxListTile(
                  key: Key('new-print-class-${item.id}'),
                  value: _classIds.contains(item.id),
                  title: Text(item.name),
                  subtitle: item.detail.isEmpty ? null : Text(item.detail),
                  onChanged: (on) => setState(() => on == true ? _classIds.add(item.id) : _classIds.remove(item.id)),
                ),
              for (final option in _product?.choosable ?? const <PrintProductOption>[]) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: Key('new-print-option-${option.key}'),
                  isExpanded: true,
                  initialValue: _options[option.key],
                  decoration: InputDecoration(labelText: option.label),
                  items: [
                    for (final entry in option.choices.entries)
                      DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (value) => setState(() => _options[option.key] = value ?? option.defaultChoice),
                ),
              ],
              SwitchListTile(
                key: const Key('new-print-rush'),
                contentPadding: EdgeInsets.zero,
                value: _rush,
                title: const Text('Rush'),
                subtitle: const Text('Printed sooner, for an extra charge shown in the price.'),
                onChanged: (on) => setState(() => _rush = on),
              ),
              TextField(
                key: const Key('new-print-note'),
                controller: _note,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Note for SkulGen (optional)'),
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_problem!, key: const Key('new-print-problem'), style: TextStyle(color: theme.colorScheme.error)),
                ),
              FilledButton(
                key: const Key('new-print-start'),
                onPressed: _busy ? null : _start,
                child: Text(_busy ? 'Saving...' : widget.editing == null ? 'Start the order' : 'Save the changes'),
              ),
              const SizedBox(height: 8),
              Text(
                'Nothing is charged yet. The server counts the pupils and checks each card first.',
                style: theme.textTheme.bodySmall,
              ),
            ]),
    );
  }
}
