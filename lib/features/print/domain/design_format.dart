/// The design format: one versioned JSON document that says how a school's printed document looks.
///
///     {"format": 1, "product": "report_card", "template": "classic", "settings": {...}}
///
/// Read here exactly as the server reads it (schoolOS_backend apps/designs/format.py and templates.py,
/// docs/contracts/design-format.md): a setting this app does not know is refused, never skipped, so a design
/// can never print one way from the app and another way from the server. A setting left out takes its template's
/// starting value; what [normalizeDesign] gives back is always the complete document.
///
/// A design only changes how a document looks. Results, names, comments, the QR code, margins and the smallest text
/// size are not settings at all, so no design can type over them.
library;

part 'id_card_design_format.dart';
part 'sheet_design_format.dart';

class DesignRejected implements Exception {
  const DesignRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

const designFormatVersion = 1;
const designProducts = ['report_card', ...sheetProducts, idCardProduct];

/// A ready-made layout a school starts from. Both renderers draw each one; a school never draws its own.
class DesignTemplate {
  const DesignTemplate({
    required this.key,
    required this.product,
    required this.title,
    required this.description,
    required this.headerLogoMm,
  });

  final String key;
  final String product;
  final String title;
  final String description;

  /// How large the logo prints in the header: its longer side fills this many millimetres.
  final double headerLogoMm;
}

const designTemplates = <String, DesignTemplate>{
  'classic': DesignTemplate(
    key: 'classic',
    product: 'report_card',
    title: 'Classic',
    description: "The school's main colour across the top, with the logo beside the school's name.",
    headerLogoMm: 24,
  ),
  'clean': DesignTemplate(
    key: 'clean',
    product: 'report_card',
    title: 'Clean',
    description: "A white page, with the school's colour in the headings and lines.",
    headerLogoMm: 22,
  ),
};

/// How large a watermark logo prints (its longer side), whichever template.
const watermarkLogoMm = 110.0;

const designHeaderKeys = ['logo', 'motto', 'address', 'contacts'];
const designShowKeys = ['admissionNumber', 'position', 'attendance', 'photo', 'gradingKey'];
const designLabelLimits = <String, int>{
  'subject': 30,
  'ca': 30,
  'exam': 30,
  'total': 30,
  'grade': 30,
  'position': 30,
  'attendance': 30,
  'average': 30,
  'teacherComment': 40,
  'headComment': 40,
};
const designWatermarks = ['none', 'logo', 'schoolName'];
const designSubjectOrders = ['asCompiled', 'alphabetical'];
const maxDesignSignatures = 3;
const maxSubjectsFirst = 30;

final _colour = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// A signature or stamp's id in the brand kit.
final markIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');
final _control = RegExp(r'[\x00-\x08\x0b-\x1f\x7f]');
// The line breaks Python's str.splitlines() knows, so text is tidied the same on both sides.
final _lineBreaks = RegExp(r'\r\n|[\n\r\u000b\u000c\u001c\u001d\u001e\u0085\u2028\u2029]');

/// Every report card setting at its starting value: a new copy each time, safe to change.
Map<String, Object?> reportCardDefaults() => {
      'mainColour': null,
      'accentColour': null,
      'title': 'Report Card',
      'header': {'logo': true, 'motto': false, 'address': false, 'contacts': false},
      'watermark': 'none',
      'show': {'admissionNumber': true, 'position': true, 'attendance': true, 'photo': true, 'gradingKey': true},
      'labels': {
        'subject': 'Subject',
        'ca': 'CA',
        'exam': 'Exam',
        'total': 'Total',
        'grade': 'Grade',
        'position': 'Position',
        'attendance': 'Attendance',
        'average': 'Average',
        'teacherComment': "Class teacher's comment",
        'headComment': "Head's comment",
      },
      'subjectOrder': 'asCompiled',
      'subjectsFirst': <String>[],
      'signatures': <Map<String, Object?>>[],
      'footer': '',
    };

/// A template exactly as it comes: what a card prints with when the school has published no design.
Map<String, Object?> startingDesign([String template = 'classic']) =>
    normalizeDesign({'format': designFormatVersion, 'product': 'report_card', 'template': template});

/// The complete, checked design document. Throws [DesignRejected] naming the first thing wrong, in the server's
/// own words.
Map<String, Object?> normalizeDesign(Object? document, {String? product}) {
  if (document is! Map) throw const DesignRejected('design must be a design document.');
  _only(document, const {'format', 'product', 'template', 'settings'}, 'design');
  final version = document['format'];
  // A number (1.0 is 1, as on the server), never true or text.
  if (version is! num || version != designFormatVersion) {
    throw const DesignRejected('design.format must be $designFormatVersion: this app does not know any other.');
  }
  final givenProduct = document['product'];
  if (givenProduct is! String || !designProducts.contains(givenProduct)) {
    throw const DesignRejected('design.product is not a product SkulGen designs.');
  }
  if (product != null && givenProduct != product) {
    throw const DesignRejected('design.product does not match this design.');
  }
  final templateKey = document['template'];
  final template = givenProduct == 'report_card'
      ? (templateKey is String ? designTemplates[templateKey] : null)
      : givenProduct == idCardProduct
      ? idCardTemplate(templateKey)
      : sheetTemplate(givenProduct, templateKey);
  if (template == null || template.product != givenProduct) {
    throw const DesignRejected("design.template is not one of SkulGen's templates for this product.");
  }
  final settings = document.containsKey('settings') ? document['settings'] : const <String, Object?>{};
  if (settings is! Map) throw const DesignRejected('design.settings must be a set of settings.');
  return {
    'format': designFormatVersion,
    'product': template.product,
    'template': template.key,
    'settings': givenProduct == 'report_card'
        ? _reportCard(settings, reportCardDefaults())
        : givenProduct == idCardProduct
        ? _idCard(settings, idCardDefaults())
        : _sheet(givenProduct, settings, sheetDefaults(givenProduct)),
  };
}

Map<String, Object?> _reportCard(Map given, Map<String, Object?> defaults) {
  _only(given, defaults.keys.toSet(), 'settings');
  final out = defaults;
  for (final key in const ['mainColour', 'accentColour']) {
    if (given.containsKey(key)) out[key] = _colourOf(given[key], 'settings.$key');
  }
  if (given.containsKey('title')) out['title'] = cleanDesignText(given['title'], 'settings.title', maxLength: 40);
  if (given.containsKey('header')) {
    out['header'] = _switches(given['header'], designHeaderKeys, defaults['header']! as Map, 'settings.header');
  }
  if (given.containsKey('watermark')) out['watermark'] = _choice(given['watermark'], designWatermarks, 'settings.watermark');
  if (given.containsKey('show')) {
    out['show'] = _switches(given['show'], designShowKeys, defaults['show']! as Map, 'settings.show');
  }
  if (given.containsKey('labels')) out['labels'] = _labels(given['labels'], defaults['labels']! as Map);
  if (given.containsKey('subjectOrder')) {
    out['subjectOrder'] = _choice(given['subjectOrder'], designSubjectOrders, 'settings.subjectOrder');
  }
  if (given.containsKey('subjectsFirst')) out['subjectsFirst'] = _subjectsFirst(given['subjectsFirst']);
  if (given.containsKey('signatures')) out['signatures'] = _signatures(given['signatures']);
  if (given.containsKey('footer')) {
    out['footer'] = cleanDesignText(given['footer'], 'settings.footer', maxLength: 160, required: false, lines: 2);
  }
  return out;
}

Map<String, Object?> _labels(Object? value, Map defaults) {
  if (value is! Map) throw const DesignRejected('settings.labels must be a set of labels.');
  _only(value, designLabelLimits.keys.toSet(), 'settings.labels');
  final out = Map<String, Object?>.from(defaults);
  designLabelLimits.forEach((key, maxLength) {
    if (value.containsKey(key)) out[key] = cleanDesignText(value[key], 'settings.labels.$key', maxLength: maxLength);
  });
  return out;
}

List<String> _subjectsFirst(Object? value) {
  if (value is! List) throw const DesignRejected('settings.subjectsFirst must be a list of subjects.');
  if (value.length > maxSubjectsFirst) {
    throw const DesignRejected('settings.subjectsFirst may name at most $maxSubjectsFirst subjects.');
  }
  final out = <String>[];
  final seen = <String>{};
  for (final item in value) {
    final name = cleanDesignText(item, 'settings.subjectsFirst', maxLength: 60);
    if (!seen.add(name.toLowerCase())) throw DesignRejected('settings.subjectsFirst names $name twice.');
    out.add(name);
  }
  return out;
}

List<Map<String, Object?>> _signatures(Object? value) {
  if (value is! List) throw const DesignRejected('settings.signatures must be a list.');
  if (value.length > maxDesignSignatures) {
    throw const DesignRejected('A report card has room for at most $maxDesignSignatures signatures.');
  }
  final out = <Map<String, Object?>>[];
  final seen = <String>{};
  for (final item in value) {
    if (item is! Map) throw const DesignRejected('Each of settings.signatures must name a signature and its caption.');
    _only(item, const {'markId', 'caption'}, 'settings.signatures');
    final markId = item['markId'];
    if (markId is! String || !_full(markIdPattern, markId)) {
      throw const DesignRejected('settings.signatures.markId must name a signature or stamp in the brand kit.');
    }
    if (!seen.add(markId)) throw const DesignRejected('settings.signatures names the same signature twice.');
    out.add({'markId': markId, 'caption': cleanDesignText(item['caption'], 'settings.signatures.caption', maxLength: 40)});
  }
  return out;
}

void _only(Map value, Set<String> known, String label) {
  final unknown = value.keys.map((key) => '$key').where((key) => !known.contains(key)).toList()..sort();
  if (unknown.isNotEmpty) throw DesignRejected('$label has a setting this app does not know: ${unknown.first}.');
}

Map<String, Object?> _switches(Object? value, List<String> keys, Map defaults, String label) {
  if (value is! Map) throw DesignRejected('$label must be a set of on/off switches.');
  _only(value, keys.toSet(), label);
  final out = Map<String, Object?>.from(defaults);
  for (final key in keys) {
    if (!value.containsKey(key)) continue;
    final on = value[key];
    if (on is! bool) throw DesignRejected('$label.$key must be on or off.');
    out[key] = on;
  }
  return out;
}

String _choice(Object? value, List<String> options, String label) {
  if (value is! String || !options.contains(value)) throw DesignRejected('$label must be one of: ${options.join(', ')}.');
  return value;
}

String? _colourOf(Object? value, String label) {
  if (value == null) return null;
  if (value is! String || !_full(_colour, value)) {
    throw DesignRejected("$label must be a colour like #0B5D3B, or empty for the school's own colours.");
  }
  return value.toUpperCase();
}

bool _full(RegExp pattern, String value) {
  final match = pattern.firstMatch(value);
  return match != null && match.start == 0 && match.end == value.length;
}

/// Text as the server stores it: spaces at the ends removed, runs of spaces made one, at most [lines] lines, never
/// a control character. Lengths count letters as the server does (a letter with its own code point counts once).
String cleanDesignText(Object? value, String label, {required int maxLength, bool required = true, int lines = 1}) {
  value ??= '';
  if (value is! String) throw DesignRejected('$label must be text.');
  final tidy = value
      .trim()
      .split(_lineBreaks)
      .map((line) => line.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).join(' '))
      .join('\n');
  if (_control.hasMatch(tidy)) throw DesignRejected('$label has a character that cannot be printed.');
  if ('\n'.allMatches(tidy).length >= lines) {
    throw DesignRejected('$label may have at most $lines line${lines > 1 ? 's' : ''}.');
  }
  if (required && tidy.isEmpty) throw DesignRejected('$label cannot be empty.');
  if (tidy.runes.length > maxLength) throw DesignRejected('$label is too long: at most $maxLength characters.');
  return tidy;
}

