part of 'design_format.dart';

// Student ID cards (print.md section 5): the bank-card size, 85.6 x 53.98 mm. Read exactly as the server reads them
// (schoolOS_backend apps/designs/id_card_format.py and templates.py, docs/contracts/design-format.md "Student ID card
// settings"). Only the server draws cards with their QR code; offline the app keeps its own card without one.

const idCardProduct = 'id_card';
const idCardOrientations = ['landscape', 'portrait'];
const idCardPhotoPositions = ['left', 'right'];
const idCardHeaderKeys = ['logo', 'motto'];
const idCardFieldKeys = ['class', 'admissionNumber', 'studentCode'];
const idCardBackKeys = ['show', 'address', 'contacts'];
const idCardWatermarks = ['none', 'logo'];
const maxIdCardSignatures = 1;

/// How far ahead a card may be valid for.
const maxIdCardYears = 10;

/// The most cards the server draws in one file.
const maxIdCardsAtOnce = 100;

const idCardBackText =
    'This card belongs to the school. If you find it, please return it to the school or call the number below.';

DesignTemplate? idCardTemplate(Object? key) => switch (key) {
  'classic' => const DesignTemplate(
    key: 'classic',
    product: idCardProduct,
    title: 'Classic',
    description: "The school's main colour across the top, with the logo beside the school's name.",
    headerLogoMm: 10,
  ),
  'clean' => const DesignTemplate(
    key: 'clean',
    product: idCardProduct,
    title: 'Clean',
    description: "A white card, with the school's colour in the name and a thin band along the foot.",
    headerLogoMm: 10,
  ),
  _ => null,
};

/// Every setting of an ID card at its starting value: a new copy each time, safe to change. The expiry date has
/// none: the school chooses it before publishing.
Map<String, Object?> idCardDefaults() => {
  'mainColour': null,
  'accentColour': null,
  'title': 'Student ID Card',
  'orientation': 'landscape',
  'header': {'logo': true, 'motto': false},
  'watermark': 'none',
  'photo': true,
  'photoPosition': 'left',
  'fields': {'class': true, 'admissionNumber': true, 'studentCode': false},
  'expiresOn': null,
  'back': {'show': true, 'address': true, 'contacts': true},
  'backText': idCardBackText,
  'signatures': <Map<String, Object?>>[],
};

/// The template exactly as it comes: what cards print with when the school has published no design.
Map<String, Object?> startingIdCardDesign([String template = 'classic']) =>
    normalizeDesign({'format': designFormatVersion, 'product': idCardProduct, 'template': template});

Map<String, Object?> _idCard(Map given, Map<String, Object?> defaults) {
  _only(given, defaults.keys.toSet(), 'settings');
  final out = defaults;
  for (final key in const ['mainColour', 'accentColour']) {
    if (given.containsKey(key)) out[key] = _colourOf(given[key], 'settings.$key');
  }
  if (given.containsKey('title')) out['title'] = cleanDesignText(given['title'], 'settings.title', maxLength: 30);
  if (given.containsKey('orientation')) {
    out['orientation'] = _choice(given['orientation'], idCardOrientations, 'settings.orientation');
  }
  if (given.containsKey('header')) {
    out['header'] = _switches(given['header'], idCardHeaderKeys, defaults['header']! as Map, 'settings.header');
  }
  if (given.containsKey('watermark')) {
    out['watermark'] = _choice(given['watermark'], idCardWatermarks, 'settings.watermark');
  }
  if (given.containsKey('photo')) {
    if (given['photo'] is! bool) throw const DesignRejected('settings.photo must be on or off.');
    out['photo'] = given['photo'];
  }
  if (given.containsKey('photoPosition')) {
    out['photoPosition'] = _choice(given['photoPosition'], idCardPhotoPositions, 'settings.photoPosition');
  }
  if (given.containsKey('fields')) {
    out['fields'] = _switches(given['fields'], idCardFieldKeys, defaults['fields']! as Map, 'settings.fields');
  }
  if (given.containsKey('expiresOn')) out['expiresOn'] = idCardExpiry(given['expiresOn']);
  if (given.containsKey('back')) {
    out['back'] = _switches(given['back'], idCardBackKeys, defaults['back']! as Map, 'settings.back');
  }
  if (given.containsKey('backText')) {
    out['backText'] = cleanDesignText(
      given['backText'],
      'settings.backText',
      maxLength: 240,
      required: false,
      lines: 4,
    );
  }
  if (given.containsKey('signatures')) {
    final signatures = _signatures(given['signatures']);
    if (signatures.length > maxIdCardSignatures) {
      throw const DesignRejected('An ID card has room for one signature or stamp.');
    }
    out['signatures'] = signatures;
  }
  return out;
}

final _isoDay = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A date as YYYY-MM-DD, or null for one not chosen yet.
String? idCardExpiry(Object? value) {
  if (value == null) return null;
  DateTime? day;
  if (value is String && _isoDay.hasMatch(value)) {
    day = DateTime.tryParse(value);
    // DateTime.parse rolls 2027-02-30 over to March; the server refuses it.
    if (day != null && _isoDate(day) != value) day = null;
  }
  if (day == null) {
    throw const DesignRejected('settings.expiresOn must be a date like 2027-07-31, or empty until one is chosen.');
  }
  return value as String;
}

String _isoDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// Why cards cannot be issued with this expiry date, or null when they can: as the server's checks.py says it.
String? idCardExpiryProblem(String? expiresOn, DateTime today) {
  if (expiresOn == null) return 'Choose the date these ID cards stop being valid.';
  final day = DateTime.parse(expiresOn);
  final start = DateTime(today.year, today.month, today.day);
  if (!day.isAfter(start)) {
    return "The ID cards' expiry date has passed. Choose a later date and publish the design again.";
  }
  if (day.difference(start).inDays > maxIdCardYears * 366) {
    return 'An ID card may be valid for at most $maxIdCardYears years. Choose an earlier date.';
  }
  return null;
}

/// A complete ID card design (one [normalizeDesign] gave back), read as plain values for the screens.
class IdCardDesign {
  IdCardDesign(this.document) : _settings = document['settings']! as Map<String, Object?>;

  final Map<String, Object?> document;
  final Map<String, Object?> _settings;

  String get orientation => _settings['orientation']! as String;
  bool get photo => _settings['photo'] == true;
  bool get hasBack => (_settings['back']! as Map)['show'] == true;
  String? get expiresOn => _settings['expiresOn'] as String?;
  bool field(String key) => (_settings['fields']! as Map)[key] == true;
}
