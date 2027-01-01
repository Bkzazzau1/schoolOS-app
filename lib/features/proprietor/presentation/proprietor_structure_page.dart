import 'package:flutter/material.dart';

import '../../../core/sync/sync_scope.dart';

import '../data/proprietor_structure_repository.dart';
import '../domain/proprietor_structure_models.dart';

class ProprietorStructurePage extends StatefulWidget {
  const ProprietorStructurePage({
    super.key,
    required this.schoolName,
    required this.repository,
    required this.onActionRequested,
    required this.onStructureChanged,
  });

  final String schoolName;
  final ProprietorStructureRepository repository;
  final ValueChanged<String> onActionRequested;
  final VoidCallback onStructureChanged;

  @override
  State<ProprietorStructurePage> createState() => _ProprietorStructurePageState();
}

class _ProprietorStructurePageState extends State<ProprietorStructurePage> with SyncRefresh<ProprietorStructurePage> {
  @override
  void onSynced() => _load();

  ProprietorStructureSnapshot? _snapshot;
  List<String> _people = const [];
  String _selectedSectionId = 'secondary';
  String _person = '';
  final _title = TextEditingController();

  /// Whether the owner typed their own title; until they do, it follows the level and section.
  bool _titleTyped = false;
  LeadershipLevel _level = LeadershipLevel.sectionHead;

  /// Changes when a head choice is refused, so the dropdown goes back to showing who really is the head.
  int _headChoiceReset = 0;
  String _department = '';
  String? _reportsTo;
  bool _loading = true;
  bool _saving = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool _hasHead(String sectionId) =>
      _snapshot?.leaders.any((l) => l.sectionId == sectionId && l.level == LeadershipLevel.sectionHead) ?? false;

