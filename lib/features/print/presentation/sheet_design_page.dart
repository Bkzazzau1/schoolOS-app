import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/appearance/school_theme.dart';
import '../../../core/network/api_exceptions.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/designs_api.dart';
import '../data/print_order_choices.dart';
import '../data/print_repository.dart';
import '../domain/design_format.dart';
import 'design_preview.dart';
import 'sheet_download_dialog.dart';

/// What each exam sheet is, in the school's words.
const sheetNames = <String, String>{
  'answer_booklet': 'Answer booklet',
  'answer_sheet': 'Answer sheet',
  'objective_sheet': 'Objective sheet',
  'graph_sheet': 'Graph sheet',
};

const sheetDescriptions = <String, String>{
  'answer_booklet': 'A cover and ruled pages, stapled: 4, 8, 12 or 16 pages.',
  'answer_sheet': 'One leaf, ruled on both sides, for tests and lower classes. Its extra sheet comes from it too.',
  'objective_sheet': 'Numbered questions with boxes A to D or A to E to shade.',
  'graph_sheet': 'Squared paper for mathematics, sciences and drawing.',
};

/// Designing an exam sheet for the whole school ([sectionId] null) or one section: pick a template, choose the boxes
/// the pupil fills, the instructions and what the sheet has, and see the school server's preview (only the server
/// draws sheets). The draft is saved like any other record, offline too; checking, publishing, the preview and
/// downloading sheets need the school server, and only the owner publishes.
class SheetDesignPage extends StatefulWidget {
  const SheetDesignPage({
    super.key,
    required this.snapshot,
    required this.repository,
    required this.product,
    required this.sectionId,
    this.api,
    this.printer = printPdfBytes,
    this.rasterize = rasterPdfPages,
    this.loadChoices,
  });

  final PrintSnapshot snapshot;
  final PrintRepository repository;

  /// One of [sheetProducts].
  final String product;
  final String? sectionId;
  final DesignsApi? api;
  final PdfPrinter printer;
  final PdfPageRasterizer rasterize;

  /// The terms and classes on this device, for named sheets.
  final PrintChoicesLoader? loadChoices;

  @override
  State<SheetDesignPage> createState() => _SheetDesignPageState();
}

class _SheetDesignPageState extends State<SheetDesignPage> {
  late Map<String, Object?> _document;
  late String _savedJson;
  late final TextEditingController _title;
  late final TextEditingController _instructions;
  late final TextEditingController _footer;
  late final TextEditingController _questions;
  String? _problem;
  String? _message;
  bool _busy = false;
  DesignCheck? _check;
  int _generation = 0;

  PrintSnapshot get _snapshot => widget.snapshot;
  String get _product => widget.product;
  bool get _mayEdit => _snapshot.mayEdit(widget.sectionId);
  String get _designId => PrintRepository.designId(widget.sectionId, _product);
  Map<String, Object?> get _settings => _document['settings']! as Map<String, Object?>;
  String get _name => sheetNames[_product] ?? _product;

  String get _place {
    if (widget.sectionId == null) return 'the whole school';
    return _snapshot.allSections[widget.sectionId]?.name ?? widget.sectionId!;
  }

  @override
  void initState() {
    super.initState();
    final start =
        _snapshot.draft(widget.sectionId, _product)?.design ??
        _snapshot.publishedFor(widget.sectionId, _product)?.design ??
        (widget.sectionId == null
            ? null
            : _snapshot.draft(null, _product)?.design ?? _snapshot.publishedFor(null, _product)?.design) ??
        startingSheetDesign(_product);
    _document = _copy(start);
    final draft = _snapshot.draft(widget.sectionId, _product);
    _savedJson = draft == null ? '' : _canonical(draft.design);
    _title = TextEditingController();
    _instructions = TextEditingController();
    _footer = TextEditingController();
    _questions = TextEditingController();
    _fillFields();
  }

  void _fillFields() {
    _title.text = _settings['title']! as String;
    _instructions.text = _settings['instructions']! as String;
    _footer.text = _settings['footer']! as String;
    if (_settings.containsKey('questions')) _questions.text = '${_settings['questions']}';
  }

