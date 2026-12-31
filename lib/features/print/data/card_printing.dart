import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/appearance/school_theme.dart';
import '../../../core/media/media_api.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/domain/report_card_models.dart';
import '../domain/brand_kit.dart';
import '../domain/design_format.dart';
import '../domain/print_look.dart';
import 'print_repository.dart';

/// What a report card prints with on this device.
class DesignedCard {
  const DesignedCard({required this.design, required this.look});

  final ReportCardDesign design;
  final PrintLook look;
}

/// The design a card prints with (its section's published design, else the school's, else the classic template)
/// and the school's look: the brand kit, the school's colours, and - when online - the print logo and the pictures
/// of the signatures this person may use. Anything it cannot get is left out (the small logo stands in for the
/// print logo; a signature line is left blank), so a card always prints.
Future<DesignedCard> designedCardFor({
  required ReportCard card,
  required String schoolName,
  PrintRepository? repository,
  SchoolMembership? membership,
  MediaApi? media,
  Uint8List? logo,
}) async {
  PrintSnapshot? snapshot;
  if (repository != null && membership != null) {
    try {
      snapshot = await repository.load(membership);
    } catch (_) {
      snapshot = null; // no designs on this device: the card prints with the classic template
    }
  }
  final design = ReportCardDesign(snapshot?.designForCard(card.section) ?? startingDesign());
  final kit = snapshot?.kit ?? const BrandKit();
  final appearance = SchoolAppearanceController.shared;
  Uint8List? printLogo;
  if (membership != null && (design.header('logo') || design.watermark == 'logo')) {
    printLogo = await newestPicture(media, membership,
        ownerType: BrandKit.entityType, ownerId: BrandKit.entityId, category: printLogoCategory);
  }
  final pictures = <String, Uint8List>{};
  if (membership != null) {
    for (final wanted in design.signatures) {
      final mark = kit.mark(wanted.markId);
      // Someone the owner did not name on a signature may not open its picture: their line stays blank.
      if (mark == null || !(snapshot?.isOwner == true || mark.mayUse)) continue;
      final bytes = await newestPicture(media, membership, ownerType: BrandMark.ownerType, ownerId: mark.id, category: BrandMark.category);
      if (bytes != null) pictures[mark.id] = bytes;
    }
  }
  return DesignedCard(
    design: design,
    look: PrintLook.of(
      schoolName: schoolName,
      design: design,
      kit: kit,
      theme: appearance?.theme ?? skulgenSchoolTheme,
      logo: printLogo ?? logo ?? appearance?.logo,
      markPictures: pictures,
    ),
  );
}

/// The print logo's media category (owner type `school_brand_kit`, id `brand-kit`).
const printLogoCategory = 'school_logo';

/// The newest ready PNG or JPEG of one owner's [category] on the school server, or null when there is none, this
/// person may not open it, or the server cannot be reached. Opening it is recorded by the media service.
Future<Uint8List?> newestPicture(
  MediaApi? api,
  SchoolMembership membership, {
  required String ownerType,
  required String ownerId,
  required String category,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (api == null) return null;
  try {
    final assets = await api.list(membership, ownerType: ownerType, ownerId: ownerId).timeout(timeout);
    final ready = assets
        .where((asset) => asset.category == category && asset.isAvailable)
        .where((asset) => asset.mimeType == 'image/png' || asset.mimeType == 'image/jpeg')
        .toList()
      ..sort((a, b) => (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)));
    if (ready.isEmpty) return null;
    final info = await api.downloadInfo(membership, ready.last.id).timeout(timeout);
    if (info.mode == 'redirect') {
      final response = await http.get(Uri.parse(info.url)).timeout(timeout);
      return response.statusCode == 200 ? response.bodyBytes : null;
    }
    return Uint8List.fromList(await api.streamBytes(membership, info.url).timeout(timeout));
  } catch (_) {
    return null;
  }
}
