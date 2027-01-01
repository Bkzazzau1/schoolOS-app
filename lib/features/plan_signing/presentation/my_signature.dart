import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../data/plan_signing_api.dart';
import '../domain/plan_signing_models.dart';
import 'signature_pad.dart';

/// Chooses a picture of a signature from the device. Replaceable in tests.
typedef SignaturePhotoPicker = Future<Uint8List?> Function();

Future<Uint8List?> pickSignaturePhoto() async {
  final file = await FilePicker.pickFile(
    type: FileType.image,
    dialogTitle: 'Choose a photo of your signature',
  );
  if (file == null) return null;
  return file.readAsBytes();
}

/// What a person reads when the server refuses or cannot be reached.
String planSigningError(Object error) => switch (error) {
  ApiException(:final message) => message,
  ApiOfflineException(:final message) => message,
  _ => 'Something went wrong. Try again.',
};

bool _pngOrJpeg(Uint8List bytes) =>
    (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) ||
    (bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF);

/// The picture inside a `data:` address, or null.
Uint8List? signaturePictureBytes(String? dataUri) {
  if (dataUri == null) return null;
  final comma = dataUri.indexOf(',');
  if (comma < 0) return null;
  try {
    return base64Decode(dataUri.substring(comma + 1));
  } on FormatException {
    return null;
  }
}

/// Lets the person draw their signature, or choose a photo of it, and keeps it on the server. Returns what the
/// server kept, or null when they gave up.
Future<MySignature?> askForSignature(
  BuildContext context, {
  required SchoolMembership membership,
  required PlanSigningApi api,
  SignaturePhotoPicker pickPhoto = pickSignaturePhoto,
}) => showModalBottomSheet<MySignature>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) =>
      _SignatureSheet(membership: membership, api: api, pickPhoto: pickPhoto),
);

class _SignatureSheet extends StatefulWidget {
  const _SignatureSheet({
    required this.membership,
    required this.api,
    required this.pickPhoto,
  });

  final SchoolMembership membership;
  final PlanSigningApi api;
  final SignaturePhotoPicker pickPhoto;

  @override
  State<_SignatureSheet> createState() => _SignatureSheetState();
}

class _SignatureSheetState extends State<_SignatureSheet> {
  final _pad = SignatureController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _pad.dispose();
    super.dispose();
  }

  Future<void> _send(Uint8List picture) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final kept = await widget.api.saveSignature(widget.membership, picture);
      if (mounted) Navigator.of(context).pop(kept);
    } catch (error) {
      if (mounted) setState(() => _problem = planSigningError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveDrawn() async {
    final png = await _pad.toPng();
    if (png == null) {
      setState(() => _problem = 'Sign in the box first.');
      return;
    }
    await _send(png);
  }

  Future<void> _usePhoto() async {
    final Uint8List? picked;
    try {
      picked = await widget.pickPhoto();
    } catch (_) {
      setState(() => _problem = 'The photo could not be opened.');
      return;
    }
    if (picked == null || !mounted) return;
    if (!_pngOrJpeg(picked)) {
      setState(() => _problem = 'Choose a PNG or JPEG photo.');
      return;
    }
    if (picked.length > PlanSigningApi.signatureMaxBytes) {
      setState(
        () =>
            _problem = 'That photo is larger than 2 MB. Choose a smaller one.',
      );
      return;
    }
    await _send(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Your signature',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'It is printed on every lesson plan you sign, with your name, title and the date. '
                'Only you can see it here.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              SignaturePad(controller: _pad),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    key: const Key('signature-undo'),
                    onPressed: _busy ? null : _pad.undo,
                    icon: const Icon(Icons.undo),
                    label: const Text('Undo'),
                  ),
                  TextButton.icon(
                    key: const Key('signature-clear'),
                    onPressed: _busy ? null : _pad.clear,
                    icon: const Icon(Icons.clear),
                    label: const Text('Clear'),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    key: const Key('signature-photo'),
                    onPressed: _busy ? null : _usePhoto,
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('Use a photo'),
                  ),
                ],
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: Text(
                    _problem!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('signature-save'),
                onPressed: _busy ? null : _saveDrawn,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: const Text('Save signature'),
              ),
              const SizedBox(height: 4),
              Text(
                'For a photo, sign on plain white paper and take it in good light.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The signer's signature as a card: the saved picture, or a prompt to add one.
class MySignatureCard extends StatelessWidget {
  const MySignatureCard({
    super.key,
    required this.signature,
    required this.onChange,
  });

  final MySignature? signature;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final picture = signaturePictureBytes(signature?.picture);
    final has = signature?.hasSignature ?? false;
    return Card(
      key: const Key('my-signature-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 132,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
              ),
              padding: const EdgeInsets.all(4),
              child: picture != null
                  ? Image.memory(
                      picture,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    )
                  : Icon(Icons.draw_outlined, color: scheme.outline),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your signature',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    has
                        ? 'Signs as ${signature!.title.isEmpty ? 'you' : signature!.title}'
                              '${signature!.savedAt == null ? '' : ' · saved ${shortDate(signature!.savedAt)}'}'
                        : 'Add it once. It is printed on every plan you sign.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            has
                ? OutlinedButton(
                    key: const Key('signature-change'),
                    onPressed: onChange,
                    child: const Text('Change'),
                  )
                : FilledButton.tonal(
                    key: const Key('signature-add'),
                    onPressed: onChange,
                    child: const Text('Add'),
                  ),
          ],
        ),
      ),
    );
  }
}
