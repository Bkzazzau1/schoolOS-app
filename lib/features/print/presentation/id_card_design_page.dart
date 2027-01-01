import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/appearance/school_theme.dart';
import '../../../core/network/api_exceptions.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/designs_api.dart';
import '../data/print_repository.dart';
import '../domain/design_format.dart';
import 'design_preview.dart';

const idCardDescription =
    'The bank-card size, 85.6 x 53.98 mm. Printed from the pupils list or a pupil\'s profile, or ordered as '
    'plastic cards from SkulGen Print.';

/// Designing the student ID card for the whole school ([sectionId] null) or one section: pick a template, the card's
/// shape, the photo, what the card shows, the date it stops being valid and its back, and see the school server's
/// preview (only the server draws cards with their QR code). The draft is saved like any other record, offline too;
/// checking, publishing and the preview need the school server, and only the owner publishes.
class IdCardDesignPage extends StatefulWidget {
  const IdCardDesignPage({
    super.key,
    required this.snapshot,
    required this.repository,
    required this.sectionId,
    this.api,
    this.printer = printPdfBytes,
    this.rasterize = rasterPdfPages,
    this.today,
  });

  final PrintSnapshot snapshot;
  final PrintRepository repository;
  final String? sectionId;
  final DesignsApi? api;
  final PdfPrinter printer;
  final PdfPageRasterizer rasterize;

  /// Today, for the expiry date (tests fix it).
  final DateTime? today;

  @override
  State<IdCardDesignPage> createState() => _IdCardDesignPageState();
}

class _IdCardDesignPageState extends State<IdCardDesignPage> {
  late Map<String, Object?> _document;
  late String _savedJson;
  late final TextEditingController _title;
  late final TextEditingController _backText;
  late final TextEditingController _caption;
  String? _problem;
  String? _message;
  bool _busy = false;
  DesignCheck? _check;
  int _generation = 0;

  PrintSnapshot get _snapshot => widget.snapshot;
  bool get _mayEdit => _snapshot.mayEdit(widget.sectionId);
  String get _designId => PrintRepository.designId(widget.sectionId, idCardProduct);
  Map<String, Object?> get _settings => _document['settings']! as Map<String, Object?>;
  DateTime get _today => widget.today ?? DateTime.now();

  String get _place {
    if (widget.sectionId == null) return 'the whole school';
    return _snapshot.allSections[widget.sectionId]?.name ?? widget.sectionId!;
  }

  @override
  void initState() {
    super.initState();
    final start =
        _snapshot.draft(widget.sectionId, idCardProduct)?.design ??
        _snapshot.publishedFor(widget.sectionId, idCardProduct)?.design ??
        (widget.sectionId == null
            ? null
            : _snapshot.draft(null, idCardProduct)?.design ?? _snapshot.publishedFor(null, idCardProduct)?.design) ??
        startingIdCardDesign();
    _document = _copy(start);
    final draft = _snapshot.draft(widget.sectionId, idCardProduct);
    _savedJson = draft == null ? '' : _canonical(draft.design);
    _title = TextEditingController();
    _backText = TextEditingController();
    _caption = TextEditingController();
    _fillFields();
  }

  void _fillFields() {
    _title.text = _settings['title']! as String;
    _backText.text = _settings['backText']! as String;
    final signatures = _settings['signatures']! as List;
    _caption.text = signatures.isEmpty ? '' : (signatures.first as Map)['caption']! as String;
  }

