import 'dart:typed_data';

import '../../../core/appearance/school_theme.dart';
import 'brand_kit.dart';
import 'design_format.dart';

/// Everything about the school a printed document shows: its name, brand kit, colours, logo and the pictures of the
/// signatures a design uses. The app's own copy of the server's Look (apps/designs/look.py).
class PrintLook {
  const PrintLook({
    required this.schoolName,
    this.motto = '',
    this.address = '',
    this.contacts = const [],
    required this.mainArgb,
    required this.accentArgb,
    this.logo,
    this.signatures = const [],
  });

  /// The look for [design]: the design's own colours where it sets them, else the school's ([theme]); the kit's
  /// words; [logo] (the print logo when this device has it, else the small one); and one signature line for each
  /// signature the design names, with its picture when [markPictures] has it (blank when not: someone not allowed to
  /// use a signature prints the line empty, and the server's official copy always carries it).
  factory PrintLook.of({
    required String schoolName,
    required ReportCardDesign design,
    required BrandKit kit,
    required SchoolThemePreset theme,
    Uint8List? logo,
    Map<String, Uint8List> markPictures = const {},
  }) =>
      PrintLook(
        schoolName: schoolName,
        motto: kit.motto,
        address: kit.address,
        contacts: kit.contacts,
        mainArgb: _argb(design.mainColour) ?? theme.darkArgb,
        accentArgb: _argb(design.accentColour) ?? theme.accentArgb,
        logo: logo,
        signatures: [
          for (final wanted in design.signatures)
            PrintSignature(
              caption: wanted.caption,
              kind: kit.mark(wanted.markId)?.kind ?? 'signature',
              picture: kit.mark(wanted.markId) == null ? null : markPictures[wanted.markId],
            ),
        ],
      );

  final String schoolName;
  final String motto;
  final String address;
  final List<String> contacts;
  final int mainArgb;
  final int accentArgb;

  /// The logo as PNG or JPEG bytes, or null.
  final Uint8List? logo;
  final List<PrintSignature> signatures;

  static int? _argb(String? hex) => hex == null ? null : parseHexColour(hex);
}

class PrintSignature {
  const PrintSignature({required this.caption, this.kind = 'signature', this.picture});

  final String caption;
  final String kind;

  /// The picture as PNG or JPEG bytes, or null (the line is left blank).
  final Uint8List? picture;
}
