import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../data/print_order_choices.dart';
import '../data/print_orders_api.dart';
import '../domain/print_order.dart';
import 'new_print_order_page.dart' show newPrintRequestId;

/// Starts an exam sheet order from SkulGen Print (print.md 5): answer booklets, answer sheets (and extra sheets),
/// objective sheets or graph sheets, in the school's published design for them.
///
/// - Blank (or extra): a quantity, with a suggestion from the classes' pupils and subjects, in the design of the
///   section chosen. Every booklet still gets its own number.
/// - Named: one set for each pupil on the classes' lists that term (or one for each of the class's subjects), with the
///   name, admission number and class printed. The server counts them.
///
/// Pops with the new order. Given [editing] (a draft exam sheet order), it changes that draft instead; the sheet, the
/// kind and the term stay.
class NewSheetOrderPage extends StatefulWidget {
  const NewSheetOrderPage({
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
  State<NewSheetOrderPage> createState() => _NewSheetOrderPageState();
}

/// The most a blank order may ask for (the server's MAX_SHEET_QUANTITY).
const maxSheetQuantity = 20000;

class _NewSheetOrderPageState extends State<NewSheetOrderPage> {
  List<PrintProduct>? _products;
  PrintOrderChoices? _choices;
  String? _problem;
  bool _busy = false;

  PrintProduct? _product;
  String _kind = 'blank';
  String _section = '';
  String? _termId;
  final Set<String> _classIds = {};
  bool _perSubject = false;
  int _copies = 1;
  bool _rush = false;
  int _sheetsEach = 1;
  SheetSuggestion? _suggestion;
  bool _suggesting = false;
  final _quantity = TextEditingController();
  final _subject = TextEditingController();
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
    _quantity.dispose();
    _subject.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final products = [
        for (final p in await widget.api.products(widget.membership))
          if (p.isSheet) p,
      ];
      final choices = await widget.loadChoices();
      if (!mounted) return;
      final editing = widget.editing;
      final sheet = editing?.sheet;
      setState(() {
        _products = products;
        _choices = choices;
        _problem = products.isEmpty ? 'SkulGen does not print exam sheets just now.' : null;
        _termId = editing?.termId.isNotEmpty == true ? editing!.termId : choices.currentTerm?.id;
        _product = editing == null
            ? products.firstOrNull
            : products.where((p) => p.code == editing.product).firstOrNull;
        if (editing != null && sheet != null) {
          _kind = sheet.kind;
          _section = sheet.section;
          _perSubject = sheet.perSubject;
          _copies = sheet.copies;
          _subject.text = sheet.subject;
          _classIds.addAll(editing.classes.map((c) => c.id));
          if (!sheet.isNamed) _quantity.text = '${editing.quantity}';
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

  bool get _named => _kind == 'named';

  void _chooseProduct(PrintProduct product) {
    _product = product;
    if (_kind == 'extra' && product.code != 'answer_sheet') _kind = 'blank';
  }

  Future<void> _suggest() async {
    final termId = _termId;
    if (termId == null || _classIds.isEmpty) {
      setState(() => _problem = 'Choose the term and the classes to suggest a quantity for.');
      return;
    }
    setState(() {
      _suggesting = true;
      _problem = null;
    });
    try {
      final found = await widget.api.sheetSuggestion(
        widget.membership,
        termId: termId,
        classIds: _classIds.toList(),
        sheetsEach: _sheetsEach,
      );
      if (!mounted) return;
      setState(() {
        _suggestion = found;
        _quantity.text = '${found.quantity}';
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'You are offline. Try again when you are connected.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  Future<void> _start() async {
    final product = _product;
    final termId = _termId;
    final quantity = int.tryParse(_quantity.text.trim());
    if (product == null) return;
    if (_named && (termId == null || _classIds.isEmpty)) {
      setState(() => _problem = 'Choose the term and at least one class.');
      return;
    }
    if (!_named && (quantity == null || quantity < 1 || quantity > maxSheetQuantity)) {
      setState(() => _problem = 'Say how many, from 1 to $maxSheetQuantity.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    final subject = _perSubject && _named ? '' : _subject.text.trim();
    try {
      final editing = widget.editing;
      final order = editing != null
          ? await widget.api.change(
              widget.membership,
              editing.id,
              classIds: _named ? _classIds.toList() : null,
              quantity: _named ? null : quantity,
              section: _named ? null : _section,
              perSubject: _named ? _perSubject : null,
              copies: _named ? _copies : null,
              subject: subject,
              rush: _rush,
              note: _note.text.trim(),
            )
          : await widget.api.createSheets(
              widget.membership,
              requestId: _requestId,
              product: product.code,
              sheetKind: _kind,
              quantity: quantity,
              section: _section,
              subject: subject,
              termId: termId,
              classIds: _classIds.toList(),
              perSubject: _perSubject,
              copies: _copies,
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
    final products = _products;
    final choices = _choices;
    return Scaffold(
      appBar: AppBar(title: Text(widget.editing == null ? 'Order exam sheets' : 'Change ${widget.editing!.reference}')),
      body: products == null || choices == null || products.isEmpty
          ? Center(
              child: _problem == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_problem!, key: const Key('new-sheet-problem')),
                    ),
            )
          : _form(context, products, choices),
    );
  }

  Widget _form(BuildContext context, List<PrintProduct> products, PrintOrderChoices choices) {
    final theme = Theme.of(context);
    final editing = widget.editing != null;
    final sections = {
      for (final c in choices.classes)
        if (c.detail.isNotEmpty) c.detail,
    }.toList()..sort();
    if (_section.isNotEmpty && !sections.contains(_section)) sections.add(_section);
    final kinds = {'blank': 'Blank', 'named': 'Named', if (_product?.code == 'answer_sheet') 'extra': 'Extra sheets'};
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (!editing) ...[
          Text('What to print', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final product in products)
                ChoiceChip(
                  key: Key('new-sheet-product-${product.code}'),
                  label: Text(product.name),
                  selected: _product?.code == product.code,
                  onSelected: (_) => setState(() => _chooseProduct(product)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in kinds.entries)
                ChoiceChip(
                  key: Key('new-sheet-kind-${entry.key}'),
                  label: Text(entry.value),
                  selected: _kind == entry.key,
                  onSelected: (_) => setState(() => _kind = entry.key),
                ),
            ],
          ),
        ] else
          Text(
            '${_product?.name ?? widget.editing!.productName} · ${kinds[_kind] ?? _kind}',
            style: theme.textTheme.titleMedium,
          ),
        const SizedBox(height: 4),
        Text(switch (_kind) {
          'named' =>
            "Each pupil's name, admission number and class are printed from the class list, sorted by class. "
                'A pupil who has left gets none.',
          'extra' => 'For a pupil who fills their booklet: boxes for their name, admission number and booklet number.',
          _ =>
            _product?.code == 'answer_booklet'
                ? 'Every booklet still gets its own number, printed on it.'
                : 'Printed as many times as you order.',
        }, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        if (!_named) ...[
          DropdownButtonFormField<String>(
            key: const Key('new-sheet-section'),
            isExpanded: true,
            initialValue: _section,
            decoration: const InputDecoration(labelText: 'Design'),
            items: [
              const DropdownMenuItem(value: '', child: Text("The school's design")),
              for (final section in sections)
                DropdownMenuItem(
                  value: section,
                  child: Text("$section's design", overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() => _section = value ?? ''),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('new-sheet-quantity'),
            controller: _quantity,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'How many', helperText: 'Up to $maxSheetQuantity in one order.'),
          ),
        ],
        const SizedBox(height: 12),
        if (editing && widget.editing!.termName.isNotEmpty)
          Text('Term: ${widget.editing!.termName} ${widget.editing!.sessionName}'.trim())
        else if (!editing || !_named) ...[
          if (choices.terms.isEmpty)
            const Text('This device has no terms yet. Sync, then try again.')
          else
            DropdownButtonFormField<String>(
              key: const Key('new-sheet-term'),
              isExpanded: true,
              initialValue: _termId,
              decoration: const InputDecoration(labelText: 'Term'),
              items: [
                for (final term in choices.terms)
                  DropdownMenuItem(
                    value: term.id,
                    child: Text(
                      [term.name, term.detail].where((p) => p.isNotEmpty).join(', '),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _termId = value),
            ),
        ],
        const SizedBox(height: 12),
        Text(
          _named ? 'Classes' : 'Not sure how many? Choose classes for a suggestion',
          style: theme.textTheme.titleSmall,
        ),
        if (choices.classes.isEmpty) const Text('This device has no classes yet. Sync, then try again.'),
        for (final item in choices.classes)
          CheckboxListTile(
            key: Key('new-sheet-class-${item.id}'),
            dense: true,
            value: _classIds.contains(item.id),
            title: Text(item.name),
            subtitle: item.detail.isEmpty ? null : Text(item.detail),
            onChanged: (on) => setState(() => on == true ? _classIds.add(item.id) : _classIds.remove(item.id)),
          ),
        if (!_named) _suggestRow(theme),
        if (_named) ...[
          SwitchListTile(
            key: const Key('new-sheet-per-subject'),
            contentPadding: EdgeInsets.zero,
            value: _perSubject,
            title: const Text("One set for each of the class's subjects"),
            subtitle: const Text('Each with its subject printed on it.'),
            onChanged: (on) => setState(() => _perSubject = on),
          ),
          DropdownButtonFormField<int>(
            key: const Key('new-sheet-copies'),
            initialValue: _copies,
            decoration: InputDecoration(labelText: _perSubject ? 'Sets each, for each subject' : 'Sets each'),
            items: [
              for (final n in const [1, 2, 3]) DropdownMenuItem(value: n, child: Text('$n')),
            ],
            onChanged: (value) => setState(() => _copies = value ?? 1),
          ),
        ],
        if (!(_named && _perSubject))
          TextField(
            key: const Key('new-sheet-subject'),
            controller: _subject,
            maxLength: 60,
            decoration: const InputDecoration(labelText: 'Subject printed on every sheet (optional)'),
          ),
        SwitchListTile(
          key: const Key('new-sheet-rush'),
          contentPadding: EdgeInsets.zero,
          value: _rush,
          title: const Text('Rush'),
          subtitle: const Text('Printed sooner, for an extra charge shown in the price.'),
          onChanged: (on) => setState(() => _rush = on),
        ),
        TextField(
          key: const Key('new-sheet-note'),
          controller: _note,
          maxLength: 500,
          decoration: const InputDecoration(labelText: 'Note for SkulGen (optional)'),
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _problem!,
              key: const Key('new-sheet-problem'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        FilledButton(
          key: const Key('new-sheet-start'),
          onPressed: _busy ? null : _start,
          child: Text(
            _busy
                ? 'Saving...'
                : editing
                ? 'Save the changes'
                : 'Start the order',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Nothing is charged yet. The server prices it, and you check the files before approving.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _suggestRow(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              key: const Key('new-sheet-each'),
              initialValue: _sheetsEach,
              decoration: const InputDecoration(labelText: 'Each pupil, for each subject'),
              items: [
                for (final n in const [1, 2, 3, 4, 5])
                  DropdownMenuItem(value: n, child: Text(n == 1 ? '1 sheet' : '$n sheets')),
              ],
              onChanged: (value) => setState(() => _sheetsEach = value ?? 1),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.tonal(
            key: const Key('new-sheet-suggest'),
            onPressed: _suggesting ? null : _suggest,
            child: Text(_suggesting ? 'Counting...' : 'Suggest'),
          ),
        ],
      ),
      if (_suggestion != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _suggestion!.explanation,
            key: const Key('new-sheet-suggestion'),
            style: theme.textTheme.bodySmall,
          ),
        ),
    ],
  );
}