/// A complete design (one [normalizeDesign] gave back), read as plain values for drawing it.
class ReportCardDesign {
  ReportCardDesign(this.document)
      : template = document['template']! as String,
        _settings = document['settings']! as Map<String, Object?>;

  /// Reads and checks [document]; throws [DesignRejected] like [normalizeDesign].
  factory ReportCardDesign.of(Object? document) => ReportCardDesign(normalizeDesign(document, product: 'report_card'));

  final Map<String, Object?> document;
  final String template;
  final Map<String, Object?> _settings;

  DesignTemplate get layout => designTemplates[template]!;
  String? get mainColour => _settings['mainColour'] as String?;
  String? get accentColour => _settings['accentColour'] as String?;
  String get title => _settings['title']! as String;
  bool header(String key) => (_settings['header']! as Map)[key] == true;
  String get watermark => _settings['watermark']! as String;
  bool shows(String key) => (_settings['show']! as Map)[key] == true;
  String label(String key) => (_settings['labels']! as Map)[key]! as String;
  String get subjectOrder => _settings['subjectOrder']! as String;
  List<String> get subjectsFirst => List<String>.from(_settings['subjectsFirst']! as List);
  List<({String markId, String caption})> get signatures => [
        for (final item in _settings['signatures']! as List)
          (markId: (item as Map)['markId']! as String, caption: item['caption']! as String),
      ];
  String get footer => _settings['footer']! as String;
}