  /// Keeps the form on a post that can actually be made: a section with no head yet can only get its head (everyone else
  /// reports to the head), and a section that has one cannot get a second. The title follows unless the owner typed one.
  void _fitFormToSection() {
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.sections.isEmpty) return;
    final hasHead = _hasHead(_selectedSectionId);
    if (!hasHead && _level != LeadershipLevel.sectionHead) _level = LeadershipLevel.sectionHead;
    if (hasHead && _level == LeadershipLevel.sectionHead) _level = LeadershipLevel.deputy;
    if (!_titleTyped) _title.text = ProprietorStructureRepository.suggestedTitle(_selectedSection, _level);
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final snapshot = await widget.repository.load();
    final people = await widget.repository.people();
    if (!mounted) return;
    final sectionExists = snapshot.sections.any((s) => s.id == _selectedSectionId);
    setState(() {
      _snapshot = snapshot;
      _people = people;
      if (!people.contains(_person)) {
        _person = people.isEmpty ? '' : people.first;
      }
      if (!sectionExists && snapshot.sections.isNotEmpty) {
        _selectedSectionId = snapshot.sections.first.id;
      }
      _loading = false;
      _fitFormToSection();
    });
    _resetManagerForSection();
  }

  AcademicSection get _selectedSection {
    final snapshot = _snapshot!;
    return snapshot.sections.firstWhere(
      (section) => section.id == _selectedSectionId,
      orElse: () => snapshot.sections.first,
    );
  }

  List<LeadershipAppointment> get _sectionLeaders {
    final snapshot = _snapshot;
    if (snapshot == null) return const [];
    return snapshot.leaders
        .where((leader) => leader.sectionId == _selectedSectionId)
        .toList(growable: false);
  }

  List<LeadershipAppointment> get _possibleManagers {
    final snapshot = _snapshot;
    if (snapshot == null) return const [];
    return widget.repository.possibleManagers(snapshot.leaders, _selectedSectionId);
  }

  void _selectSection(String sectionId) {
    setState(() {
      _selectedSectionId = sectionId;
      _notice = null;
      _fitFormToSection();
    });
    _resetManagerForSection();
  }

  void _resetManagerForSection() {
    final managers = _possibleManagers;
    if (!mounted) return;
    setState(() {
      _reportsTo = managers.isEmpty ? null : managers.first.id;
    });
  }

  Future<void> _setUp() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    final result = await widget.repository.setUpStandardStructure();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _notice = result.message;
    });
    widget.onStructureChanged();
    await _load();
  }

  Future<void> _appoint() async {
    if (_saving || _snapshot == null) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    final result = await widget.repository.appoint(
      section: _selectedSection,
      person: _person,
      level: _level,
      title: _title.text,
      department: _department,
      reportsTo: _reportsTo,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _notice = result.message;
      if (result.success) _titleTyped = false;
    });
    if (result.success) {
      widget.onStructureChanged();
      await _load();
    }
  }

  Future<void> _replaceHead(String person, String? title) async {
    if (_saving || _snapshot == null) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    final result = await widget.repository.replaceSectionHead(
      section: _selectedSection,
      person: person,
      title: title,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _notice = result.message;
      if (!result.success) _headChoiceReset++;
    });
    if (result.success) {
      widget.onStructureChanged();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_snapshot!.needsSetup) {
      return _SetUpCard(schoolName: widget.schoolName, saving: _saving, notice: _notice, onSetUp: _setUp);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 760;
        final contentWidth = constraints.maxWidth >= 1460 ? 1280.0 : 1160.0;
        return ListView(
          padding: EdgeInsets.fromLTRB(compact ? 18 : 28, 24, compact ? 18 : 28, 48),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Header(
                      schoolName: widget.schoolName,
                      compact: compact,
                      onDashboard: () => widget.onActionRequested('overview'),
                    ),
                    const SizedBox(height: 18),
                    _GovernanceBanner(campuses: _snapshot!.campuses),
                    const SizedBox(height: 18),
                    _SectionGrid(
                      sections: _snapshot!.sections,
                      campuses: _snapshot!.campuses,
                      selectedSectionId: _selectedSectionId,
                      onSelected: _selectSection,
                      compact: compact,
                    ),
                    const SizedBox(height: 18),
                    _StructureWorkspace(
                      compact: compact,
                      section: _selectedSection,
                      leaders: _sectionLeaders,
                      allLeaders: _snapshot!.leaders,
                      people: _people,
                      onInviteStaff: () => widget.onActionRequested('staff'),
                      selectedPerson: _person,
                      level: _level,
                      title: _title,
                      department: _department,
                      reportsTo: _reportsTo,
                      possibleManagers: _possibleManagers,
                      saving: _saving,
                      notice: _notice,
                      headChoiceReset: _headChoiceReset,
                      onReplaceHead: _replaceHead,
                      onPersonChanged: (value) => setState(() => _person = value),
                      onLevelChanged: (value) => setState(() {
                        _level = value;
                        if (!_titleTyped) _title.text = ProprietorStructureRepository.suggestedTitle(_selectedSection, value);
                        if (_level == LeadershipLevel.sectionHead) {
                          _reportsTo = null;
                        } else if (_reportsTo == null && _possibleManagers.isNotEmpty) {
                          _reportsTo = _possibleManagers.first.id;
                        }
                      }),
                      onTitleChanged: (value) => _titleTyped = value.trim().isNotEmpty,
                      onDepartmentChanged: (value) => setState(() => _department = value),
                      onReportsToChanged: (value) => setState(() => _reportsTo = value),
                      onAppoint: _appoint,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Shown with a school server when nothing has been set up on it yet.
class _SetUpCard extends StatelessWidget {
  const _SetUpCard({required this.schoolName, required this.saving, required this.onSetUp, this.notice});

  final String schoolName;
  final bool saving;
  final String? notice;
  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_tree_rounded, size: 44),
              const SizedBox(height: 14),
              Text('Set up $schoolName\'s structure', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                'The school\'s sections and leadership have not been set up yet. Start from the standard sections '
                '(Nursery, Primary and Secondary, each with a head), then rename them and appoint your people.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: saving ? null : onSetUp,
                icon: saving
                    ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_fix_high_rounded),
                label: const Text('Use the standard sections'),
              ),
              if (notice != null) ...[
                const SizedBox(height: 16),
                Text(notice!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.schoolName,
    required this.compact,
    required this.onDashboard,
  });

  final String schoolName;
  final bool compact;
  final VoidCallback onDashboard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'PROPRIETOR · SCHOOL GOVERNANCE',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'School Structure & Leadership',
          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 8),
        Text(
          'Sections and leadership for $schoolName.',
          style: theme.textTheme.bodyLarge?.copyWith(
            height: 1.5,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(onPressed: onDashboard, child: const Text('Dashboard')),
        const Tooltip(
          message: 'Secondary assignments belongs to the Principal feature.',
          child: OutlinedButton(onPressed: null, child: Text('Secondary assignments')),
        ),
      ],
    );
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [text, const SizedBox(height: 16), actions],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 3, child: text),
        const SizedBox(width: 24),
        Flexible(child: Align(alignment: Alignment.topRight, child: actions)),
      ],
    );
  }
}

