import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../data/papers_api.dart';
import '../domain/paper_document.dart';
import '../domain/paper_models.dart';
import 'question_preview.dart';

/// The question bank: approved questions of this subject, to reuse in a paper. A question another teacher set stays
/// hidden until its exam has been sat. Pops with the questions chosen, or null.
class PaperBankPage extends StatefulWidget {
  const PaperBankPage({
    super.key,
    required this.membership,
    required this.api,
    required this.subjectId,
    required this.classId,
    required this.className,
    this.topics = const [],
  });

  final SchoolMembership membership;
  final PapersApi api;
  final String subjectId;
  final String classId;
  final String className;
  final List<PaperTopic> topics;

  @override
  State<PaperBankPage> createState() => _PaperBankPageState();
}

class _PaperBankPageState extends State<PaperBankPage> {
  final _words = TextEditingController();
  List<BankQuestion>? _found;
  String? _problem;
  String? _type;
  String? _topicId;
  bool _thisClass = true;
  final _chosen = <String>{};

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _problem = null);
    try {
      final found = await widget.api.bank(
        widget.membership,
        subjectId: widget.subjectId,
        classId: _thisClass ? widget.classId : null,
        topicId: _topicId,
        type: _type,
        words: _words.text,
      );
      if (mounted) setState(() => _found = found);
    } catch (error) {
      if (mounted) setState(() => _problem = paperError(error).message);
    }
  }

  void _done() {
    final found = _found ?? const <BankQuestion>[];
    Navigator.pop(context, [for (final q in found) if (_chosen.contains(q.id)) q]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final found = _found;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Question bank'),
        actions: [
          TextButton(
            key: const ValueKey('bank-add'),
            onPressed: _chosen.isEmpty ? null : _done,
            child: Text(_chosen.isEmpty ? 'Add' : 'Add ${_chosen.length}'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            'Approved questions of this subject. Questions other teachers set appear once their exam has been sat.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('bank-words'),
            controller: _words,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: 'Words in the question',
              suffixIcon: IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: _search),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<String?>(
                key: const ValueKey('bank-type'),
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Any type')),
                  for (final t in QuestionType.values) DropdownMenuItem(value: t.wire, child: Text(t.label)),
                ],
                onChanged: (v) {
                  _type = v;
                  _search();
                },
              ),
            ),
            if (widget.topics.isNotEmpty)
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<String?>(
                  key: const ValueKey('bank-topic'),
                  initialValue: _topicId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Topic'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Any topic')),
                    for (final t in widget.topics) DropdownMenuItem(value: t.id, child: Text(t.title, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) {
                    _topicId = v;
                    _search();
                  },
                ),
              ),
            FilterChip(
              key: const ValueKey('bank-this-class'),
              label: Text('${widget.className} only'),
              selected: _thisClass,
              onSelected: (v) {
                _thisClass = v;
                _search();
              },
            ),
          ]),
          const SizedBox(height: 12),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (found == null && _problem == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
          if (found != null && found.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('No questions in the bank match. Questions join the bank when their paper is approved.',
                  key: ValueKey('bank-empty'), textAlign: TextAlign.center),
            ),
          for (final q in found ?? const <BankQuestion>[])
            Card(
              key: ValueKey('bank-${q.id}'),
              child: InkWell(
                onTap: () => setState(() => _chosen.contains(q.id) ? _chosen.remove(q.id) : _chosen.add(q.id)),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Checkbox(
                      value: _chosen.contains(q.id),
                      onChanged: (v) => setState(() => v == true ? _chosen.add(q.id) : _chosen.remove(q.id)),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          [q.type.label, marksLabel(q.marks), q.className, if (q.topic.isNotEmpty) q.topic, if (q.mine) 'yours']
                              .join(' · '),
                          style: theme.textTheme.labelMedium,
                        ),
                        const SizedBox(height: 6),
                        QuestionPreview(
                          question: q.question,
                          load: (asset) => widget.api.bankPicture(widget.membership, q.id, asset),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
