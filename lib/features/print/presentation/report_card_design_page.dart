import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/appearance/school_theme.dart';
import '../../../core/network/api_exceptions.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../../administrator/domain/report_card_models.dart';
import '../../../core/media/media_api.dart';
import '../data/card_printing.dart';
import '../data/designs_api.dart';
import '../data/print_repository.dart';
import '../domain/brand_kit.dart';
import '../domain/design_format.dart';
import '../domain/print_look.dart';
import '../domain/report_card_design_pdf.dart';
import '../domain/sample_report_card.dart';
import 'design_preview.dart';

/// Draws a report card as a PDF ([buildDesignedReportCardPdf]). Replaceable in tests.
typedef ReportCardPdfDrawer = Future<Uint8List> Function({
  required ReportCardDesign design,
  required PrintLook look,
  required ReportCard card,
  Uint8List? passport,
  bool sample,
});

/// Designing the report card for the whole school ([sectionId] null) or one section: pick a template, change what
/// the design format allows, and watch the preview - a made-up pupil with a long name, twenty subjects and long
/// comments, drawn the way the card will print. The draft is saved like any other record (offline too); checking
/// and publishing need the school server, and only the owner publishes.
class ReportCardDesignPage extends StatefulWidget {
  const ReportCardDesignPage({
    super.key,
    required this.snapshot,
    required this.repository,
    required this.sectionId,
    this.api,
    this.printer = printPdfBytes,
    this.rasterize = rasterPdfPages,
    this.draw = buildDesignedReportCardPdf,
    this.mediaApi,
    this.logo,
  });

  final PrintSnapshot snapshot;
  final PrintRepository repository;
  final String? sectionId;

  /// The school server's Print calls; null without one (no checking, publishing or server preview).
  final DesignsApi? api;
  final PdfPrinter printer;
  final PdfPageRasterizer rasterize;
  final ReportCardPdfDrawer draw;

  /// For the preview's print logo and signature pictures from the school server; null without one.
  final MediaApi? mediaApi;

  /// The logo the preview shows (the school's small logo when null).
  final Uint8List? logo;

  @override
  State<ReportCardDesignPage> createState() => _ReportCardDesignPageState();
}

class _ReportCardDesignPageState extends State<ReportCardDesignPage> {
  late Map<String, Object?> _document;
  late String _savedJson;
  late final TextEditingController _title;
  late final TextEditingController _footer;
  late final TextEditingController _subject;
  late final Map<String, TextEditingController> _labels;
  final List<TextEditingController> _captions = [];
  String? _problem;
  String? _message;
  bool _busy = false;
  DesignCheck? _check;

  /// The print logo and the pictures of the signatures this person may use, once fetched: the preview then shows them
  /// as the card prints them.
  Uint8List? _printLogo;
  final Map<String, Uint8List> _markPictures = {};
  int _pictures = 0;

  /// Moves on when the whole design is replaced (reset, copy), so the form fields start again from it.
  int _generation = 0;

  PrintSnapshot get _snapshot => widget.snapshot;
  bool get _mayEdit => _snapshot.mayEdit(widget.sectionId);
  String get _designId => PrintRepository.designId(widget.sectionId);
  Map<String, Object?> get _settings => _document['settings']! as Map<String, Object?>;

  String get _place {
    if (widget.sectionId == null) return 'the whole school';
    return _snapshot.allSections[widget.sectionId]?.name ?? widget.sectionId!;
  }

  Future<void> _loadPictures() async {
    final api = widget.mediaApi;
    if (api == null) return;
    final membership = _snapshot.membership;
    final logo = await newestPicture(api, membership,
        ownerType: BrandKit.entityType, ownerId: BrandKit.entityId, category: printLogoCategory);
    final pictures = <String, Uint8List>{};
    for (final mark in _snapshot.kit.marks) {
      if (!_snapshot.isOwner && !mark.mayUse) continue;
      final bytes = await newestPicture(api, membership, ownerType: BrandMark.ownerType, ownerId: mark.id, category: BrandMark.category);
      if (bytes != null) pictures[mark.id] = bytes;
    }
    if (!mounted || (logo == null && pictures.isEmpty)) return;
    setState(() {
      _printLogo = logo;
      _markPictures.addAll(pictures);
      _pictures++;
    });
  }