class _GovernanceBanner extends StatelessWidget {
  const _GovernanceBanner({required this.campuses});

  final List<Campus> campuses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.admin_panel_settings_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'OWNER CONTROL',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(width: 10),
          Chip(label: Text(campuses.isEmpty ? 'No campus yet' : campuses.first.name)),
        ],
      ),
    );
  }
}

class _SectionGrid extends StatelessWidget {
  const _SectionGrid({
    required this.sections,
    required this.campuses,
    required this.selectedSectionId,
    required this.onSelected,
    required this.compact,
  });

  final List<AcademicSection> sections;
  final List<Campus> campuses;
  final String selectedSectionId;
  final ValueChanged<String> onSelected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = compact ? 1 : (width >= 1100 ? 3 : 2);
    final campusNames = {for (final campus in campuses) campus.id: campus.name};
    return GridView.count(
      crossAxisCount: columns,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      // A touch taller than before: the card's fixed row of text (stage, name, campus,
      // leader title/name, class count) was overflowing its own box by a few pixels.
      childAspectRatio: compact ? 1.8 : 1.2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        for (final section in sections)
          _SectionCard(
            section: section,
            campusName: campusNames[section.campusId],
            selected: selectedSectionId == section.id,
            onTap: () => onSelected(section.id),
          ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section, required this.campusName, required this.selected, required this.onTap});

  final AcademicSection section;

