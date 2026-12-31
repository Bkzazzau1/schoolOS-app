import 'design_format.dart';

/// The school's brand kit: what it prints on its documents beyond the colours and the small logo of its appearance
/// record (schoolOS_backend apps/designs/brand_kit.py, docs/contracts/design-format.md). One a school, written by the
/// owner, read by everyone in the school.
///
/// Pictures never travel in the record: the print logo is a media file (owner type `school_brand_kit`, id
/// `brand-kit`, category `school_logo`) and so is each signature or stamp (owner type `school_brand_mark`, the
/// mark's id, category `brand_mark`).
class BrandKit {
  const BrandKit({
    this.motto = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.website = '',
    this.marks = const [],
  });

  factory BrandKit.fromJson(Map<String, Object?> json) => BrandKit(
        motto: _text(json['motto']),
        address: _text(json['address']),
        phone: _text(json['phone']),
        email: _text(json['email']),
        website: _text(json['website']),
        marks: [
          if (json['marks'] is List)
            for (final item in (json['marks']! as List).whereType<Map>()) BrandMark.fromJson(Map<String, Object?>.from(item)),
        ],
      );

  static const entityType = 'school_brand_kit';
  static const entityId = 'brand-kit';
  static const maxMarks = 6;

  final String motto;
  final String address;
  final String phone;
  final String email;
  final String website;
  final List<BrandMark> marks;

  /// The phone, email and website that are filled in, in that order: what a document's header shows as contacts.
  List<String> get contacts => [phone, email, website].where((value) => value.isNotEmpty).toList();

  BrandMark? mark(String id) => marks.where((mark) => mark.id == id).firstOrNull;

  BrandKit copyWith({String? motto, String? address, String? phone, String? email, String? website, List<BrandMark>? marks}) =>
      BrandKit(
        motto: motto ?? this.motto,
        address: address ?? this.address,
        phone: phone ?? this.phone,
        email: email ?? this.email,
        website: website ?? this.website,
        marks: marks ?? this.marks,
      );

  /// What the owner sends. The server stamps who changed it and when.
  Map<String, Object?> toJson() => {
        'motto': motto,
        'address': address,
        'phone': phone,
        'email': email,
        'website': website,
        'marks': [for (final mark in marks) mark.toJson()],
      };

  /// The kit tidied as the server will store it, or a [DesignRejected] with the server's reason, so a refusal shows
  /// before anything is saved.
  BrandKit checked() {
    final tidyPhone = cleanDesignText(phone, 'phone', maxLength: 60, required: false);
    if (tidyPhone.isNotEmpty && !_full(_phone, tidyPhone)) {
      throw const DesignRejected('phone may have only numbers, spaces and + - ( ) / , .');
    }
    final tidyEmail = cleanDesignText(email, 'email', maxLength: 120, required: false);
    if (tidyEmail.isNotEmpty && !_full(_email, tidyEmail)) throw const DesignRejected('email is not an email address.');
    final tidyWebsite = cleanDesignText(website, 'website', maxLength: 120, required: false);
    if (tidyWebsite.isNotEmpty && !_full(_website, tidyWebsite)) throw const DesignRejected('website is not a web address.');
    if (marks.length > maxMarks) {
      throw const DesignRejected('A brand kit has room for at most $maxMarks signatures and stamps.');
    }
    final seen = <String>{};
    final tidyMarks = <BrandMark>[];
    for (final mark in marks) {
      if (!_full(markIdPattern, mark.id)) throw const DesignRejected('Each mark needs an id of small letters, numbers and dashes.');
      if (!seen.add(mark.id)) throw const DesignRejected('Two marks have the same id.');
      if (!BrandMark.kinds.contains(mark.kind)) throw const DesignRejected('A mark is a signature or a stamp.');
      if (mark.allowedMembershipIds.toSet().length > BrandMark.maxUsers) {
        throw const DesignRejected('At most ${BrandMark.maxUsers} people may be named on one signature or stamp.');
      }
      tidyMarks.add(BrandMark(
        id: mark.id,
        kind: mark.kind,
        label: cleanDesignText(mark.label, 'label', maxLength: 40),
        name: cleanDesignText(mark.name, 'name', maxLength: 80, required: false),
        allowedMembershipIds: (mark.allowedMembershipIds.toSet().toList()..sort()),
        mayUse: mark.mayUse,
      ));
    }
    return BrandKit(
      motto: cleanDesignText(motto, 'motto', maxLength: 120, required: false),
      address: cleanDesignText(address, 'address', maxLength: 200, required: false, lines: 3),
      phone: tidyPhone,
      email: tidyEmail,
      website: tidyWebsite,
      marks: tidyMarks,
    );
  }

  /// A new mark id made from its [label] ("Head Teacher" -> "head-teacher"), different from every id in the kit.
  String newMarkId(String label) {
    var base = label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) base = 'mark';
    if (base.length > 34) base = base.substring(0, 34).replaceAll(RegExp(r'-+$'), '');
    final taken = marks.map((mark) => mark.id).toSet();
    var id = base;
    for (var n = 2; taken.contains(id); n++) {
      id = '$base-$n';
    }
    return id;
  }

  static String _text(Object? value) => value is String ? value : '';
}

/// A signature or a stamp the school prints on its documents.
class BrandMark {
  const BrandMark({
    required this.id,
    required this.kind,
    required this.label,
    this.name = '',
    this.allowedMembershipIds = const [],
    this.mayUse = false,
  });

  factory BrandMark.fromJson(Map<String, Object?> json) => BrandMark(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? 'signature'}',
        label: '${json['label'] ?? ''}',
        name: json['name'] is String ? json['name']! as String : '',
        allowedMembershipIds: [if (json['allowedMembershipIds'] is List) ...(json['allowedMembershipIds']! as List).whereType<String>()],
        mayUse: json['mayUse'] == true,
      );

  static const ownerType = 'school_brand_mark';
  static const category = 'brand_mark';
  static const kinds = ['signature', 'stamp'];
  static const maxUsers = 10;

  final String id;

  /// `signature` or `stamp`.
  final String kind;

  /// What it is ("Principal").
  final String label;

  /// Whose it is ("Mrs. Hauwa Sule"); may be empty.
  final String name;

  /// The people the owner allows to add and use it. Only the owner receives these.
  final List<String> allowedMembershipIds;

  /// For everyone but the owner: whether they themselves are allowed to use it.
  final bool mayUse;

  bool get isStamp => kind == 'stamp';

  BrandMark copyWith({String? kind, String? label, String? name, List<String>? allowedMembershipIds}) => BrandMark(
        id: id,
        kind: kind ?? this.kind,
        label: label ?? this.label,
        name: name ?? this.name,
        allowedMembershipIds: allowedMembershipIds ?? this.allowedMembershipIds,
        mayUse: mayUse,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'label': label,
        'name': name,
        'allowedMembershipIds': allowedMembershipIds,
      };
}

final _phone = RegExp(r'^[0-9+()\-/,. ]{5,60}$');
final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _website = RegExp(r'^(https?://)?[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(/\S*)?$');

bool _full(RegExp pattern, String value) {
  final match = pattern.firstMatch(value);
  return match != null && match.start == 0 && match.end == value.length;
}