  @override
  void initState() {
    super.initState();
    _loadPictures();
    final start = _snapshot.draft(widget.sectionId)?.design ??
        _snapshot.publishedFor(widget.sectionId)?.design ??
        (widget.sectionId == null ? null : _snapshot.draft(null)?.design ?? _snapshot.publishedFor(null)?.design) ??
        startingDesign();
    _document = _copy(start);
    _savedJson = _snapshot.draft(widget.sectionId) == null ? '' : _canonical(_snapshot.draft(widget.sectionId)!.design);
    _title = TextEditingController(text: _settings['title']! as String);
    _footer = TextEditingController(text: _settings['footer']! as String);
    _subject = TextEditingController();
    _labels = {
      for (final key in designLabelLimits.keys) key: TextEditingController(text: (_settings['labels']! as Map)[key]! as String),
    };
    for (final signature in _settings['signatures']! as List) {
      _captions.add(TextEditingController(text: (signature as Map)['caption']! as String));
    }
  }

  @override
  void dispose() {
    for (final controller in [_title, _footer, _subject, ..._labels.values, ..._captions]) {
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

  /// The design as it stands, checked: null (and [_problem] set) when a setting is not allowed yet.
  Map<String, Object?>? get _checked {
    try {
      return normalizeDesign(_document, product: PrintRepository.product);
    } on DesignRejected {
      return null;
    }
  }

  void _change(void Function(Map<String, Object?> settings) edit) {
    setState(() {
      edit(_settings);
      _check = null;
      try {
        normalizeDesign(_document, product: PrintRepository.product);
        _problem = null;
      } on DesignRejected catch (problem) {
        _problem = _plain(problem.message);
      }
    });
  }

  /// The format's message (written about fields, as the server writes it) in words for the person at the screen.
  String _plain(String message) {
    final twiceFirst = RegExp(r'^settings\.subjectsFirst names (.+) twice\.$').firstMatch(message);
    if (twiceFirst != null) return '${twiceFirst.group(1)} is named twice in the subjects printed first.';
    if (message == 'settings.signatures names the same signature twice.') {
      return 'The same signature or stamp is chosen twice.';
    }
    final label = RegExp(r'^settings\.labels\.(\w+)').firstMatch(message);
    if (label != null) return message.replaceFirst(label.group(0)!, 'The words for "${_labelName(label.group(1)!)}"');
    const fields = {
      'settings.signatures.caption': 'The words under a signature',
      'settings.subjectsFirst': 'A subject printed first',
      'settings.title': 'The title',
      'settings.footer': 'The footer',
    };
    for (final entry in fields.entries) {
      if (message.startsWith(entry.key)) return message.replaceFirst(entry.key, entry.value);
    }
    return message;
  }

  void _setTemplate(String key) => setState(() {
        _document['template'] = key;
        _check = null;
      });

  bool get _unsaved => _checked != null && _canonical(_checked) != _savedJson;

  ReportCardDesign get _previewDesign => ReportCardDesign(_checked ?? startingDesign(_document['template']! as String));

  Future<Uint8List> _drawPreview() {
    final design = _previewDesign;
    final appearance = SchoolAppearanceController.shared;
    final look = PrintLook.of(
      schoolName: _snapshot.membership.schoolName,
      design: design,
      kit: _snapshot.kit,
      theme: appearance?.theme ?? skulgenSchoolTheme,
      logo: _printLogo ?? widget.logo ?? appearance?.logo,
      markPictures: _markPictures,
    );
    return widget.draw(design: design, look: look, card: sampleReportCard(), sample: true);
  }

  Future<bool> _save() async {
    final design = _checked;
    if (design == null) return false;
    setState(() => _busy = true);
    final result = await widget.repository.saveDraft(_snapshot.membership, _snapshot, sectionId: widget.sectionId, design: design);
    if (!mounted) return result.success;
    setState(() {
      _busy = false;
      _message = result.message;
      if (result.success) _savedJson = _canonical(design);
    });
    return result.success;
  }

  /// Runs a call to the school server. For checking and publishing ([usesDraft]) the server works on its own copy of
  /// the draft, so the draft is saved first and must have reached it.
  Future<void> _runOnline(Future<void> Function(DesignsApi api) action, {bool usesDraft = true}) async {
    final api = widget.api;
    if (api == null) return;
    if (usesDraft) {
      if (_unsaved && !await _save()) return;
      if (!mounted) return;
      if (widget.repository.draftWaiting(_snapshot.membership, widget.sectionId)) {
        setState(() => _message = 'Your draft is saved on this device but has not reached the school server yet. '
            'Check and publish once it has been sent (see the Sync Center).');
        return;
      }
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
            ? 'Published as version ${published.version.number}. New report cards print with it.'
            : 'This design is already published (version ${published.version.number}).';
      });

  /// The sample card as a PDF to open, save or print: the school server draws it when there is one (exactly as the
  /// official PDFs come out), this device otherwise.
  Future<void> _previewPdf() async {
    final design = _checked;
    if (design == null) return;
    setState(() => _busy = true);
    Uint8List? pdf;
    try {
      pdf = await widget.api?.preview(_snapshot.membership, design);
    } on ApiOfflineException {
      pdf = null;
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    }
    try {
      pdf ??= await _drawPreview();
      await widget.printer(pdf, 'Design preview - $_place');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reset() {
    final key = _document['template']! as String;
    final fresh = startingDesign(key);
    setState(() {
      _generation++;
      _document = fresh;
      _title.text = _settings['title']! as String;
      _footer.text = '';
      for (final entry in _labels.entries) {
        entry.value.text = (_settings['labels']! as Map)[entry.key]! as String;
      }
      for (final controller in _captions) {
        controller.dispose();
      }
      _captions.clear();
      _problem = null;
      _check = null;
      _message = 'Back to the ${designTemplates[key]!.title} template as it comes. Save to keep it.';
    });
  }

  void _copySchoolDesign() {
    final school = _snapshot.draft(null)?.design ?? _snapshot.publishedFor(null)?.design;
    if (school == null) return;
    setState(() {
      _generation++;
      _document = _copy(school);
      _title.text = _settings['title']! as String;
      _footer.text = _settings['footer']! as String;
      for (final entry in _labels.entries) {
        entry.value.text = (_settings['labels']! as Map)[entry.key]! as String;
      }
      for (final controller in _captions) {
        controller.dispose();
      }
      _captions
        ..clear()
        ..addAll([
          for (final signature in _settings['signatures']! as List)
            TextEditingController(text: (signature as Map)['caption']! as String),
        ]);
      _check = null;
      _message = "Copied the school's design. Save to keep it for $_place.";
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final preview = DesignPreview(
      build: _drawPreview,
      signature: '${_canonical(_document)}#$_pictures',
      rasterize: widget.rasterize,
    );
    final settings = _settingsList(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('Report card design · $_place'),
        actions: [
          if (_mayEdit)
            PopupMenuButton<String>(
              key: const Key('design-more'),
              onSelected: (choice) => choice == 'reset' ? _reset() : _copySchoolDesign(),
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'reset', child: Text('Reset to the template')),
                if (widget.sectionId != null &&
                    (_snapshot.draft(null) != null || _snapshot.publishedFor(null) != null))
                  const PopupMenuItem(value: 'copy', child: Text("Copy the school's design")),
              ],
            ),
        ],
      ),
      body: wide
          ? Row(children: [
              SizedBox(width: 460, child: settings),
              const VerticalDivider(width: 1),
              Expanded(child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: preview)),
            ])
          : DefaultTabController(
              length: 2,
              child: Column(children: [
                const TabBar(tabs: [Tab(text: 'Settings'), Tab(text: 'Preview')]),
                Expanded(
                  child: TabBarView(children: [
                    settings,
                    ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: preview),
                  ]),
                ),
              ]),
            ),
      bottomNavigationBar: _actions(context),
    );
  }

  Widget _actions(BuildContext context) {
    final online = widget.api != null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [
          if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          OutlinedButton.icon(
              key: const Key('design-preview-pdf'),
              onPressed: _busy || _checked == null ? null : _previewPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Preview as PDF'),
            ),
          if (_mayEdit)
            FilledButton.tonalIcon(
              key: const Key('design-save'),
              onPressed: _busy || _checked == null ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save draft'),
            ),
          if (online && _mayEdit)
            OutlinedButton.icon(
              key: const Key('design-check'),
              onPressed: _busy || _checked == null ? null : _runCheck,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Check'),
            ),
          if (online && _snapshot.canPublish && _mayEdit)
            FilledButton.icon(
              key: const Key('design-publish'),
              onPressed: _busy || _checked == null ? null : _publish,
              icon: const Icon(Icons.publish_outlined),
              label: const Text('Publish'),
            ),
        ]),
      ),
    );
  }

  Widget _settingsList(BuildContext context) {
    final theme = Theme.of(context);
    final kit = _snapshot.kit;
    final published = _snapshot.publishedFor(widget.sectionId);
    final enabled = _mayEdit;
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
          child: Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        );
    Widget toggle(String group, String key, String label, {String? hint}) => SwitchListTile(
          key: Key('design-$group-$key'),
          title: Text(label),
          subtitle: hint == null ? null : Text(hint),
          value: (_settings[group]! as Map)[key] == true,
          onChanged: enabled ? (on) => _change((s) => (s[group]! as Map)[key] = on) : null,
        );
    return ListView(key: ValueKey('design-settings-$_generation'), padding: const EdgeInsets.only(bottom: 24), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Text(
          published == null
              ? 'Not published yet: cards for $_place print with ${widget.sectionId == null ? 'the classic template' : "the school's design"}.'
              : 'Published version ${published.version}${_unsaved ? ' · you have changes not saved' : ''}.',
          style: theme.textTheme.bodyMedium,
        ),
      ),
      if (!enabled)
        _note(context, widget.snapshot.canEditDesigns
            ? "You look after one campus only: the school's own design is for every campus. You can look at it here."
            : 'Only the owner and the administrator change designs. You can look at it here.'),
      if (_problem != null) _note(context, _problem!, error: true),
      if (_message != null) _note(context, _message!),
      if (_check != null && _check!.problems.isNotEmpty)
        Card(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(children: [
            for (final problem in _check!.problems)
              ListTile(
                dense: true,
                leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                title: Text(problem.message),
              ),
          ]),
        ),
      heading('Template'),
      RadioGroup<String>(
        groupValue: _document['template']! as String,
        onChanged: (value) {
          if (enabled && value != null) _setTemplate(value);
        },
        child: Column(children: [
          for (final template in designTemplates.values)
            RadioListTile<String>(
              key: Key('design-template-${template.key}'),
              value: template.key,
              enabled: enabled,
              title: Text(template.title),
              subtitle: Text(template.description),
            ),
        ]),
      ),
      heading('Colours'),
      _colourRow(context, 'mainColour', 'Main colour', enabled),
      _colourRow(context, 'accentColour', 'Accent colour (table headings)', enabled),
      heading('Title'),
      _textField('design-title', _title, 'Title on the card', 40, enabled,
          (value) => _change((s) => s['title'] = value)),
      heading('Header'),
      toggle('header', 'logo', 'Logo'),
      toggle('header', 'motto', 'Motto', hint: kit.motto.isEmpty ? 'The brand kit has no motto yet.' : kit.motto),
      toggle('header', 'address', 'Address', hint: kit.address.isEmpty ? 'The brand kit has no address yet.' : null),
      toggle('header', 'contacts', 'Phone, email and website',
          hint: kit.contacts.isEmpty ? 'The brand kit has no contacts yet.' : kit.contacts.join(' · ')),
      heading('Watermark'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SegmentedButton<String>(
          key: const Key('design-watermark'),
          segments: const [
            ButtonSegment(value: 'none', label: Text('None')),
            ButtonSegment(value: 'logo', label: Text('Logo')),
            ButtonSegment(value: 'schoolName', label: Text('School name')),
          ],
          selected: {_settings['watermark']! as String},
          onSelectionChanged: enabled ? (choice) => _change((s) => s['watermark'] = choice.single) : null,
        ),
      ),
      heading('Shown on the card'),
      toggle('show', 'admissionNumber', 'Admission number'),
      toggle('show', 'position', 'Position in class'),
      toggle('show', 'attendance', 'Attendance'),
      toggle('show', 'photo', 'Passport photograph'),
      toggle('show', 'gradingKey', 'Grading key'),
      ExpansionTile(
        key: const Key('design-labels'),
        title: const Text('Words on the card'),
        subtitle: const Text('Column headings and comment headings'),
        children: [
          for (final entry in _labels.entries)
            _textField('design-label-${entry.key}', entry.value, _labelName(entry.key), designLabelLimits[entry.key]!, enabled,
                (value) => _change((s) => (s['labels']! as Map)[entry.key] = value)),
        ],
      ),
      heading('Subjects'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DropdownButtonFormField<String>(
          key: const Key('design-subject-order'),
          isExpanded: true,
          initialValue: _settings['subjectOrder']! as String,
          decoration: const InputDecoration(labelText: 'Order of the other subjects'),
          items: const [
            DropdownMenuItem(value: 'asCompiled', child: Text('As the card was compiled')),
            DropdownMenuItem(value: 'alphabetical', child: Text('A to Z')),
          ],
          onChanged: enabled ? (value) => _change((s) => s['subjectOrder'] = value) : null,
        ),
      ),
      _subjectsFirst(context, enabled),
      heading('Signatures'),
      ..._signatureRows(context, enabled),
      heading('Footer'),
      _textField('design-footer', _footer, 'Footer (at most two lines)', 160, enabled,
          (value) => _change((s) => s['footer'] = value),
          lines: 2),
    ]);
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
  }) =>
      Padding(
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

  String _labelName(String key) => switch (key) {
        'subject' => 'Subject column',
        'ca' => 'CA column',
        'exam' => 'Exam column',
        'total' => 'Total column',
        'grade' => 'Grade column',
        'position' => 'Position',
        'attendance' => 'Attendance',
        'average' => 'Average',
        'teacherComment' => "Class teacher's comment heading",
        'headComment' => "Head's comment heading",
        _ => key,
      };

  Widget _colourRow(BuildContext context, String key, String label, bool enabled) {
    final value = _settings[key] as String?;
    final appearance = SchoolAppearanceController.shared?.theme ?? skulgenSchoolTheme;
    final schoolArgb = key == 'mainColour' ? appearance.darkArgb : appearance.accentArgb;
    final shown = value == null ? schoolArgb : (parseHexColour(value) ?? schoolArgb);
    final choices = <int>{schoolArgb, for (final preset in schoolThemePresets) key == 'mainColour' ? preset.darkArgb : preset.accentArgb};
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 28, height: 28, decoration: BoxDecoration(color: Color(shown), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black26))),
          const SizedBox(width: 12),
          Expanded(child: Text('$label: ${value ?? "the school's own"}')),
          if (value != null && enabled)
            TextButton(
              key: Key('design-$key-school'),
              onPressed: () => _change((s) => s[key] = null),
              child: const Text("Use the school's"),
            ),
        ]),
        if (enabled)
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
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
                        border: Border.all(color: argb == shown ? Colors.black87 : Colors.black12, width: argb == shown ? 2 : 1),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }

  Widget _subjectsFirst(BuildContext context, bool enabled) {
    final first = List<String>.from(_settings['subjectsFirst']! as List);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Subjects printed first, in this order'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (index, name) in first.indexed)
            InputChip(
              key: Key('design-first-$index'),
              label: Text('${index + 1}. $name'),
              onDeleted: enabled ? () => _change((s) => (s['subjectsFirst']! as List).removeAt(index)) : null,
            ),
        ]),
        if (enabled && first.length < maxSubjectsFirst)
          TextField(
            key: const Key('design-first-add'),
            controller: _subject,
            decoration: const InputDecoration(labelText: 'Add a subject', hintText: 'e.g. Mathematics'),
            onSubmitted: (value) {
              final name = value.trim();
              if (name.isEmpty) return;
              _subject.clear();
              _change((s) => (s['subjectsFirst']! as List).add(name));
            },
          ),
      ]),
    );
  }

  List<Widget> _signatureRows(BuildContext context, bool enabled) {
    final kit = _snapshot.kit;
    final signatures = _settings['signatures']! as List;
    if (kit.marks.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Add signatures and stamps to the brand kit first; then choose up to three here.'),
        ),
      ];
    }
    return [
      for (final (index, raw) in signatures.indexed)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: Key('design-signature-$index'),
                isExpanded: true,
                initialValue: kit.mark((raw as Map)['markId'] as String) == null ? null : raw['markId'] as String,
                decoration: const InputDecoration(labelText: 'Signature or stamp'),
                items: [
                  for (final mark in kit.marks)
                    DropdownMenuItem(
                      value: mark.id,
                      child: Text(mark.name.isEmpty ? mark.label : '${mark.label} · ${mark.name}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: enabled ? (value) => _change((s) => ((s['signatures']! as List)[index] as Map)['markId'] = value) : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: Key('design-caption-$index'),
                controller: _captions[index],
                enabled: enabled,
                maxLength: 40,
                decoration: const InputDecoration(labelText: 'Words under it'),
                onChanged: (value) => _change((s) => ((s['signatures']! as List)[index] as Map)['caption'] = value),
              ),
            ),
            if (enabled)
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close),
                onPressed: () => _change((s) {
                  (s['signatures']! as List).removeAt(index);
                  _captions.removeAt(index).dispose();
                }),
              ),
          ]),
        ),
      if (enabled && signatures.length < maxDesignSignatures)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton.icon(
              key: const Key('design-signature-add'),
              icon: const Icon(Icons.add),
              label: const Text('Add a signature or stamp'),
              onPressed: () {
                final used = {for (final s in signatures) (s as Map)['markId']};
                final mark = kit.marks.firstWhere((m) => !used.contains(m.id), orElse: () => kit.marks.first);
                _captions.add(TextEditingController(text: mark.label));
                _change((s) => (s['signatures']! as List).add({'markId': mark.id, 'caption': mark.label}));
              },
            ),
          ),
        ),
    ];
  }
}
