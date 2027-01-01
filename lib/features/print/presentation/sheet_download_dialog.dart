import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/designs_api.dart';
import '../data/print_order_choices.dart';

/// Getting exam sheets to print at school (print.md section 5), drawn by the school server with the published design:
/// one blank copy to photocopy, a named set for a class (every pupil still on its roster that term, with their name,
/// admission number, class and term printed), or an answer sheet's extra sheet. Named answer booklets carry new
/// booklet numbers from the server.
Future<void> showSheetDownload(
  BuildContext context, {
  required SchoolMembership membership,
  required DesignsApi api,
  required String product,
  String? sectionId,
  PdfPrinter printer = printPdfBytes,
  PrintChoicesLoader? loadChoices,
}) => showDialog<void>(
  context: context,
  builder: (_) => SheetDownloadDialog(
    membership: membership,
    api: api,
    product: product,
    sectionId: sectionId,
    printer: printer,
    loadChoices: loadChoices,
  ),
);

class SheetDownloadDialog extends StatefulWidget {
  const SheetDownloadDialog({
    super.key,
    required this.membership,
    required this.api,
    required this.product,
    this.sectionId,
    this.printer = printPdfBytes,
    this.loadChoices,
  });

  final SchoolMembership membership;
  final DesignsApi api;
  final String product;
  final String? sectionId;
  final PdfPrinter printer;
  final PrintChoicesLoader? loadChoices;

  @override
  State<SheetDownloadDialog> createState() => _SheetDownloadDialogState();
}

class _SheetDownloadDialogState extends State<SheetDownloadDialog> {
  String _kind = 'blank';
  PrintOrderChoices? _choices;
  String? _termId;
  String? _classId;
  int _copies = 1;
  final _subject = TextEditingController();
  bool _busy = false;
  String? _problem;

  bool get _named => _kind == 'named';

  @override
  void initState() {
    super.initState();
    _loadChoices();
  }

  Future<void> _loadChoices() async {
    final load = widget.loadChoices;
    if (load == null) return;
    try {
      final choices = await load();
      if (!mounted) return;
      setState(() {
        _choices = choices;
        _termId = choices.currentTerm?.id;
      });
    } catch (_) {
      // Named sheets then cannot be chosen; blank ones still can.
    }
  }

  @override
  void dispose() {
    _subject.dispose();
    super.dispose();
  }

  bool get _ready => !_busy && (!_named || (_termId != null && _classId != null));

  Future<void> _get() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final pdf = await widget.api.sheetPdf(
        widget.membership,
        widget.product,
        kind: _kind,
        termId: _named ? _termId : null,
        classId: _named ? _classId : null,
        sectionId: _kind == 'blank' ? widget.sectionId : null,
        subject: _kind == 'extra' ? '' : _subject.text,
        copies: _copies,
      );
      final className = _choices?.classes.where((c) => c.id == _classId).firstOrNull?.name;
      final name = [
        _kind == 'extra' ? 'Extra sheet' : _title,
        if (_named && className != null) className,
        if (_kind != 'extra' && _subject.text.trim().isNotEmpty) _subject.text.trim(),
      ].join(' - ');
      await widget.printer(pdf, name);
      if (mounted) Navigator.of(context).pop();
    } on ApiOfflineException {
      if (mounted) setState(() => _problem = 'No connection to the school server. Try again when you are online.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _title => switch (widget.product) {
    'answer_booklet' => 'Answer booklets',
    'answer_sheet' => 'Answer sheets',
    'objective_sheet' => 'Objective sheets',
    'graph_sheet' => 'Graph sheets',
    _ => 'Exam sheets',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _choices;
    return AlertDialog(
      title: Text('Print ${_title.toLowerCase()}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Printed with the published design, or the template as it comes if none is published yet.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _kind,
                onChanged: (value) {
                  if (!_busy && value != null) setState(() => _kind = value);
                },
                child: Column(
                  children: [
                    const RadioListTile<String>(
                      key: Key('sheet-kind-blank'),
                      value: 'blank',
                      contentPadding: EdgeInsets.zero,
                      title: Text('Blank, to photocopy'),
                      subtitle: Text('One copy with empty boxes.'),
                    ),
                    RadioListTile<String>(
                      key: const Key('sheet-kind-named'),
                      value: 'named',
                      enabled: widget.loadChoices != null,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Named, for a class'),
                      subtitle: Text(
                        widget.product == 'answer_booklet'
                            ? 'A copy for every pupil, with their name printed and a new booklet number each.'
                            : 'A copy for every pupil, with their name printed.',
                      ),
                    ),
                    if (widget.product == 'answer_sheet')
                      const RadioListTile<String>(
                        key: Key('sheet-kind-extra'),
                        value: 'extra',
                        contentPadding: EdgeInsets.zero,
                        title: Text('Extra sheet'),
                        subtitle: Text(
                          'For a pupil who fills their booklet: boxes for name, admission number and booklet number.',
                        ),
                      ),
                  ],
                ),
              ),
              if (_named) ...[
                DropdownButtonFormField<String>(
                  key: const Key('sheet-term'),
                  isExpanded: true,
                  initialValue: _termId,
                  decoration: const InputDecoration(labelText: 'Term'),
                  items: [
                    for (final term in choices?.terms ?? const <PrintChoice>[])
                      DropdownMenuItem(
                        value: term.id,
                        child: Text(
                          term.detail.isEmpty ? term.name : '${term.name} · ${term.detail}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy ? null : (value) => setState(() => _termId = value),
                ),
                DropdownButtonFormField<String>(
                  key: const Key('sheet-class'),
                  isExpanded: true,
                  initialValue: _classId,
                  decoration: const InputDecoration(labelText: 'Class'),
                  items: [
                    for (final item in choices?.classes ?? const <PrintChoice>[])
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(item.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _busy ? null : (value) => setState(() => _classId = value),
                ),
                DropdownButtonFormField<int>(
                  key: const Key('sheet-copies'),
                  isExpanded: true,
                  initialValue: _copies,
                  decoration: const InputDecoration(labelText: 'Copies for each pupil'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1')),
                    DropdownMenuItem(value: 2, child: Text('2')),
                    DropdownMenuItem(value: 3, child: Text('3')),
                  ],
                  onChanged: _busy ? null : (value) => setState(() => _copies = value ?? 1),
                ),
              ],
              if (_kind != 'extra')
                TextField(
                  key: const Key('sheet-subject'),
                  controller: _subject,
                  enabled: !_busy,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: 'Subject (optional)', hintText: 'e.g. Mathematics'),
                ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _problem!,
                    key: const Key('sheet-problem'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton.icon(
          key: const Key('sheet-get'),
          onPressed: _ready ? _get : null,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_outlined),
          label: const Text('Get the PDF'),
        ),
      ],
    );
  }
}
