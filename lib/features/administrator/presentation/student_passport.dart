import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../../core/media/media_api.dart';
import '../../../core/media/media_local_files.dart';
import '../../../core/media/media_models.dart';
import '../../../core/media/media_queue_models.dart';
import '../../../core/media/media_upload_queue.dart';
import '../../../shared/models/school_membership.dart';

/// A student's passport photograph is an ordinary file in SkulGen's media
/// service, attached to the student's registration - the same owner the
/// server checks (apps/students/passport.py). The newest one is the student's
/// passport; older ones stay as history.
const passportOwnerType = 'student_registration';
const passportCategory = 'profile_photo';

/// Passport shape: 3 wide by 4 high, the size every passport is kept at.
const passportWidth = 480;
const passportHeight = 640;

enum PassportSource { camera, gallery }

/// Gets the picture's bytes, or null when the person cancels. Replaceable in tests.
typedef PassportPicker = Future<Uint8List?> Function(PassportSource source);

Future<Uint8List?> pickPassportFromDevice(PassportSource source) async {
  final file = await ImagePicker().pickImage(
    source: source == PassportSource.camera ? ImageSource.camera : ImageSource.gallery,
    // Shrunk by the phone itself first, so preparing it here stays quick.
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 92,
  );
  return file == null ? null : await file.readAsBytes();
}

/// Phones (and a browser, which offers the camera on a phone) can take a
/// photo; a computer is offered "Choose a photo" only.
bool get passportCameraAvailable =>
    kIsWeb || defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// Turns any photo into a passport: the right way up, cut to 3:4 from its
/// middle, [passportWidth] x [passportHeight], as a JPEG small enough to send
/// on a slow connection. Throws a [StateError] with words for the person when
/// the file is not a picture that can be used.
Future<Uint8List> preparePassport(Uint8List input) => compute(_prepare, input);

Uint8List _prepare(Uint8List input) {
  if (input.length > 20 * 1024 * 1024) {
    throw StateError('That picture is too large. Choose one under 20 MB.');
  }
  img.Image? decoded;
  try {
    decoded = img.decodeImage(input);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) {
    throw StateError('That file is not a picture that can be used. Choose a JPEG or PNG photo.');
  }
  final upright = img.bakeOrientation(decoded);
  const ratio = passportWidth / passportHeight;
  var cropWidth = upright.width;
  var cropHeight = (cropWidth / ratio).round();
  if (cropHeight > upright.height) {
    cropHeight = upright.height;
    cropWidth = (cropHeight * ratio).round();
  }
  final cropped = img.copyCrop(
    upright,
    x: (upright.width - cropWidth) ~/ 2,
    y: (upright.height - cropHeight) ~/ 2,
    width: cropWidth,
    height: cropHeight,
  );
  final sized = img.copyResize(
    cropped,
    width: passportWidth,
    height: passportHeight,
    interpolation: img.Interpolation.average,
  );
  return Uint8List.fromList(img.encodeJpg(sized, quality: 85));
}

/// Asks where the photo comes from, prepares it and shows it as a passport
/// before it is used. Returns the passport's bytes, or null if the person
/// stops at any point.
Future<Uint8List?> choosePassport(BuildContext context, {PassportPicker picker = pickPassportFromDevice}) async {
  final source = await showModalBottomSheet<PassportSource>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (passportCameraAvailable)
            ListTile(
              key: const ValueKey('passport-camera'),
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              subtitle: const Text('Face the child to a plain, light background.'),
              onTap: () => Navigator.of(context).pop(PassportSource.camera),
            ),
          ListTile(
            key: const ValueKey('passport-gallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose a photo'),
            subtitle: const Text('A photo already on this device.'),
            onTap: () => Navigator.of(context).pop(PassportSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;

  final Uint8List? picked;
  try {
    picked = await picker(source);
  } catch (error) {
    if (context.mounted) _say(context, 'The photo could not be taken: $error');
    return null;
  }
  if (picked == null || !context.mounted) return null;

  final Uint8List passport;
  try {
    passport = await preparePassport(picked);
  } on StateError catch (error) {
    if (context.mounted) _say(context, error.message);
    return null;
  }
  if (!context.mounted) return null;

  final use = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Use this passport photograph?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(passport, key: const ValueKey('passport-preview'), width: 180, height: 240, fit: BoxFit.cover),
          ),
          const SizedBox(height: 12),
          const Text('The face should be clear and in the middle.'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Try again')),
        FilledButton(
          key: const ValueKey('passport-use'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Use photo'),
        ),
      ],
    ),
  );
  return use == true ? passport : null;
}

/// Queues the passport to be sent to the school server, offline-tolerant: it
/// leaves once the student's registration itself has reached the server.
Future<void> queuePassport(
  MediaUploadQueue queue, {
  required SchoolMembership membership,
  required String registrationId,
  required Uint8List passport,
}) =>
    queue.enqueue(
      membership: membership,
      ownerType: passportOwnerType,
      ownerId: registrationId,
      category: passportCategory,
      fileName: 'passport.jpg',
      mimeType: 'image/jpeg',
      bytes: passport,
      visibility: 'staff',
    );