  @override
  void dispose() {
    for (final controller in [_title, _backText, _caption]) {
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
      return normalizeDesign(_document, product: idCardProduct);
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
        normalizeDesign(_document, product: idCardProduct);
        _problem = null;
      } on DesignRejected catch (problem) {
        _problem = _plain(problem.message);
      }
    });
  }

  String _plain(String message) {
    const fields = {
      'settings.title': 'The title',
      'settings.backText': 'The words on the back',
      'settings.signatures.caption': 'The words under the signature',
    };
    for (final entry in fields.entries) {
      if (message.startsWith(entry.key)) return message.replaceFirst(entry.key, entry.value);
    }
    return message;
  }

  Future<Uint8List> _serverPreview() {
    final api = widget.api;
    if (api == null) throw StateError('No school server.');
    return api.preview(_snapshot.membership, _checked ?? startingIdCardDesign(_document['template']! as String));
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
      of: idCardProduct,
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
    if (widget.repository.draftWaiting(_snapshot.membership, widget.sectionId, idCardProduct)) {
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
        ? 'Published as version ${published.version.number}. ID cards printed from now on use it.'
        : 'This design is already published (version ${published.version.number}).';
  });

  Future<void> _previewPdf() async {
    final api = widget.api;
    final design = _checked;
    if (api == null || design == null) return;
    setState(() => _busy = true);
    try {
      final pdf = await api.preview(_snapshot.membership, design);
      await widget.printer(pdf, 'ID card preview - $_place');
    } on ApiOfflineException {
      if (mounted) setState(() => _message = 'No connection to the school server. Try again when you are online.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickExpiry() async {
    final today = DateTime(_today.year, _today.month, _today.day);
    final current = DateTime.tryParse(_settings['expiresOn'] as String? ?? '');
    final first = today.add(const Duration(days: 1));
    final last = today.add(const Duration(days: maxIdCardYears * 365));
    final initial = current != null && !current.isBefore(first) && !current.isAfter(last)
        ? current
        : DateTime(today.month > 7 ? today.year + 1 : today.year, 7, 31);
    final chosen = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: last,
      helpText: 'Valid until',
    );
    if (chosen == null) return;
    final iso =
        '${chosen.year.toString().padLeft(4, '0')}-${chosen.month.toString().padLeft(2, '0')}-'
        '${chosen.day.toString().padLeft(2, '0')}';
    _change((s) => s['expiresOn'] = iso);
  }

  void _reset() {
    final key = _document['template']! as String;
    setState(() {
      _generation++;
      _document = startingIdCardDesign(key);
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
                key: Key('id-card-preview-offline'),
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
        title: Text('Student ID card · $_place'),
        actions: [
          if (_mayEdit)
            IconButton(
              key: const Key('id-card-reset'),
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
      bottomNavigationBar: _actions(),
    );
  }

  Widget _actions() {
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
                key: const Key('id-card-preview-pdf'),
                onPressed: _busy || _checked == null ? null : _previewPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Preview as PDF'),
              ),
            if (_mayEdit)
              FilledButton.tonalIcon(
                key: const Key('id-card-save'),
                onPressed: _busy || _checked == null ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save draft'),
              ),
            if (online && _mayEdit)
              OutlinedButton.icon(
                key: const Key('id-card-check'),
                onPressed: _busy || _checked == null ? null : _runCheck,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Check'),
              ),
            if (online && _snapshot.canPublish && _mayEdit)
              FilledButton.icon(
                key: const Key('id-card-publish'),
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
    final published = _snapshot.publishedFor(widget.sectionId, idCardProduct);
    final enabled = _mayEdit;
    final upright = _settings['orientation'] == 'portrait';
    final back = _settings['back']! as Map;
    final expiresOn = _settings['expiresOn'] as String?;
    final expiryProblem = idCardExpiryProblem(expiresOn, _today);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
    );
    Widget toggle(String group, String key, String label, {String? hint, bool on = true}) => SwitchListTile(
      key: Key('id-card-$group-$key'),
      title: Text(label),
      subtitle: hint == null ? null : Text(hint),
      value: (_settings[group]! as Map)[key] == true,
      onChanged: enabled && on ? (value) => _change((s) => (s[group]! as Map)[key] = value) : null,
    );
    Widget segments(String key, List<(String, String)> choices) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SegmentedButton<String>(
        key: Key('id-card-$key'),
        segments: [for (final (value, label) in choices) ButtonSegment(value: value, label: Text(label))],
        selected: {'${_settings[key]}'},
        onSelectionChanged: enabled ? (choice) => _change((s) => s[key] = choice.single) : null,
      ),
    );

    return ListView(
      key: ValueKey('id-card-settings-$_generation'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            published == null
                ? 'Not published yet: ID cards for $_place '
                      '${widget.sectionId == null ? 'need a published design, with the date they stop being valid, to carry a QR code' : "print with the school's design"}.'
                : 'Published version ${published.version}${_unsaved ? ' · you have changes not saved' : ''}.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Text(idCardDescription, style: theme.textTheme.bodySmall),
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
        heading('Valid until'),
        ListTile(
          key: const Key('id-card-expiry'),
          leading: const Icon(Icons.event_outlined),
          title: Text(expiresOn == null ? 'Choose a date' : _longDate(expiresOn)),
          subtitle: Text(
            expiryProblem ??
                'Printed on every card. After it, scanning the card says it has expired. A new date needs the '
                    'cards printed again.',
          ),
          trailing: enabled ? const Icon(Icons.edit_calendar_outlined) : null,
          onTap: enabled ? _pickExpiry : null,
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
                  key: Key('id-card-template-$key'),
                  value: key,
                  enabled: enabled,
                  title: Text(idCardTemplate(key)!.title),
                  subtitle: Text(idCardTemplate(key)!.description),
                ),
            ],
          ),
        ),
        heading('Shape'),
        segments('orientation', const [('landscape', 'Across'), ('portrait', 'Upright')]),
        heading('Colours'),
        _colourRow(context, 'mainColour', 'Main colour', enabled),
        _colourRow(context, 'accentColour', 'Accent colour (the strip along the foot)', enabled),
        heading('Title'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            key: const Key('id-card-title'),
            controller: _title,
            enabled: enabled,
            maxLength: 30,
            decoration: const InputDecoration(labelText: "Above the pupil's name"),
            onChanged: (value) => _change((s) => s['title'] = value),
          ),
        ),
        heading('Top of the card'),
        toggle('header', 'logo', 'Logo'),
        toggle('header', 'motto', 'Motto', hint: kit.motto.isEmpty ? 'The brand kit has no motto yet.' : kit.motto),
        heading('Faint logo behind the card'),
        segments('watermark', const [('none', 'None'), ('logo', 'Logo')]),
        heading('Photograph'),
        SwitchListTile(
          key: const Key('id-card-photo'),
          title: const Text('Passport photograph'),
          subtitle: const Text('A pupil without one gets a box to paste one into.'),
          value: _settings['photo'] == true,
          onChanged: enabled ? (on) => _change((s) => s['photo'] = on) : null,
        ),
        if (_settings['photo'] == true && !upright)
          segments('photoPosition', const [('left', 'Left'), ('right', 'Right')]),
        heading('What the card shows'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            "The pupil's full name, the date above and the QR code are always on the card. Nothing about a pupil's "
            'health, family, fees, date of birth or home ever is.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        toggle('fields', 'class', 'Class', hint: 'A pupil who moves class needs a new card to show the new one.'),
        toggle('fields', 'admissionNumber', 'Admission number'),
        toggle('fields', 'studentCode', 'Student ID'),
        heading('Back of the card'),
        toggle(
          'back',
          'show',
          'Print a back',
          hint: back['show'] == true ? 'The QR code is on the back.' : 'The QR code goes on the front.',
        ),
        if (back['show'] == true) ...[
          toggle(
            'back',
            'address',
            "The school's address",
            hint: kit.address.isEmpty ? 'The brand kit has no address yet.' : null,
          ),
          toggle(
            'back',
            'contacts',
            "The school's phone, email and website",
            hint: kit.contacts.isEmpty ? 'The brand kit has no contacts yet.' : kit.contacts.join(' · '),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              key: const Key('id-card-back-text'),
              controller: _backText,
              enabled: enabled,
              maxLength: 240,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Words on the back (at most four lines)'),
              onChanged: (value) => _change((s) => s['backText'] = value),
            ),
          ),
        ],
        heading('Signature or stamp'),
        ..._signatureRow(enabled),
      ],
    );
  }

  List<Widget> _signatureRow(bool enabled) {
    final kit = _snapshot.kit;
    if (kit.marks.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Add signatures and stamps to the brand kit first; then choose one here.'),
        ),
      ];
    }
    final signatures = _settings['signatures']! as List;
    final chosen = signatures.isEmpty ? null : (signatures.first as Map)['markId'] as String?;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: DropdownButtonFormField<String>(
          key: const Key('id-card-signature'),
          isExpanded: true,
          initialValue: chosen == null || kit.mark(chosen) == null ? '' : chosen,
          decoration: const InputDecoration(labelText: 'On the front'),
          items: [
            const DropdownMenuItem(value: '', child: Text('None')),
            for (final mark in kit.marks)
              DropdownMenuItem(
                value: mark.id,
                child: Text(
                  mark.name.isEmpty ? mark.label : '${mark.label} · ${mark.name}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: enabled
              ? (value) {
                  if (value == null || value.isEmpty) {
                    _caption.text = '';
                    _change((s) => s['signatures'] = <Map<String, Object?>>[]);
                    return;
                  }
                  final mark = kit.mark(value)!;
                  if (_caption.text.trim().isEmpty) _caption.text = mark.label;
                  _change(
                    (s) => s['signatures'] = [
                      {'markId': value, 'caption': _caption.text},
                    ],
                  );
                }
              : null,
        ),
      ),
      if (chosen != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            key: const Key('id-card-caption'),
            controller: _caption,
            enabled: enabled,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Words under it'),
            onChanged: (value) => _change((s) => ((s['signatures']! as List).first as Map)['caption'] = value),
          ),
        ),
    ];
  }

  static String _longDate(String iso) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final day = DateTime.parse(iso);
    return '${day.day} ${months[day.month - 1]} ${day.year}';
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
                  key: Key('id-card-$key-school'),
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
