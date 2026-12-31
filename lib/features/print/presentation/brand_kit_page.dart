import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../core/media/media_upload_queue.dart';
import '../../proprietor/domain/owner_access_models.dart';
import '../data/card_printing.dart';
import '../data/print_repository.dart';
import '../domain/brand_kit.dart';
import '../domain/design_format.dart';

/// Lets a picture be chosen ([title] says which). Returns null when the person cancels. Replaceable in tests.
typedef BrandPicturePicker = Future<Uint8List?> Function(String title);

/// The school's staff who may be named on a signature or stamp. Replaceable in tests.
typedef BrandPeopleLoader = Future<List<PersonAccess>> Function();

Future<Uint8List?> pickBrandPicture(String title) async {
  final file = await FilePicker.pickFile(type: FileType.image, dialogTitle: title);
  if (file == null) return null;
  return file.readAsBytes();
}

/// The largest picture the school server keeps for the print logo and for each signature or stamp.
const maxBrandPictureBytes = 2 * 1024 * 1024;

/// The picture's type when it is a PNG or a JPEG (what printed documents can use), otherwise null.
String? brandPictureType(Uint8List bytes) {
  if (bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return 'image/png';
  if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  return null;
}

/// People who may be named on a mark: the school's own staff, never a parent or a pupil (the server's rule).
const brandMarkUserRoles = {'proprietor', 'principal', 'administrator', 'accountant', 'teacher', 'staff'};

/// The brand kit: what the school prints on its documents beyond its colours - motto, address, contacts, a
/// high-quality print logo, and the signatures and stamps. The owner changes it; everyone else looks, and a person
/// the owner names on a signature or stamp may add its picture.
class BrandKitPage extends StatefulWidget {
  const BrandKitPage({
    super.key,
    required this.snapshot,
    required this.repository,
    this.mediaApi,
    this.uploads,
    this.pickPicture = pickBrandPicture,
    this.loadPeople,
    this.onSaved,
  });

  final PrintSnapshot snapshot;
  final PrintRepository repository;

  /// For showing the pictures already on the school server; null without one.
  final MediaApi? mediaApi;

  /// Where new pictures go to be sent; null without a school server (pictures then cannot be added).
  final MediaUploadQueue? uploads;
  final BrandPicturePicker pickPicture;
  final BrandPeopleLoader? loadPeople;

  /// Called after the kit was saved, for the page that opened this one to load it again.
  final VoidCallback? onSaved;

  @override
  State<BrandKitPage> createState() => _BrandKitPageState();
}

class _BrandKitPageState extends State<BrandKitPage> {
  late BrandKit _kit = widget.snapshot.kit;
  late BrandKit _saved = widget.snapshot.kit;
  late final _motto = TextEditingController(text: _kit.motto);
  late final _address = TextEditingController(text: _kit.address);
  late final _phone = TextEditingController(text: _kit.phone);
  late final _email = TextEditingController(text: _kit.email);
  late final _website = TextEditingController(text: _kit.website);
  final Map<String, Uint8List> _pictures = {};
  List<PersonAccess>? _people;
  String? _message;
  bool _problem = false;
  bool _busy = false;

  bool get _isOwner => widget.snapshot.isOwner;
  static const _logoKey = '';

  @override
  void initState() {
    super.initState();
    _loadPictures();
    if (_isOwner) _loadStaff();
  }

  @override
  void dispose() {
    for (final controller in [_motto, _address, _phone, _email, _website]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPictures() async {
    final api = widget.mediaApi;
    if (api == null) return;
    final membership = widget.snapshot.membership;
    final wanted = <String, ({String ownerType, String ownerId, String category})>{
      _logoKey: (ownerType: BrandKit.entityType, ownerId: BrandKit.entityId, category: printLogoCategory),
      for (final mark in _saved.marks)
        if (_isOwner || mark.mayUse) mark.id: (ownerType: BrandMark.ownerType, ownerId: mark.id, category: BrandMark.category),
    };
    for (final entry in wanted.entries) {
      final bytes = await newestPicture(api, membership,
          ownerType: entry.value.ownerType, ownerId: entry.value.ownerId, category: entry.value.category);
      if (!mounted) return;
      if (bytes != null && !_pictures.containsKey(entry.key)) setState(() => _pictures[entry.key] = bytes);
    }
  }

  Future<void> _loadStaff() async {
    final load = widget.loadPeople;
    if (load == null) return;
    try {
      final people = await load();
      if (!mounted) return;
      setState(() => _people = [
            for (final person in people)
              if (brandMarkUserRoles.contains(person.role) && person.membershipId != widget.snapshot.membership.id) person,
          ]);
    } catch (_) {
      if (mounted) setState(() => _people = const []);
    }
  }

  void _say(String message, {bool problem = false}) => setState(() {
        _message = message;
        _problem = problem;
      });

  BrandKit get _edited => _kit.copyWith(
        motto: _motto.text,
        address: _address.text,
        phone: _phone.text,
        email: _email.text,
        website: _website.text,
      );

  Future<void> _save() async {
    setState(() => _busy = true);
    final kit = _edited;
    final result = await widget.repository.saveBrandKit(widget.snapshot.membership, kit);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.success) {
        _kit = kit;
        _saved = kit;
      }
    });
    _say(result.message, problem: !result.success);
    if (result.success) widget.onSaved?.call();
  }

  /// Chooses a picture and queues it for the school server. [mark] null means the print logo.
  Future<void> _addPicture(BrandMark? mark) async {
    final uploads = widget.uploads;
    if (uploads == null) return;
    final title = mark == null ? 'Choose the print logo' : 'Choose the picture of ${mark.label}';
    final Uint8List? picked;
    try {
      picked = await widget.pickPicture(title);
    } catch (_) {
      _say('The picture could not be opened.', problem: true);
      return;
    }
    if (picked == null || !mounted) return;
    final type = brandPictureType(picked);
    if (type == null) {
      _say('Choose a PNG or JPEG picture.', problem: true);
      return;
    }
    if (picked.length > maxBrandPictureBytes) {
      _say('That picture is larger than 2 MB. Choose a smaller one.', problem: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await uploads.enqueue(
        membership: widget.snapshot.membership,
        ownerType: mark == null ? BrandKit.entityType : BrandMark.ownerType,
        ownerId: mark == null ? BrandKit.entityId : mark.id,
        category: mark == null ? printLogoCategory : BrandMark.category,
        fileName: '${mark == null ? 'print-logo' : mark.id}${type == 'image/png' ? '.png' : '.jpg'}',
        mimeType: type,
        bytes: picked,
      );
      if (!mounted) return;
      setState(() => _pictures[mark?.id ?? _logoKey] = picked!);
      _say(mark == null
          ? 'Print logo added. It is sent to the school server with the other pictures.'
          : 'Picture of ${mark.label} added. It is sent to the school server with the other pictures.');
    } catch (_) {
      _say('The picture could not be kept on this device.', problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editMark(BrandMark? mark) async {
    final edited = await showDialog<BrandMark>(
      context: context,
      builder: (context) => _MarkDialog(
        mark: mark ?? BrandMark(id: '', kind: 'signature', label: ''),
        people: _people,
        isNew: mark == null,
      ),
    );
    if (edited == null || !mounted) return;
    setState(() {
      final marks = [..._kit.marks];
      if (mark == null) {
        marks.add(BrandMark(
          id: _kit.newMarkId(edited.label),
          kind: edited.kind,
          label: edited.label,
          name: edited.name,
          allowedMembershipIds: edited.allowedMembershipIds,
        ));
      } else {
        marks[marks.indexWhere((m) => m.id == mark.id)] = edited;
      }
      _kit = _kit.copyWith(marks: marks);
    });
    _say('Save the brand kit to keep this.');
  }

  void _removeMark(BrandMark mark) {
    setState(() => _kit = _kit.copyWith(marks: [..._kit.marks.where((m) => m.id != mark.id)]));
    _say('Save the brand kit to keep this. Designs that print it will need another signature.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final owner = _isOwner;
    Widget field(String key, TextEditingController controller, String label, int max, {int lines = 1, String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            key: Key('brand-$key'),
            controller: controller,
            enabled: owner,
            maxLength: max,
            minLines: 1,
            maxLines: lines,
            decoration: InputDecoration(labelText: label, hintText: hint),
          ),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
      Text(
        owner
            ? 'What your school prints on its report cards and other documents. Colours and the small logo come from Appearance.'
            : 'What the school prints on its documents. Only the owner changes it.',
        style: theme.textTheme.bodyMedium,
      ),
      if (_message != null)
        Container(
          key: const Key('brand-message'),
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _problem ? theme.colorScheme.errorContainer : theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(_message!),
        ),
      const SizedBox(height: 16),
      field('motto', _motto, 'Motto', 120),
      field('address', _address, 'Address (at most three lines)', 200, lines: 3),
      field('phone', _phone, 'Phone', 60, hint: '0803 000 0000'),
      field('email', _email, 'Email', 120),
      field('website', _website, 'Website', 120, hint: 'www.yourschool.com'),
      const SizedBox(height: 8),
      Text('Print logo', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(
        'A sharp copy of the logo for paper (PNG or JPEG, up to 2 MB). Without one, documents use the logo from Appearance.',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _thumbnail(_pictures[_logoKey], Icons.image_outlined),
        if (owner)
          OutlinedButton.icon(
            key: const Key('brand-logo-add'),
            onPressed: _busy || widget.uploads == null ? null : () => _addPicture(null),
            icon: const Icon(Icons.upload_outlined),
            label: Text(_pictures.containsKey(_logoKey) ? 'Replace' : 'Add the print logo'),
          ),
      ]),
      if (widget.uploads == null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text("Pictures need your school's server.", style: theme.textTheme.bodySmall),
        ),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(
          child: Text('Signatures and stamps', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (owner && _kit.marks.length < BrandKit.maxMarks)
          TextButton.icon(
            key: const Key('brand-mark-add'),
            onPressed: _busy ? null : () => _editMark(null),
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
      ]),
      Text(
        owner
            ? 'Up to ${BrandKit.maxMarks}. Each picture is private: only you and the people you name on it can add it, see it or print it.'
            : 'You see the pictures of the ones the owner named you on.',
        style: theme.textTheme.bodySmall,
      ),
      if (_kit.marks.isEmpty)
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('None yet.')),
      for (final mark in _kit.marks) _markTile(context, mark),
      if (owner) ...[
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const Key('brand-save'),
            onPressed: _busy ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save the brand kit'),
          ),
        ),
      ],
    ]);
  }

  Widget _thumbnail(Uint8List? bytes, IconData icon) => Container(
        width: 72,
        height: 48,
        decoration: BoxDecoration(border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(6)),
        clipBehavior: Clip.antiAlias,
        child: bytes == null
            ? Icon(icon, color: Colors.black38)
            : Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(icon, color: Colors.black38)),
      );

  Widget _markTile(BuildContext context, BrandMark mark) {
    final owner = _isOwner;
    final saved = _saved.mark(mark.id) != null;
    final mayAddPicture = (owner || mark.mayUse) && saved && widget.uploads != null;
    final named = mark.allowedMembershipIds.length;
    final people = [
      for (final id in mark.allowedMembershipIds)
        _people?.where((p) => p.membershipId == id).firstOrNull?.displayName ?? 'someone no longer here',
    ];
    return Card(
      key: Key('brand-mark-${mark.id}'),
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _thumbnail(_pictures[mark.id], mark.isStamp ? Icons.approval_outlined : Icons.draw_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${mark.label}${mark.name.isEmpty ? '' : ' · ${mark.name}'}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(mark.isStamp ? 'Stamp' : 'Signature'),
              if (owner)
                Text(named == 0 ? 'Only you may use it.' : 'Also: ${people.join(', ')}', style: Theme.of(context).textTheme.bodySmall)
              else
                Text(mark.mayUse ? 'You may use it.' : 'The owner has not named you on it.', style: Theme.of(context).textTheme.bodySmall),
              if (!saved) Text('Save the brand kit before adding its picture.', style: Theme.of(context).textTheme.bodySmall),
              Wrap(spacing: 4, children: [
                if (mayAddPicture)
                  TextButton(
                    key: Key('brand-mark-picture-${mark.id}'),
                    onPressed: _busy ? null : () => _addPicture(mark),
                    child: Text(_pictures.containsKey(mark.id) ? 'Replace picture' : 'Add picture'),
                  ),
                if (owner)
                  TextButton(
                    key: Key('brand-mark-edit-${mark.id}'),
                    onPressed: _busy ? null : () => _editMark(mark),
                    child: const Text('Change'),
                  ),
                if (owner)
                  TextButton(
                    key: Key('brand-mark-remove-${mark.id}'),
                    onPressed: _busy ? null : () => _removeMark(mark),
                    child: const Text('Remove'),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _MarkDialog extends StatefulWidget {
  const _MarkDialog({required this.mark, required this.people, required this.isNew});

  final BrandMark mark;
  final List<PersonAccess>? people;
  final bool isNew;

  @override
  State<_MarkDialog> createState() => _MarkDialogState();
}

class _MarkDialogState extends State<_MarkDialog> {
  late String _kind = widget.mark.kind;
  late final _label = TextEditingController(text: widget.mark.label);
  late final _name = TextEditingController(text: widget.mark.name);
  late final Set<String> _allowed = {...widget.mark.allowedMembershipIds};
  String? _problem;

  @override
  void dispose() {
    _label.dispose();
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final label = _label.text.trim();
    if (label.isEmpty) {
      setState(() => _problem = 'Say what it is, for example Principal or School stamp.');
      return;
    }
    try {
      cleanDesignText(label, 'label', maxLength: 40);
      cleanDesignText(_name.text, 'name', maxLength: 80, required: false);
    } on DesignRejected catch (problem) {
      setState(() => _problem = problem.message);
      return;
    }
    Navigator.of(context).pop(widget.mark.copyWith(
      kind: _kind,
      label: label,
      name: _name.text.trim(),
      allowedMembershipIds: [..._allowed],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.people;
    return AlertDialog(
      title: Text(widget.isNew ? 'Add a signature or stamp' : 'Change ${widget.mark.label}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SegmentedButton<String>(
              key: const Key('mark-kind'),
              segments: const [
                ButtonSegment(value: 'signature', label: Text('Signature')),
                ButtonSegment(value: 'stamp', label: Text('Stamp')),
              ],
              selected: {_kind},
              onSelectionChanged: (choice) => setState(() => _kind = choice.single),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('mark-label'),
              controller: _label,
              maxLength: 40,
              decoration: const InputDecoration(labelText: 'What it is', hintText: 'Principal'),
            ),
            TextField(
              key: const Key('mark-name'),
              controller: _name,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Whose it is (may be empty)', hintText: 'Mrs. Hauwa Sule'),
            ),
            const SizedBox(height: 8),
            const Text('Who else may add and print it'),
            if (people == null)
              const Padding(padding: EdgeInsets.all(8), child: Text('The staff list is not available here.'))
            else if (people.isEmpty)
              const Padding(padding: EdgeInsets.all(8), child: Text('No staff to name yet.'))
            else
              for (final person in people)
                CheckboxListTile(
                  key: Key('mark-person-${person.membershipId}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _allowed.contains(person.membershipId),
                  title: Text(person.displayName),
                  subtitle: Text(person.role),
                  onChanged: !_allowed.contains(person.membershipId) && _allowed.length >= BrandMark.maxUsers
                      ? null
                      : (on) => setState(() => on == true ? _allowed.add(person.membershipId) : _allowed.remove(person.membershipId)),
                ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_problem!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(key: const Key('mark-done'), onPressed: _done, child: Text(widget.isNew ? 'Add' : 'Done')),
      ],
    );
  }
}