/// The student's passport photograph for a printed document (report card,
/// ID card), or null when there is none to print. One taken on this device
/// and still waiting to be sent is used first (by [registrationId]), so a card
/// printed straight after the photograph is taken already shows it; otherwise
/// the school server's newest, by the student's [studentCode] - the server
/// decides whether this person may see it. Offline, too slow, refused or
/// simply no photograph yet: null, and the document prints without one.
Future<Uint8List?> loadPassportForPrint({
  required SchoolMembership? membership,
  required MediaApi? api,
  MediaUploadQueue? queue,
  String registrationId = '',
  required String studentCode,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (membership == null) return null;
  if (queue != null && registrationId.isNotEmpty) {
    final waiting = queue
        .uploadsForOwner(membership, ownerType: passportOwnerType, ownerId: registrationId)
        .where((upload) =>
            upload.category == passportCategory && upload.state != MediaUploadState.failed && upload.isLocalOnly)
        .toList();
    if (waiting.isNotEmpty) {
      try {
        return await const MediaLocalFiles().read(waiting.last.localPath);
      } catch (_) {
        // The local copy is gone; the server's may still be there.
      }
    }
  }
  if (api == null || studentCode.trim().isEmpty) return null;
  try {
    return await api.studentPassport(membership, studentCode.trim()).timeout(timeout);
  } catch (_) {
    return null;
  }
}

void _say(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

/// A student's passport photograph, from wherever it is right now: picked
/// but not yet saved ([unsaved]), waiting on this device to be sent, or on the
/// school server. Says so plainly when there is none - never a stand-in face.
class StudentPassportPhoto extends StatefulWidget {
  const StudentPassportPhoto({
    super.key,
    required this.membership,
    required this.registrationId,
    this.api,
    this.queue,
    this.unsaved,
    this.width = 120,
  });

  final SchoolMembership membership;

  /// Null for a registration that has never been saved: only [unsaved] can show.
  final String? registrationId;
  final MediaApi? api;
  final MediaUploadQueue? queue;
  final Uint8List? unsaved;
  final double width;

  @override
  State<StudentPassportPhoto> createState() => _StudentPassportPhotoState();
}

class _StudentPassportPhotoState extends State<StudentPassportPhoto> {
  Future<_Shown?>? _shown;
  String _queueState = '';

  @override
  void initState() {
    super.initState();
    widget.queue?.addListener(_queueChanged);
    _shown = _find();
  }

  @override
  void didUpdateWidget(StudentPassportPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queue != widget.queue) {
      oldWidget.queue?.removeListener(_queueChanged);
      widget.queue?.addListener(_queueChanged);
    }
    if (oldWidget.registrationId != widget.registrationId || oldWidget.unsaved != widget.unsaved) {
      _queueState = _queueSignature();
      _shown = _find();
    }
  }

  @override
  void dispose() {
    widget.queue?.removeListener(_queueChanged);
    super.dispose();
  }

  List<QueuedMediaUpload> _queued() {
    final queue = widget.queue;
    final id = widget.registrationId;
    if (queue == null || id == null) return const [];
    return queue
        .uploadsForOwner(widget.membership, ownerType: passportOwnerType, ownerId: id)
        .where((upload) => upload.category == passportCategory && upload.state != MediaUploadState.failed)
        .toList();
  }

  String _queueSignature() => _queued().map((upload) => '${upload.id}:${upload.state.name}').join(',');

  void _queueChanged() {
    final signature = _queueSignature();
    if (signature == _queueState || !mounted) return;
    setState(() {
      _queueState = signature;
      _shown = _find();
    });
  }

  Future<_Shown?> _find() async {
    final unsaved = widget.unsaved;
    if (unsaved != null) return _Shown(unsaved, waiting: true);
    final queued = _queued();
    if (queued.isNotEmpty && queued.last.isLocalOnly) {
      try {
        return _Shown(await const MediaLocalFiles().read(queued.last.localPath), waiting: true);
      } catch (_) {
        // The local copy is gone; whatever the server has is still worth showing.
      }
    }
    final api = widget.api;
    final id = widget.registrationId;
    if (api == null || id == null) return null;
    final assets = await api.list(widget.membership, ownerType: passportOwnerType, ownerId: id);
    final ready = assets.where((asset) => asset.category == passportCategory && asset.isAvailable && asset.isImage).toList()
      ..sort((a, b) => (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)));
    if (ready.isEmpty) return null;
    final MediaAsset newest = ready.last;
    final info = await api.downloadInfo(widget.membership, newest.id, thumbnail: newest.hasThumbnail);
    if (info.mode == 'redirect') return _Shown.network(info.url);
    return _Shown(Uint8List.fromList(await api.streamBytes(widget.membership, info.url)));
  }

  @override
  Widget build(BuildContext context) {
    final height = widget.width * passportHeight / passportWidth;
    return SizedBox(
      width: widget.width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: FutureBuilder<_Shown?>(
          future: _shown,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return _frame(context, const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
            }
            final shown = snapshot.data;
            if (snapshot.hasError) {
              return _frame(context, _note(context, Icons.cloud_off_outlined, 'Shows when online'));
            }
            if (shown == null) {
              return _frame(context, _note(context, Icons.person_outline_rounded, 'No passport yet'), key: const ValueKey('passport-none'));
            }
            final image = shown.url != null
                ? Image.network(shown.url!, fit: BoxFit.cover)
                : Image.memory(shown.bytes!, fit: BoxFit.cover);
            return Stack(
              key: const ValueKey('passport-photo'),
              fit: StackFit.expand,
              children: [
                image,
                if (shown.waiting)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      color: Colors.black54,
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: const Text(
                        'Not sent yet',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _frame(BuildContext context, Widget child, {Key? key}) => Container(
        key: key,
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: child,
      );

  Widget _note(BuildContext context, IconData icon, String words) => Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: widget.width / 3, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 4),
            Text(words, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );
}

class _Shown {
  const _Shown(this.bytes, {this.waiting = false}) : url = null;
  const _Shown.network(this.url)
      : bytes = null,
        waiting = false;

  final Uint8List? bytes;
  final String? url;

  /// Only on this device so far: picked and not saved, or queued and not sent.
  final bool waiting;
}