  /// The real campus's name, or null when this section has not been assigned to one yet.
  final String? campusName;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: selected ? 2 : 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(section.stage.toUpperCase(), style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 5),
              Text(section.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              Text(campusName ?? 'Not assigned to a campus', style: theme.textTheme.bodySmall),
              const Spacer(),
              Text(ProprietorStructureRepository.headTitleFor(section), style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(
                section.leaderName.isEmpty ? 'Not yet appointed' : section.leaderName,
                style: section.leaderName.isEmpty ? const TextStyle(fontStyle: FontStyle.italic) : null,
              ),
              const SizedBox(height: 8),
              Text('${section.classes} configured classes', style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _StructureWorkspace extends StatelessWidget {
  const _StructureWorkspace({
    required this.compact,
    required this.section,
    required this.leaders,
    required this.allLeaders,
    required this.people,
    required this.selectedPerson,
    required this.level,
    required this.title,
    required this.department,
    required this.reportsTo,
    required this.possibleManagers,
    required this.saving,
    required this.notice,
    required this.headChoiceReset,
    required this.onReplaceHead,
    required this.onPersonChanged,
    required this.onLevelChanged,
    required this.onTitleChanged,
    required this.onDepartmentChanged,
    required this.onReportsToChanged,
    required this.onAppoint,
    required this.onInviteStaff,
  });

  final bool compact;
  final AcademicSection section;
  final List<LeadershipAppointment> leaders;
  final List<LeadershipAppointment> allLeaders;
  final List<String> people;
  final String selectedPerson;
  final LeadershipLevel level;
  final TextEditingController title;
  final String department;
  final String? reportsTo;
  final List<LeadershipAppointment> possibleManagers;
  final bool saving;
  final String? notice;
  final int headChoiceReset;
  final void Function(String person, String? title) onReplaceHead;
  final ValueChanged<String> onPersonChanged;
  final ValueChanged<LeadershipLevel> onLevelChanged;
  final ValueChanged<String> onTitleChanged;
  final ValueChanged<String> onDepartmentChanged;
  final ValueChanged<String?> onReportsToChanged;
  final VoidCallback onAppoint;
  final VoidCallback onInviteStaff;

  @override
  Widget build(BuildContext context) {
    final left = _ModuleCard(
      title: section.name,
      subtitle: 'Section head and delegated leadership.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HeadControl(
            section: section,
            people: people,
            saving: saving,
            resetToken: headChoiceReset,
            onChanged: onReplaceHead,
            onInviteStaff: onInviteStaff,
          ),
          const SizedBox(height: 16),
          for (final leader in leaders)
            _HierarchyRow(leader: leader, allLeaders: allLeaders),
        ],
      ),
    );
    if (people.isEmpty) {
      final right = _ModuleCard(
        title: 'Appoint leader',
        subtitle: 'Add a deputy, HOD, coordinator or section head.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('No staff members yet. Add your real staff first, then come back to appoint them.'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onInviteStaff,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Add staff'),
            ),
          ],
        ),
      );
      return compact
          ? Column(children: [left, const SizedBox(height: 14), right])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 3, child: left), const SizedBox(width: 14), Expanded(flex: 2, child: right)]);
    }
    final right = _ModuleCard(
      title: 'Appoint leader',
      subtitle: 'Add a deputy, HOD, coordinator or section head.',
      child: Column(
        children: [
          DropdownButtonFormField<String>(
          isExpanded: true,
            key: ValueKey('person-$selectedPerson'),
            initialValue: people.contains(selectedPerson) ? selectedPerson : null,
            decoration: const InputDecoration(labelText: 'Staff member'),
            items: [for (final person in people) DropdownMenuItem(value: person, child: Text(person))],
            onChanged: saving ? null : (value) { if (value != null) onPersonChanged(value); },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<LeadershipLevel>(
          isExpanded: true,
            key: ValueKey('level-${level.name}'),
            initialValue: level,
            decoration: const InputDecoration(labelText: 'Leadership level'),
            items: [for (final item in LeadershipLevel.values) DropdownMenuItem(value: item, child: Text(item.label))],
            onChanged: saving ? null : (value) { if (value != null) onLevelChanged(value); },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: title,
            decoration: const InputDecoration(labelText: 'Official title', hintText: 'e.g. Vice Principal Academics'),
            onChanged: onTitleChanged,
          ),
          if (level == LeadershipLevel.sectionHead &&
              ProprietorStructureRepository.headTitleChoices(section).length > 1) ...[
            const SizedBox(height: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: title,
              builder: (context, value, _) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final choice in ProprietorStructureRepository.headTitleChoices(section))
                    ChoiceChip(
                      key: ValueKey('appoint-head-title-$choice'),
                      label: Text(choice),
                      selected: value.text.trim() == choice,
                      onSelected: saving
                          ? null
                          : (_) {
                              title.text = choice;
                              onTitleChanged(choice);
                            },
                    ),
                ],
              ),
            ),
          ],
          if (level == LeadershipLevel.hod) ...[
            const SizedBox(height: 12),
            TextFormField(
              initialValue: department,
              decoration: const InputDecoration(labelText: 'Department', hintText: 'e.g. Science'),
              onChanged: onDepartmentChanged,
            ),
          ],
          if (level != LeadershipLevel.sectionHead) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
            isExpanded: true,
              key: ValueKey('manager-${section.id}-${reportsTo ?? 'none'}'),
              initialValue: possibleManagers.any((m) => m.id == reportsTo) ? reportsTo : null,
              decoration: InputDecoration(
                labelText: 'Reports to',
                helperText: possibleManagers.isEmpty
                    ? 'Appoint the section head first: everyone else reports to the head or a deputy.'
                    : null,
                helperMaxLines: 2,
              ),
              items: [
                for (final manager in possibleManagers)
                  DropdownMenuItem(value: manager.id, child: Text('${manager.title} · ${manager.person}')),
              ],
              onChanged: saving ? null : onReportsToChanged,
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: saving ? null : onAppoint,
              icon: saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.person_add_alt_1_rounded),
              label: Text(saving ? 'Saving…' : 'Create appointment'),
            ),
          ),
          if (notice != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(notice!),
            ),
          ],
        ],
      ),
    );

    if (compact) return Column(children: [left, const SizedBox(height: 14), right]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Expanded(flex: 3, child: left), const SizedBox(width: 14), Expanded(flex: 2, child: right)],
    );
  }
}

