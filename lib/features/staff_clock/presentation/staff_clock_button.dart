import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../data/staff_clock_repository.dart';
import '../domain/staff_clock_models.dart';
import 'staff_clock_page.dart';

/// The fingerprint button in a staff workspace's top bar. It carries a dot
/// until the person has clocked in today. It shows nothing for families, and
/// nothing when the app has no school server (demo data has no clock).
class StaffClockButton extends StatefulWidget {
  const StaffClockButton({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;

  @override
  State<StaffClockButton> createState() => _StaffClockButtonState();
}

class _StaffClockButtonState extends State<StaffClockButton> with SyncRefresh<StaffClockButton> {
  bool _waiting = false;

  bool get _clocks => staffClockRoleClocks(widget.membership.role);
  bool get _shown => _clocks || staffClockRoleSeesEveryone(widget.membership.role);

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void onSynced() => _check();

  Future<void> _check() async {
    if (!_clocks) return;
    final id = '${widget.membership.id}_${StaffClockRepository.dateOf(DateTime.now())}';
    final today = await widget.localDatabase.getLocalRecord(
      tenantId: widget.membership.schoolId,
      entityType: StaffClockRepository.dayEntityType,
      entityId: id,
    );
    if (mounted && _waiting != (today == null)) setState(() => _waiting = today == null);
  }

  Future<void> _open() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StaffClockPage(
          membership: widget.membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
        ),
      ),
    );
    _check();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown || SyncScope.maybeOf(context) == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: !_clocks
          ? 'Staff clock-in'
          : _waiting
              ? 'Clock in · not clocked in today'
              : 'Clock in',
      onPressed: _open,
      icon: Badge(
        isLabelVisible: _clocks && _waiting,
        smallSize: 9,
        child: const Icon(Icons.fingerprint_rounded),
      ),
    );
  }
}
