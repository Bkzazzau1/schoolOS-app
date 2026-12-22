import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../data/fingerprint_api.dart';
import '../data/fingerprint_repository.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_widgets.dart';

/// One person's fingerprint registration at the school, as they (or, for a pupil, their parent)
/// see it, with the way to have it removed. Shows nothing when nothing is registered.
class FingerprintRegistrationCard extends StatefulWidget {
  const FingerprintRegistrationCard({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
    required this.kind,
    required this.personId,
    required this.title,
    required this.removeLabel,
    required this.removeQuestion,
    required this.removeExplanation,
    required this.removedMessage,
    this.api,
    this.padding = EdgeInsets.zero,
  });

  /// A parent's child's card.
  factory FingerprintRegistrationCard.child({
    Key? key,
    required SchoolMembership membership,
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required String studentCode,
    required String childName,
    FingerprintApi? api,
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    final first = childName.trim().split(RegExp(r'\s+')).first;
    return FingerprintRegistrationCard(
      key: key,
      membership: membership,
      localDatabase: localDatabase,
      schoolSession: schoolSession,
      kind: FingerprintPersonKind.student,
      personId: studentCode,
      title: '$first\'s fingerprint',
      removeLabel: 'Remove my child\'s fingerprint',
      removeQuestion: 'Remove $first\'s fingerprint?',
      removeExplanation: 'The school\'s reader will no longer recognise $first, so arriving and leaving are '
          'recorded by the class register instead. The school is told. You can ask the school to register it again.',
      removedMessage: '$first\'s fingerprint is removed, and the school has been told.',
      api: api,
      padding: padding,
    );
  }

  /// A member of staff's own card.
  factory FingerprintRegistrationCard.own({
    Key? key,
    required SchoolMembership membership,
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    FingerprintApi? api,
    EdgeInsets padding = EdgeInsets.zero,
  }) =>
      FingerprintRegistrationCard(
        key: key,
        membership: membership,
        localDatabase: localDatabase,
        schoolSession: schoolSession,
        kind: FingerprintPersonKind.staff,
        personId: membership.id,
        title: 'Your fingerprint at the school\'s reader',
        removeLabel: 'Remove my fingerprints',
        removeQuestion: 'Remove your fingerprints?',
        removeExplanation:
            'The school\'s reader will no longer recognise you, and the school is told. You can be registered again later.',
        removedMessage: 'Your fingerprints are removed, and the school has been told.',
        api: api,
        padding: padding,
      );

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final FingerprintPersonKind kind;
  final String personId;
  final String title;
  final String removeLabel;
  final String removeQuestion;
  final String removeExplanation;
  final String removedMessage;

  /// Taken from [FingerprintScope] when not given.
  final FingerprintApi? api;
  final EdgeInsets padding;

  @override
  State<FingerprintRegistrationCard> createState() => _FingerprintRegistrationCardState();
}

class _FingerprintRegistrationCardState extends State<FingerprintRegistrationCard>
    with SyncRefresh<FingerprintRegistrationCard> {
  late final FingerprintRepository _repository = FingerprintRepository(
    localDatabase: widget.localDatabase,
    schoolSession: widget.schoolSession,
  );
  FingerprintPerson? _person;
  bool _busy = false;
  String? _notice;
  bool _noticeIsProblem = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onSynced() => _load();

  Future<void> _load() async {
    final record = await widget.localDatabase.getLocalRecord(
      tenantId: widget.membership.schoolId,
      entityType: FingerprintRepository.personEntityType,
      entityId: personKey(widget.kind, widget.personId),
    );
    final person = record == null ? null : FingerprintPerson.maybeFromJson(record.payload);
    if (mounted) setState(() => _person = person == null || person.fingers.isEmpty ? null : person);
  }

  Future<void> _remove() async {
    final api = widget.api ?? FingerprintScope.maybeOf(context);
    if (api == null || _busy) return;
    final sure = await confirmFingerprintAction(
      context,
      title: widget.removeQuestion,
      message: widget.removeExplanation,
      confirm: 'Remove',
    );
    if (!sure || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final left = await api.remove(widget.membership, kind: widget.kind, personId: widget.personId);
      await _repository.keepPerson(left, kind: widget.kind, personId: widget.personId);
      await _load();
      _say(widget.removedMessage);
    } on ApiOfflineException {
      _say('The school could not be reached. Check the internet connection and try again.', problem: true);
    } on ApiException catch (error) {
      _say(error.message, problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String message, {bool problem = false}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsProblem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final person = _person;
    if (person == null && _notice == null) return const SizedBox.shrink();
    final api = widget.api ?? FingerprintScope.maybeOf(context);
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_notice != null) ...[
            FingerprintNotice(message: _notice!, problem: _noticeIsProblem),
            const SizedBox(height: 8),
          ],
          if (person != null)
            OwnFingerprintCard(
              person: person,
              busy: _busy,
              title: widget.title,
              removeLabel: widget.removeLabel,
              onRemove: api == null ? null : _remove,
            ),
        ],
      ),
    );
  }
}