  @override
  void dispose() {
    for (final controller in [_title, _instructions, _footer, _questions]) {
      controller.dispose();
    }
    super.dispose();
  }

  static Map<String, Object?> _copy(Map<String, Object?> document) =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(document)) as Map);

  static String _canonical(Object? value) {
    Object? sorted(Object? v) => v is Map
        ? {for (final key in (v.keys.map((k) => '$k').toList()..sort())) key: sorted(v[key])}
        : v is List
        ? [for (final item in v) sorted(item)]
        : v;
    return jsonEncode(sorted(value));
  }

  Map<String, Object?>? get _checked {
    try {
      return normalizeDesign(_document, product: _product);
    } on DesignRejected {
      return null;
    }
  }

  bool get _unsaved => _checked != null && _canonical(_checked) != _savedJson;

  void _change(void Function(Map<String, Object?> settings) edit) {
    setState(() {
      edit(_settings);
      _check = null;
      try {
        normalizeDesign(_document, product: _product);
        _problem = null;
      } on DesignRejected catch (problem) {
        _problem = _plain(problem.message);
      }
    });
  }

  /// The format's message (written about fields) in words for the person at the screen.
  String _plain(String message) {
    const fields = {
      'settings.title': 'The title',
      'settings.instructions': 'The instructions',
      'settings.footer': 'The footer',
      'settings.questions': 'The number of questions',
      'settings.marksTable': "The examiner's marks table",
    };
    for (final entry in fields.entries) {
      if (message.startsWith(entry.key)) return message.replaceFirst(entry.key, entry.value);
    }
    return message;
  }

  Future<Uint8List> _serverPreview() {
    final api = widget.api;
    if (api == null) throw StateError('No school server.');
    return api.preview(
      _snapshot.membership,
      _checked ?? startingSheetDesign(_product, _document['template']! as String),
    );
  }

  Future<bool> _save() async {
    final design = _checked;
    if (design == null) return false;
    setState(() => _busy = true);
    final result = await widget.repository.saveDraft(
      _snapshot.membership,
      _snapshot,
      sectionId: widget.sectionId,
      design: design,
      of: _product,
    );
    if (!mounted) return result.success;
    setState(() {
      _busy = false;
      _message = result.message;
      if (result.success) _savedJson = _canonical(design);
    });
    return result.success;
  }

  Future<void> _runOnline(Future<void> Function(DesignsApi api) action) async {
    final api = widget.api;
    if (api == null) return;
    if (_unsaved && !await _save()) return;
    if (!mounted) return;
    if (widget.repository.draftWaiting(_snapshot.membership, widget.sectionId, _product)) {
      setState(
        () => _message =
            'Your draft is saved on this device but has not reached the school server yet. '
            'Check and publish once it has been sent (see the Sync Center).',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await action(api);
    } on ApiOfflineException {
      _message = 'No connection to the school server. Try again when you are online.';
    } on ApiException catch (error) {
      final problems = DesignCheck.fromRefusal(error);
      if (problems != null) _check = problems;
      _message = error.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runCheck() => _runOnline((api) async {
    final check = await api.check(_snapshot.membership, _designId);
    _check = check;
    _message = check.ready ? 'Ready to publish: nothing stops this design.' : 'Fix these before publishing.';
  });

  Future<void> _publish() => _runOnline((api) async {
    final published = await api.publish(_snapshot.membership, _designId);
    _check = null;
    _message = published.created
        ? 'Published as version ${published.version.number}. Sheets printed from now on use it.'
        : 'This design is already published (version ${published.version.number}).';
  });

  Future<void> _previewPdf() async {
    final api = widget.api;
    final design = _checked;
    if (api == null || design == null) return;
    setState(() => _busy = true);
    try {
      final pdf = await api.preview(_snapshot.membership, design);
      await widget.printer(pdf, '$_name preview - $_place');
    } on ApiOfflineException {
      if (mounted) setState(() => _message = 'No connection to the school server. Try again when you are online.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final api = widget.api;
    if (api == null) return;
    await showSheetDownload(
      context,
      membership: _snapshot.membership,
      api: api,
      product: _product,
      sectionId: widget.sectionId,
      printer: widget.printer,
      loadChoices: widget.loadChoices,
    );
  }

  void _reset() {
    final key = _document['template']! as String;
    setState(() {
      _generation++;
      _document = startingSheetDesign(_product, key);
      _fillFields();
      _problem = null;
      _check = null;
      _message = 'Back to the template as it comes. Save to keep it.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final surface = Theme.of(context).colorScheme.surfaceContainerHighest;
    final preview = widget.api == null
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                "The preview is drawn by your school's server. Connect to one to see it.",
                key: Key('sheet-preview-offline'),
                textAlign: TextAlign.center,
              ),
            ),
          )
        : DesignPreview(
            build: _serverPreview,
            signature: _canonical(_document),
            rasterize: widget.rasterize,
            delay: const Duration(milliseconds: 900),
          );
    final settings = _settingsList(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('$_name · $_place'),
        actions: [
          if (_mayEdit)
            IconButton(
              key: const Key('sheet-reset'),
              tooltip: 'Reset to the template',
              icon: const Icon(Icons.restart_alt),
              onPressed: _reset,
            ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                SizedBox(width: 460, child: settings),
                const VerticalDivider(width: 1),
                Expanded(
                  child: ColoredBox(color: surface, child: preview),
                ),
              ],
            )
          : DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  const TabBar(
                    tabs: [
                      Tab(text: 'Settings'),
                      Tab(text: 'Preview'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        settings,
                        ColoredBox(color: surface, child: preview),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      bottomNavigationBar: _actions(context),
    );
  }

  Widget _actions(BuildContext context) {
    final online = widget.api != null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            if (online)
              OutlinedButton.icon(
                key: const Key('sheet-download'),
                onPressed: _busy ? null : _download,
                icon: const Icon(Icons.print_outlined),
                label: const Text('Print sheets'),
              ),
            if (online)
              OutlinedButton.icon(
                key: const Key('sheet-preview-pdf'),
                onPressed: _busy || _checked == null ? null : _previewPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Preview as PDF'),
              ),
            if (_mayEdit)
              FilledButton.tonalIcon(
                key: const Key('sheet-save'),
                onPressed: _busy || _checked == null ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save draft'),
              ),
            if (online && _mayEdit)
              OutlinedButton.icon(
                key: const Key('sheet-check'),
                onPressed: _busy || _checked == null ? null : _runCheck,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Check'),
              ),
            if (online && _snapshot.canPublish && _mayEdit)
              FilledButton.icon(
                key: const Key('sheet-publish'),
                onPressed: _busy || _checked == null ? null : _publish,
                icon: const Icon(Icons.publish_outlined),
                label: const Text('Publish'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _settingsList(BuildContext context) {
    final theme = Theme.of(context);
    final kit = _snapshot.kit;
    final published = _snapshot.publishedFor(widget.sectionId, _product);
    final enabled = _mayEdit;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
    );
    Widget toggle(String group, String key, String label, {String? hint}) => SwitchListTile(
      key: Key('sheet-$group-$key'),
      title: Text(label),
      subtitle: hint == null ? null : Text(hint),
      value: (_settings[group]! as Map)[key] == true,
      onChanged: enabled ? (on) => _change((s) => (s[group]! as Map)[key] = on) : null,
    );
    Widget onOff(String key, String label, {String? hint}) => SwitchListTile(
      key: Key('sheet-$key'),
      title: Text(label),
      subtitle: hint == null ? null : Text(hint),
      value: _settings[key] == true,
      onChanged: enabled ? (on) => _change((s) => s[key] = on) : null,
    );
    Widget segments(String key, List<(String, String)> choices) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SegmentedButton<String>(
        key: Key('sheet-$key'),
        segments: [for (final (value, label) in choices) ButtonSegment(value: value, label: Text(label))],
        selected: {'${_settings[key]}'},
        onSelectionChanged: enabled ? (choice) => _change((s) => s[key] = choice.single) : null,
      ),
    );
    Widget numberMenu(String key, String label, List<int> values, String Function(int) text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: DropdownButtonFormField<int>(
        key: Key('sheet-$key'),
        isExpanded: true,
        initialValue: _settings[key] as int?,
        decoration: InputDecoration(labelText: label),
        items: [for (final value in values) DropdownMenuItem(value: value, child: Text(text(value)))],
        onChanged: enabled ? (value) => _change((s) => s[key] = value) : null,
      ),
    );

    return ListView(
      key: ValueKey('sheet-settings-$_generation'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            published == null
                ? 'Not published yet: ${_name.toLowerCase()}s for $_place print with '
                      '${widget.sectionId == null ? 'the classic template' : "the school's design"}.'
                : 'Published version ${published.version}${_unsaved ? ' · you have changes not saved' : ''}.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Text(sheetDescriptions[_product] ?? '', style: theme.textTheme.bodySmall),
        ),
        if (!enabled)
          _note(
            context,
            _snapshot.canEditDesigns
                ? "You look after one campus only: the school's own design is for every campus. You can look at it here."
                : 'Only the owner and the administrator change designs. You can look at it here.',
          ),
        if (_problem != null) _note(context, _problem!, error: true),
        if (_message != null) _note(context, _message!),
        if (_check != null && _check!.problems.isNotEmpty)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              children: [
                for (final problem in _check!.problems)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                    title: Text(problem.message),
                  ),
              ],
            ),
          ),
        heading('Template'),
        RadioGroup<String>(
          groupValue: _document['template']! as String,
          onChanged: (value) {
            if (enabled && value != null) {
              setState(() {
                _document['template'] = value;
                _check = null;
              });
            }
          },
          child: Column(
            children: [
              for (final key in const ['classic', 'clean'])
                RadioListTile<String>(
                  key: Key('sheet-template-$key'),
                  value: key,
                  enabled: enabled,
                  title: Text(sheetTemplate(_product, key)!.title),
                  subtitle: Text(sheetTemplate(_product, key)!.description),
                ),
            ],
          ),
        ),
        heading('Colours'),
        _colourRow(context, 'mainColour', 'Main colour', enabled),
        _colourRow(context, 'accentColour', 'Accent colour (table headings)', enabled),
        heading('Title'),
        _textField(
          'sheet-title',
          _title,
          'Title on the sheet',
          40,
          enabled,
          (value) => _change((s) => s['title'] = value),
        ),
        heading('Header'),
        toggle('header', 'logo', 'Logo'),
        toggle('header', 'motto', 'Motto', hint: kit.motto.isEmpty ? 'The brand kit has no motto yet.' : kit.motto),
        toggle('header', 'address', 'Address', hint: kit.address.isEmpty ? 'The brand kit has no address yet.' : null),
        toggle(
          'header',
          'contacts',
          'Phone, email and website',
          hint: kit.contacts.isEmpty ? 'The brand kit has no contacts yet.' : kit.contacts.join(' · '),
        ),
        heading('Watermark'),
        segments('watermark', const [('none', 'None'), ('logo', 'Logo'), ('schoolName', 'School name')]),
        heading('Boxes the pupil fills'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'On named sheets, SkulGen prints what it knows in them: name, admission number, class and term.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        toggle('candidate', 'name', 'Name'),
        toggle('candidate', 'admissionNumber', 'Admission number'),
        toggle('candidate', 'class', 'Class'),
        toggle('candidate', 'subject', 'Subject'),
        toggle('candidate', 'date', 'Date'),
        toggle('candidate', 'term', 'Term'),
        heading('Instructions'),
        _textField(
          'sheet-instructions',
          _instructions,
          'Instructions (at most eight lines)',
          600,
          enabled,
          (value) => _change((s) => s['instructions'] = value),
          lines: 8,
        ),
        ..._productSettings(context, heading, onOff, segments, numberMenu, toggle, enabled),
        heading('Footer'),
        _textField(
          'sheet-footer',
          _footer,
          'Footer (at most two lines)',
          160,
          enabled,
          (value) => _change((s) => s['footer'] = value),
          lines: 2,
        ),
      ],
    );
  }

  List<Widget> _productSettings(
    BuildContext context,
    Widget Function(String) heading,
    Widget Function(String, String, {String? hint}) onOff,
    Widget Function(String, List<(String, String)>) segments,
    Widget Function(String, String, List<int>, String Function(int)) numberMenu,
    Widget Function(String, String, String, {String? hint}) toggle,
    bool enabled,
  ) {
    List<Widget> ruled() => [
      heading('Lines'),
      segments('ruling', const [('narrow', 'Narrow'), ('normal', 'Normal'), ('wide', 'Wide')]),
      onOff('margin', 'Margin line', hint: 'A line down the left for the examiner.'),
    ];
    List<Widget> marks() => [
      heading('For the examiner'),
      numberMenu('marksTable', "Examiner's marks table", [
        for (var n = 0; n <= maxMarksRows[_product]!; n++) n,
      ], (n) => n == 0 ? 'None' : '$n question${n == 1 ? '' : 's'} and a total'),
      toggle('signatureLines', 'invigilator', "Invigilator's signature line"),
      toggle('signatureLines', 'examiner', "Examiner's signature line"),
    ];
    return switch (_product) {
      'answer_booklet' => [
        heading('Pages'),
        numberMenu('pages', 'Pages in the booklet', bookletPageCounts, (n) => '$n pages'),
        ...marks(),
        ...ruled(),
      ],
      'answer_sheet' => [...marks(), ...ruled()],
      'objective_sheet' => [
        heading('Questions'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            key: const Key('sheet-questions'),
            controller: _questions,
            enabled: enabled,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Number of questions ($minSheetQuestions to $maxSheetQuestions)',
              helperText: 'A sheet made from a question paper uses the paper\'s own number instead.',
            ),
            onChanged: (value) => _change((s) => s['questions'] = int.tryParse(value.trim()) ?? value),
          ),
        ),
        const SizedBox(height: 8),
        segments('options', const [('ABCD', 'A to D'), ('ABCDE', 'A to E')]),
        onOff('scoreBox', 'Score box'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            'The corner marks and the place of every box stay the same on every sheet, so sheets printed now '
            'could be marked by a phone camera later.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
      'graph_sheet' => [
        heading('Squares'),
        segments('grid', const [('1mm', '1 mm'), ('2mm', '2 mm'), ('5mm', '5 mm')]),
      ],
      _ => const [],
    };
  }

  Widget _note(BuildContext context, String text, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(color: error ? scheme.onErrorContainer : scheme.onSecondaryContainer)),
    );
  }

  Widget _textField(
    String key,
    TextEditingController controller,
    String label,
    int maxLength,
    bool enabled,
    ValueChanged<String> onChanged, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: TextField(
      key: Key(key),
      controller: controller,
      enabled: enabled,
      maxLength: maxLength,
      minLines: 1,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
    ),
  );

  Widget _colourRow(BuildContext context, String key, String label, bool enabled) {
    final value = _settings[key] as String?;
    final appearance = SchoolAppearanceController.shared?.theme ?? skulgenSchoolTheme;
    final schoolArgb = key == 'mainColour' ? appearance.darkArgb : appearance.accentArgb;
    final shown = value == null ? schoolArgb : (parseHexColour(value) ?? schoolArgb);
    final choices = <int>{
      schoolArgb,
      for (final preset in schoolThemePresets) key == 'mainColour' ? preset.darkArgb : preset.accentArgb,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Color(shown),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.black26),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('$label: ${value ?? "the school's own"}')),
              if (value != null && enabled)
                TextButton(
                  key: Key('sheet-$key-school'),
                  onPressed: () => _change((s) => s[key] = null),
                  child: const Text("Use the school's"),
                ),
            ],
          ),
          if (enabled)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final argb in choices)
                    Padding(
                      padding: const EdgeInsets.only(right: 6, top: 6),
                      child: InkWell(
                        onTap: () => _change((s) => s[key] = hexOf(argb)),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(argb),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: argb == shown ? Colors.black87 : Colors.black12,
                              width: argb == shown ? 2 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
