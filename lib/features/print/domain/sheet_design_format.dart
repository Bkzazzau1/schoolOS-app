part of 'design_format.dart';

// Exam sheets (print.md section 5): what pupils write their answers on. Read exactly as the server reads them
// (schoolOS_backend apps/designs/sheet_format.py and templates.py, docs/contracts/design-format.md "Exam sheet
// settings"). Only the server draws sheets; the app edits their designs, shows the server's preview and downloads.

const sheetProducts = ['answer_booklet', 'answer_sheet', 'objective_sheet', 'graph_sheet'];

const sheetTitles = <String, String>{
  'answer_booklet': 'Answer Booklet',
  'answer_sheet': 'Answer Sheet',
  'objective_sheet': 'Objective Answer Sheet',
  'graph_sheet': 'Graph Sheet',
};

const sheetCandidateKeys = ['name', 'admissionNumber', 'class', 'subject', 'date', 'term'];
const sheetSignatureLineKeys = ['invigilator', 'examiner'];
const bookletPageCounts = [4, 8, 12, 16];
const sheetRulings = ['narrow', 'normal', 'wide'];
const sheetOptionSets = ['ABCD', 'ABCDE'];
const sheetGrids = ['1mm', '2mm', '5mm'];
const minSheetQuestions = 5;
const maxSheetQuestions = 200;
const maxMarksRows = <String, int>{'answer_booklet': 20, 'answer_sheet': 10};

const _sheetInstructions = <String, String>{
  'answer_booklet':
      'Write your name and admission number in the spaces above.\n'
      'Answer in this booklet. Leave the margin for the examiner.\n'
      'Do not tear out any page.',
  'answer_sheet': 'Write your name and admission number in the spaces above. Answer on both sides.',
  'objective_sheet':
      'Use a pencil. Shade one box for each question, like this: \u25A0\n'
      'To change an answer, rub it out completely.',
  'graph_sheet': '',
};

/// The two looks every sheet comes in, as the server's templates.py names them.
DesignTemplate? sheetTemplate(String product, Object? key) {
  if (!sheetProducts.contains(product)) return null;
  return switch (key) {
    'classic' => DesignTemplate(
      key: 'classic',
      product: product,
      title: 'Classic',
      description: "The school's main colour across the top, with the logo beside the school's name.",
      headerLogoMm: 16,
    ),
    'clean' => DesignTemplate(
      key: 'clean',
      product: product,
      title: 'Clean',
      description: "A white page, with the school's colour in the lines.",
      headerLogoMm: 16,
    ),
    _ => null,
  };
}

/// Every setting of a sheet at its starting value: a new copy each time, safe to change.
Map<String, Object?> sheetDefaults(String product) {
  final settings = <String, Object?>{
    'mainColour': null,
    'accentColour': null,
    'title': sheetTitles[product]!,
    'header': {'logo': true, 'motto': false, 'address': false, 'contacts': false},
    'watermark': 'none',
    'candidate': {for (final key in sheetCandidateKeys) key: true},
    'instructions': _sheetInstructions[product]!,
    'footer': '',
  };
  switch (product) {
    case 'answer_booklet':
      settings.addAll({
        'pages': 8,
        'marksTable': 10,
        'signatureLines': {'invigilator': true, 'examiner': true},
        'ruling': 'normal',
        'margin': true,
      });
    case 'answer_sheet':
      settings.addAll({
        'marksTable': 0,
        'signatureLines': {'invigilator': false, 'examiner': false},
        'ruling': 'normal',
        'margin': true,
      });
    case 'objective_sheet':
      settings.addAll({'questions': 50, 'options': 'ABCD', 'scoreBox': true});
    case 'graph_sheet':
      settings['grid'] = '2mm';
  }
  return settings;
}

/// A sheet's template exactly as it comes: what it prints with when the school has published no design.
Map<String, Object?> startingSheetDesign(String product, [String template = 'classic']) =>
    normalizeDesign({'format': designFormatVersion, 'product': product, 'template': template});