/// The section head's card: who heads the section and under what title. Primary's head is the Headmaster or the
/// Headmistress: the owner says which before choosing the person, and can change it later. A nursery's head is the
/// Head of Nursery.
class _HeadControl extends StatefulWidget {
  const _HeadControl({
    required this.section,
    required this.people,
    required this.saving,
    required this.resetToken,
    required this.onChanged,
    required this.onInviteStaff,
  });

  final AcademicSection section;
  final List<String> people;
  final bool saving;
  final int resetToken;
  final void Function(String person, String? title) onChanged;
  final VoidCallback onInviteStaff;

  @override
  State<_HeadControl> createState() => _HeadControlState();
}

class _HeadControlState extends State<_HeadControl> {
  String? _title;

  @override
  void initState() {
    super.initState();
    _title = ProprietorStructureRepository.defaultHeadTitle(widget.section);
  }

  @override
  void didUpdateWidget(_HeadControl old) {
    super.didUpdateWidget(old);
    if (old.section.id != widget.section.id ||
        old.section.leaderTitle != widget.section.leaderTitle ||
        old.section.leaderName != widget.section.leaderName ||
        old.resetToken != widget.resetToken) {
      _title = ProprietorStructureRepository.defaultHeadTitle(widget.section);
    }
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final hasLeader = section.leaderName.isNotEmpty;
    final choices = ProprietorStructureRepository.headTitleChoices(section);
    final mustChoose = choices.length > 1;
    final shownTitle = ProprietorStructureRepository.headTitleFor(section);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SECTION HEAD', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Text(shownTitle, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
          Text(hasLeader ? section.leaderName : 'Not yet appointed', style: hasLeader ? null : const TextStyle(fontStyle: FontStyle.italic)),
          if (mustChoose && widget.people.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Title', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final choice in choices)
                  ChoiceChip(
                    key: ValueKey('head-title-$choice'),
                    label: Text(choice),
                    selected: _title == choice,
                    onSelected: widget.saving
                        ? null
                        : (_) {
                            setState(() => _title = choice);
                            // The same head under the other title: saved at once.
                            if (hasLeader && choice != section.leaderTitle) widget.onChanged(section.leaderName, choice);
                          },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (widget.people.isEmpty)
            OutlinedButton.icon(
              onPressed: widget.onInviteStaff,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Add staff to appoint one'),
            )
          else
            DropdownButtonFormField<String>(
              isExpanded: true,
              key: ValueKey('head-${section.id}-${section.leaderName}-${widget.resetToken}'),
              initialValue: widget.people.contains(section.leaderName) ? section.leaderName : null,
              decoration: InputDecoration(
                labelText: hasLeader ? 'Replace section head' : 'Appoint the ${_title ?? shownTitle}',
                helperText: _title == null ? 'Choose ${choices.join(' or ')} first.' : null,
              ),
              items: [for (final person in widget.people) DropdownMenuItem(value: person, child: Text(person))],
              onChanged: widget.saving || _title == null
                  ? null
                  : (value) {
                      if (value != null && value != section.leaderName) widget.onChanged(value, _title);
                    },
            ),
        ],
      ),
    );
  }
}

class _HierarchyRow extends StatelessWidget {
  const _HierarchyRow({required this.leader, required this.allLeaders});

  final LeadershipAppointment leader;
  final List<LeadershipAppointment> allLeaders;

  @override
  Widget build(BuildContext context) {
    LeadershipAppointment? manager;
    for (final item in allLeaders) {
      if (item.id == leader.reportsTo) {
        manager = item;
        break;
      }
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(leader.level.label.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                Text(leader.title, style: const TextStyle(fontWeight: FontWeight.w900)),
                Text(leader.person),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(leader.department == null ? 'Section leadership' : 'Department: ${leader.department}'),
                const SizedBox(height: 3),
                Text(manager == null ? 'Top of section' : 'Reports to ${manager.title}', style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.title, required this.subtitle, required this.child});

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}
