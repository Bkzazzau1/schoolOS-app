/// A school's SkulGen Print package for one term (schoolOS_backend apps/printing/packages.py): what it includes for
/// each pupil, what the term's approved orders used, and what is left. SkulGen staff give a school its package once
/// the school has paid SkulGen for it; the app only shows it, and never sells it.
library;

int _int(Object? value) => value is num ? value.toInt() : 0;

String _text(Object? value) => value == null ? '' : '$value';

Map<String, Object?> _map(Object? value) => value is Map ? Map<String, Object?>.from(value) : const {};

class PrintPackage {
  const PrintPackage({
    required this.id,
    required this.code,
    required this.name,
    required this.description,
    required this.placeholder,
    required this.termName,
    required this.sessionName,
    required this.pupils,
    required this.items,
  });

  factory PrintPackage.fromJson(Map<String, Object?> json) {
    final term = _map(json['term']);
    final items = json['items'];
    return PrintPackage(
      id: _text(json['id']),
      code: _text(json['code']),
      name: _text(json['name']),
      description: _text(json['description']),
      placeholder: json['placeholder'] == true,
      termName: _text(term['name']),
      sessionName: _text(term['session']),
      pupils: _int(json['pupils']),
      items: [
        if (items is List)
          for (final item in items.whereType<Map>()) PrintPackageItem.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }

  final String id;
  final String code;
  final String name;
  final String description;

  /// SkulGen has not set the package's real quantities yet: an order it covers has a placeholder price.
  final bool placeholder;
  final String termName;
  final String sessionName;

  /// How many pupils the school paid for.
  final int pupils;
  final List<PrintPackageItem> items;

  String get term => '$termName $sessionName'.trim();
}

class PrintPackageItem {
  const PrintPackageItem({
    required this.product,
    required this.name,
    required this.unit,
    required this.perPupil,
    required this.included,
    required this.used,
    required this.left,
  });

  factory PrintPackageItem.fromJson(Map<String, Object?> json) => PrintPackageItem(
    product: _text(json['product']),
    name: _text(json['name']),
    unit: _text(json['unit']),
    perPupil: _int(json['perPupil']),
    included: _int(json['included']),
    used: _int(json['used']),
    left: _int(json['left']),
  );

  /// The product's code ("report_card").
  final String product;
  final String name;
  final String unit;
  final int perPupil;

  /// How many the term includes: [perPupil] times the package's pupils.
  final int included;

  /// How many approved orders used (a cancelled order gave its share back).
  final int used;
  final int left;
}