Map<String, Object?> _sheet(String product, Map given, Map<String, Object?> defaults) {
  _only(given, defaults.keys.toSet(), 'settings');
  final out = defaults;
  for (final key in const ['mainColour', 'accentColour']) {
    if (given.containsKey(key)) out[key] = _colourOf(given[key], 'settings.$key');
  }
  if (given.containsKey('title')) out['title'] = cleanDesignText(given['title'], 'settings.title', maxLength: 40);
  if (given.containsKey('header')) {
    out['header'] = _switches(given['header'], designHeaderKeys, defaults['header']! as Map, 'settings.header');
  }
  if (given.containsKey('watermark')) {
    out['watermark'] = _choice(given['watermark'], designWatermarks, 'settings.watermark');
  }
  if (given.containsKey('candidate')) {
    out['candidate'] = _switches(
      given['candidate'],
      sheetCandidateKeys,
      defaults['candidate']! as Map,
      'settings.candidate',
    );
  }
  if (given.containsKey('instructions')) {
    out['instructions'] = cleanDesignText(
      given['instructions'],
      'settings.instructions',
      maxLength: 600,
      required: false,
      lines: 8,
    );
  }
  if (given.containsKey('footer')) {
    out['footer'] = cleanDesignText(given['footer'], 'settings.footer', maxLength: 160, required: false, lines: 2);
  }
  if (given.containsKey('pages')) {
    final pages = given['pages'];
    if (pages is! int || !bookletPageCounts.contains(pages)) {
      throw const DesignRejected('settings.pages must be 4, 8, 12 or 16 pages.');
    }
    out['pages'] = pages;
  }
  if (given.containsKey('marksTable')) {
    out['marksTable'] = _whole(given['marksTable'], 0, maxMarksRows[product]!, 'settings.marksTable');
  }
  if (given.containsKey('signatureLines')) {
    out['signatureLines'] = _switches(
      given['signatureLines'],
      sheetSignatureLineKeys,
      defaults['signatureLines']! as Map,
      'settings.signatureLines',
    );
  }
  if (given.containsKey('ruling')) out['ruling'] = _choice(given['ruling'], sheetRulings, 'settings.ruling');
  if (given.containsKey('margin')) out['margin'] = _onOff(given['margin'], 'settings.margin');
  if (given.containsKey('questions')) {
    out['questions'] = _whole(given['questions'], minSheetQuestions, maxSheetQuestions, 'settings.questions');
  }
  if (given.containsKey('options')) out['options'] = _choice(given['options'], sheetOptionSets, 'settings.options');
  if (given.containsKey('scoreBox')) out['scoreBox'] = _onOff(given['scoreBox'], 'settings.scoreBox');
  if (given.containsKey('grid')) out['grid'] = _choice(given['grid'], sheetGrids, 'settings.grid');
  final candidate = out['candidate']! as Map;
  if (candidate['name'] != true && candidate['admissionNumber'] != true) {
    throw const DesignRejected(
      "A sheet must ask for the pupil's name or admission number, or nobody can tell whose it is.",
    );
  }
  return out;
}

bool _onOff(Object? value, String label) {
  if (value is! bool) throw DesignRejected('$label must be on or off.');
  return value;
}

int _whole(Object? value, int lowest, int highest, String label) {
  if (value is! int || value < lowest || value > highest) {
    throw DesignRejected('$label must be a whole number from $lowest to $highest.');
  }
  return value;
}

/// A complete sheet design (one [normalizeDesign] gave back), read as plain values for the screens.
class SheetDesign {
  SheetDesign(this.document)
    : product = document['product']! as String,
      template = document['template']! as String,
      _settings = document['settings']! as Map<String, Object?>;

  final Map<String, Object?> document;
  final String product;
  final String template;
  final Map<String, Object?> _settings;

  String get title => _settings['title']! as String;
  bool candidate(String key) => (_settings['candidate']! as Map)[key] == true;

  /// How many pages one copy has, as the server draws it (sheet_html.pages_per_copy).
  int get pagesPerCopy => switch (product) {
    'answer_booklet' => _settings['pages']! as int,
    'answer_sheet' => 2,
    'objective_sheet' => ((_settings['questions']! as int) + 99) ~/ 100,
    _ => 1,
  };
}
