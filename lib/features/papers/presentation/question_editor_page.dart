import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/paper_document.dart';
import '../domain/paper_markup.dart';
import '../domain/paper_models.dart';
import 'paper_text_field.dart';

/// Picks a picture and sends it for this paper; null when nothing was chosen.
typedef PicturePicker = Future<QuestionPicture?> Function();

/// The bytes of a picture already sent, to show it.
typedef PictureLoader = Future<Uint8List> Function(String assetId);

/// Writing one question: its words, table, picture, answers, marks, answer space, topic and marking guide. Pops with
/// the question as written, or null when left without keeping it.
class QuestionEditorPage extends StatefulWidget {
  const QuestionEditorPage({
    super.key,
    required this.question,
    required this.number,
    this.topics = const [],
    this.pickPicture,
    this.loadPicture,
  });

  final PaperQuestion question;
  final int number;
  final List<PaperTopic> topics;
  final PicturePicker? pickPicture;
  final PictureLoader? loadPicture;

  @override
  State<QuestionEditorPage> createState() => _QuestionEditorPageState();
}

class _QuestionEditorPageState extends State<QuestionEditorPage> {
  late final PaperQuestion _q = PaperQuestion.fromJson(widget.question.toJson());
  bool _busy = false;

  void _set(VoidCallback change) => setState(change);

  Future<QuestionPicture?> _pick() async {
    final pick = widget.pickPicture;
    if (pick == null) return null;
    setState(() => _busy = true);
    try {
      return await pick();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('The picture was not added: $error')));
      }
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _done() {
    if (_q.type == QuestionType.fill) {
      final blanks = blankCount(_q.text);
      _q.fillAnswers = [for (var i = 0; i < blanks; i++) i < _q.fillAnswers.length ? _q.fillAnswers[i] : ''];
    }
    if (_q.type == QuestionType.matching) {
      _q.matches = [for (var i = 0; i < _q.left.length; i++) i < _q.matches.length ? _q.matches[i] : null];
      _q.matches = [for (final m in _q.matches) m != null && m < _q.right.length ? m : null];
    }
    if (_q.type == QuestionType.choice && (_q.choiceAnswer ?? 0) >= _q.options.length) _q.choiceAnswer = null;
    Navigator.pop(context, _q);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Question ${widget.number}: ${_q.type.label}'),
        actions: [
          TextButton(key: const ValueKey('question-done'), onPressed: _busy ? null : _done, child: const Text('Done')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          PaperTextField(
            label: _q.type == QuestionType.matching ? 'Instruction (optional)' : 'Question',
            fieldKey: const ValueKey('question-text'),
            value: _q.text,
            minLines: 2,
            blanks: _q.type == QuestionType.fill,
            onChanged: (v) => _set(() => _q.text = v),
          ),
          if (_q.type == QuestionType.fill)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Put a blank (three underscores, or the blank button) where each answer goes.'),
            ),
          TableEditor(table: _q.table, onChanged: (t) => _set(() => _q.table = t)),
          PictureEditor(
            picture: _q.picture,
            onPick: widget.pickPicture == null ? null : _pick,
            load: widget.loadPicture,
            onChanged: (p) => _set(() => _q.picture = p),
          ),
          const Divider(height: 32),
          ..._answers(),
          const Divider(height: 32),
          if (!_q.hasParts)
            MarksField(
              key: const ValueKey('question-marks'),
              value: _q.marks,
              label: _q.type == QuestionType.matching ? 'Marks for the whole question' : 'Marks',
              onChanged: (v) => _set(() => _q.marks = v),
            ),
          if (_q.type == QuestionType.short || (_q.type == QuestionType.theory && !_q.hasParts))
            SpaceEditor(space: _q.space, onChanged: (s) => _set(() => _q.space = s)),
          if (widget.topics.isNotEmpty)
            DropdownButtonFormField<String?>(
              key: const ValueKey('question-topic'),
              initialValue: widget.topics.any((t) => t.id == _q.topicId) ? _q.topicId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Syllabus topic (for the question bank)'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('None')),
                for (final topic in widget.topics)
                  DropdownMenuItem<String?>(
                    value: topic.id,
                    child: Text(topic.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => _set(() => _q.topicId = v),
            ),
          const SizedBox(height: 12),
          PaperTextField(
            label: 'Marking guide (only on the marking scheme)',
            fieldKey: const ValueKey('question-guide'),
            value: _q.guide,
            maxLength: 2000,
            onChanged: (v) => _set(() => _q.guide = v),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _busy ? null : _done, child: const Text('Done')),
        ],
      ),
    );
  }

  List<Widget> _answers() {
    switch (_q.type) {
      case QuestionType.choice:
        return [
          Text('Options (choose the right one)', style: Theme.of(context).textTheme.titleSmall),
          RadioGroup<int>(
            groupValue: _q.choiceAnswer,
            onChanged: (v) => _set(() => _q.choiceAnswer = v),
            child: Column(
              children: [
                for (var i = 0; i < _q.options.length; i++)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Radio<int>(key: ValueKey('option-right-$i'), value: i),
                      Expanded(
                        child: PaperTextField(
                          label: 'Option ${optionLetters[i]}',
                          fieldKey: ValueKey('option-$i'),
                          value: _q.options[i],
                          maxLength: 500,
                          maxLines: 3,
                          onChanged: (v) => _q.options[i] = v,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove this option',
                        icon: const Icon(Icons.close),
                        onPressed: _q.options.length <= 2
                            ? null
                            : () => _set(() {
                                _q.options.removeAt(i);
                                final right = _q.choiceAnswer;
                                if (right == i) {
                                  _q.choiceAnswer = null;
                                } else if (right != null && right > i) {
                                  _q.choiceAnswer = right - 1;
                                }
                              }),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          if (_q.options.length < 5)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('option-add'),
                onPressed: () => _set(() => _q.options.add('')),
                icon: const Icon(Icons.add),
                label: const Text('Add an option'),
              ),
            ),
        ];
      case QuestionType.trueFalse:
        return [
          Text('The answer', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            key: const ValueKey('true-false'),
            emptySelectionAllowed: true,
            segments: const [
              ButtonSegment(value: true, label: Text('True')),
              ButtonSegment(value: false, label: Text('False')),
            ],
            selected: {if (_q.trueFalseAnswer != null) _q.trueFalseAnswer!},
            onSelectionChanged: (s) => _set(() => _q.trueFalseAnswer = s.isEmpty ? null : s.first),
          ),
        ];
      case QuestionType.fill:
        final blanks = blankCount(_q.text);
        return [
          Text(
            blanks == 0 ? 'Add a blank to the question first.' : 'The answers',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (var i = 0; i < blanks; i++)
            TextFormField(
              key: ValueKey('fill-answer-$i'),
              initialValue: i < _q.fillAnswers.length ? _q.fillAnswers[i] : '',
              decoration: InputDecoration(labelText: 'Blank ${i + 1}'),
              maxLength: 500,
              onChanged: (v) {
                while (_q.fillAnswers.length <= i) {
                  _q.fillAnswers.add('');
                }
                _q.fillAnswers[i] = v;
              },
            ),
        ];
      case QuestionType.matching:
        return [_MatchingEditor(question: _q, onChanged: () => setState(() {}))];
      case QuestionType.short:
        return [
          PaperTextField(
            label: 'Model answer (only on the marking scheme)',
            fieldKey: const ValueKey('model-answer'),
            value: _q.modelAnswer,
            onChanged: (v) => _q.modelAnswer = v,
          ),
        ];
      case QuestionType.theory:
        return [
          PartsEditor(
            parts: _q.parts,
            depth: 1,
            pickPicture: widget.pickPicture == null ? null : _pick,
            loadPicture: widget.loadPicture,
            onChanged: () => setState(() {}),
          ),
          if (!_q.hasParts)
            PaperTextField(
              label: 'Model answer (only on the marking scheme)',
              fieldKey: const ValueKey('model-answer'),
              value: _q.modelAnswer,
              onChanged: (v) => _q.modelAnswer = v,
            ),
        ];
    }
  }
}

class _MatchingEditor extends StatelessWidget {
  const _MatchingEditor({required this.question, required this.onChanged});

  final PaperQuestion question;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final q = question;
    while (q.matches.length < q.left.length) {
      q.matches.add(null);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Column A, and the answer for each', style: Theme.of(context).textTheme.titleSmall),
        // Each box shows the words it started with, so after an item comes out the rows are built afresh.
        for (var i = 0; i < q.left.length; i++)
          KeyedSubtree(
            key: ValueKey('left-row-$i-${q.left.length}-${q.right.length}'),
            child: Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey('left-$i'),
                    initialValue: q.left[i],
                    decoration: InputDecoration(labelText: '${i + 1}.'),
                    onChanged: (v) => q.left[i] = v,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: DropdownButtonFormField<int?>(
                    key: ValueKey('match-$i'),
                    initialValue: q.matches[i] != null && q.matches[i]! < q.right.length ? q.matches[i] : null,
                    decoration: const InputDecoration(labelText: 'Answer'),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('–')),
                      for (var j = 0; j < q.right.length; j++)
                        DropdownMenuItem<int?>(value: j, child: Text(optionLetters[j])),
                    ],
                    onChanged: (v) {
                      q.matches[i] = v;
                      onChanged();
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close),
                  onPressed: q.left.length <= 2
                      ? null
                      : () {
                          q.left.removeAt(i);
                          q.matches.removeAt(i);
                          onChanged();
                        },
                ),
              ],
            ),
          ),
        if (q.left.length < 12)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('left-add'),
              onPressed: () {
                q.left.add('');
                q.matches.add(null);
                onChanged();
              },
              icon: const Icon(Icons.add),
              label: const Text('Add to column A'),
            ),
          ),
        const SizedBox(height: 8),
        Text('Column B', style: Theme.of(context).textTheme.titleSmall),
        for (var j = 0; j < q.right.length; j++)
          KeyedSubtree(
            key: ValueKey('right-row-$j-${q.right.length}'),
            child: Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey('right-$j'),
                    initialValue: q.right[j],
                    decoration: InputDecoration(labelText: '${optionLetters[j]}.'),
                    onChanged: (v) => q.right[j] = v,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close),
                  onPressed: q.right.length <= q.left.length
                      ? null
                      : () {
                          q.right.removeAt(j);
                          for (var i = 0; i < q.matches.length; i++) {
                            final m = q.matches[i];
                            if (m == j) q.matches[i] = null;
                            if (m != null && m > j) q.matches[i] = m - 1;
                          }
                          onChanged();
                        },
                ),
              ],
            ),
          ),
        if (q.right.length < 15)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('right-add'),
              onPressed: () {
                q.right.add('');
                onChanged();
              },
              icon: const Icon(Icons.add),
              label: const Text('Add to column B'),
            ),
          ),
      ],
    );
  }
}

/// The parts of a theory question, (a), (b)..., each with its own marks, or with parts (i), (ii) of its own.
class PartsEditor extends StatelessWidget {
  const PartsEditor({
    super.key,
    required this.parts,
    required this.depth,
    required this.onChanged,
    this.pickPicture,
    this.loadPicture,
  });

  final List<PaperPart> parts;
  final int depth;
  final VoidCallback onChanged;
  final PicturePicker? pickPicture;
  final PictureLoader? loadPicture;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < parts.length; i++)
          Card(
            key: ValueKey('part-${parts[i].id}'),
            margin: EdgeInsets.only(left: depth == 1 ? 0 : 16, bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('(${partLabel(i, depth)})', style: const TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text(marksLabel(parts[i].totalMarks)),
                      IconButton(
                        tooltip: 'Remove this part',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          parts.removeAt(i);
                          onChanged();
                        },
                      ),
                    ],
                  ),
                  PaperTextField(
                    label: 'Part (${partLabel(i, depth)})',
                    fieldKey: ValueKey('part-text-$depth-$i'),
                    value: parts[i].text,
                    onChanged: (v) => parts[i].text = v,
                  ),
                  TableEditor(
                    table: parts[i].table,
                    onChanged: (t) {
                      parts[i].table = t;
                      onChanged();
                    },
                  ),
                  PictureEditor(
                    picture: parts[i].picture,
                    onPick: pickPicture,
                    load: loadPicture,
                    onChanged: (p) {
                      parts[i].picture = p;
                      onChanged();
                    },
                  ),
                  if (parts[i].parts.isEmpty) ...[
                    MarksField(
                      key: ValueKey('part-marks-$depth-$i'),
                      value: parts[i].marks,
                      onChanged: (v) {
                        parts[i].marks = v;
                        onChanged();
                      },
                    ),
                    SpaceEditor(
                      space: parts[i].space,
                      onChanged: (s) {
                        parts[i].space = s;
                        onChanged();
                      },
                    ),
                    PaperTextField(
                      label: 'Model answer (only on the marking scheme)',
                      value: parts[i].answer,
                      onChanged: (v) => parts[i].answer = v,
                    ),
                  ],
                  if (depth == 1)
                    PartsEditor(
                      parts: parts[i].parts,
                      depth: 2,
                      pickPicture: pickPicture,
                      loadPicture: loadPicture,
                      onChanged: onChanged,
                    ),
                ],
              ),
            ),
          ),
        if (parts.length < 10)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('part-add-$depth-${parts.length}'),
              onPressed: () {
                parts.add(PaperPart(marks: depth == 1 ? 2 : 1, space: const AnswerSpace.lines(3)));
                onChanged();
              },
              icon: const Icon(Icons.add),
              label: Text(
                depth == 1
                    ? 'Add a part (${partLabel(parts.length, 1)})'
                    : 'Split into (${partLabel(parts.length, 2)})',
              ),
            ),
          ),
      ],
    );
  }
}

/// Marks in halves, from ½ to 100. Empty means not given yet.
class MarksField extends StatelessWidget {
  const MarksField({super.key, required this.value, required this.onChanged, this.label = 'Marks'});

  final double? value;
  final ValueChanged<double?> onChanged;
  final String label;

  static String? problem(String text) {
    if (text.trim().isEmpty) return null;
    final number = double.tryParse(text.trim());
    if (number == null || number <= 0 || number > 100 || (number * 2) != (number * 2).roundToDouble()) {
      return 'Marks go from ½ to 100, in halves (like 2 or 2.5).';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final shown = value == null ? '' : (value == value!.roundToDouble() ? '${value!.toInt()}' : '$value');
    return TextFormField(
      initialValue: shown,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
      decoration: InputDecoration(labelText: label),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (text) => problem(text ?? ''),
      onChanged: (text) =>
          onChanged(problem(text) == null && text.trim().isNotEmpty ? double.parse(text.trim()) : null),
    );
  }
}

/// How much room to leave on the paper for the answer.
class SpaceEditor extends StatelessWidget {
  const SpaceEditor({super.key, required this.space, required this.onChanged});

  final AnswerSpace space;
  final ValueChanged<AnswerSpace> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: space.kind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Space to answer on the paper'),
            items: const [
              DropdownMenuItem(value: 'none', child: Text('None')),
              DropdownMenuItem(value: 'lines', child: Text('Lines')),
              DropdownMenuItem(value: 'graph', child: Text('Graph box')),
            ],
            onChanged: (v) => onChanged(switch (v) {
              'lines' => const AnswerSpace.lines(4),
              'graph' => const AnswerSpace.graph(8),
              _ => const AnswerSpace.none(),
            }),
          ),
        ),
        if (space.kind != 'none') ...[
          const SizedBox(width: 12),
          SizedBox(
            width: 110,
            child: DropdownButtonFormField<int>(
              key: ValueKey('space-size-${space.kind}'),
              initialValue: space.kind == 'lines' ? space.lines : space.cm,
              decoration: InputDecoration(labelText: space.kind == 'lines' ? 'Lines' : 'Height (cm)'),
              items: [
                for (final n
                    in space.kind == 'lines' ? List.generate(40, (i) => i + 1) : List.generate(22, (i) => i + 3))
                  DropdownMenuItem(value: n, child: Text('$n')),
              ],
              onChanged: (n) =>
                  onChanged(space.kind == 'lines' ? AnswerSpace.lines(n ?? 4) : AnswerSpace.graph(n ?? 8)),
            ),
          ),
        ],
      ],
    );
  }
}

/// A small table in a question (the first row is the heading).
class TableEditor extends StatelessWidget {
  const TableEditor({super.key, required this.table, required this.onChanged});

  final List<List<String>>? table;
  final ValueChanged<List<List<String>>?> onChanged;

  @override
  Widget build(BuildContext context) {
    final rows = table;
    if (rows == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => onChanged([
            ['', '', ''],
            ['', '', ''],
          ]),
          icon: const Icon(Icons.table_chart_outlined),
          label: const Text('Add a table'),
        ),
      );
    }
    final columns = rows.first.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Table (the first row is the heading)', style: Theme.of(context).textTheme.titleSmall),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            children: [
              for (var r = 0; r < rows.length; r++)
                Row(
                  children: [
                    for (var c = 0; c < columns; c++)
                      SizedBox(
                        width: 90,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: TextFormField(
                            key: ValueKey('cell-$r-$c-${rows.length}-$columns'),
                            initialValue: rows[r][c],
                            style: TextStyle(fontWeight: r == 0 ? FontWeight.bold : null),
                            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                            onChanged: (v) => rows[r][c] = v,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        Wrap(
          children: [
            if (rows.length < 15)
              TextButton(
                onPressed: () => onChanged([...rows, List.filled(columns, '')]),
                child: const Text('Add a row'),
              ),
            if (rows.length > 1)
              TextButton(
                onPressed: () => onChanged(rows.sublist(0, rows.length - 1)),
                child: const Text('Remove a row'),
              ),
            if (columns < 8)
              TextButton(
                onPressed: () => onChanged([
                  for (final row in rows) [...row, ''],
                ]),
                child: const Text('Add a column'),
              ),
            if (columns > 1)
              TextButton(
                onPressed: () => onChanged([for (final row in rows) row.sublist(0, columns - 1)]),
                child: const Text('Remove a column'),
              ),
            TextButton(onPressed: () => onChanged(null), child: const Text('Remove the table')),
          ],
        ),
      ],
    );
  }
}

/// A question's picture: add one, choose how big it prints, or take it away.
class PictureEditor extends StatelessWidget {
  const PictureEditor({super.key, required this.picture, required this.onChanged, this.onPick, this.load});

  final QuestionPicture? picture;
  final ValueChanged<QuestionPicture?> onChanged;
  final Future<QuestionPicture?> Function()? onPick;
  final PictureLoader? load;

  @override
  Widget build(BuildContext context) {
    final current = picture;
    final pick = onPick;
    if (current == null) {
      if (pick == null) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () async {
            final added = await pick();
            if (added != null) onChanged(added);
          },
          icon: const Icon(Icons.image_outlined),
          label: const Text('Add a picture (diagram, map or photo)'),
        ),
      );
    }
    return Row(
      children: [
        SizedBox(
          width: 96,
          height: 72,
          child: PaperPicture(assetId: current.asset, load: load),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: current.size,
            decoration: const InputDecoration(labelText: 'Printed size'),
            items: const [
              DropdownMenuItem(value: 'small', child: Text('Small')),
              DropdownMenuItem(value: 'medium', child: Text('Medium')),
              DropdownMenuItem(value: 'large', child: Text('Full width')),
            ],
            onChanged: (v) => onChanged(QuestionPicture(current.asset, v ?? 'medium')),
          ),
        ),
        IconButton(
          tooltip: 'Remove the picture',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => onChanged(null),
        ),
      ],
    );
  }
}

/// A picture of the paper, fetched when shown.
class PaperPicture extends StatefulWidget {
  const PaperPicture({super.key, required this.assetId, this.load});

  final String assetId;
  final PictureLoader? load;

  @override
  State<PaperPicture> createState() => _PaperPictureState();
}

class _PaperPictureState extends State<PaperPicture> {
  late Future<Uint8List>? _bytes = widget.load?.call(widget.assetId);

  @override
  void didUpdateWidget(PaperPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId) _bytes = widget.load?.call(widget.assetId);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return const Icon(Icons.image_outlined);
    return FutureBuilder<Uint8List>(
      future: bytes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Tooltip(message: 'The picture could not be shown', child: Icon(Icons.broken_image_outlined));
        }
        if (!snapshot.hasData) {
          return const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
        }
        return Image.memory(
          snapshot.data!,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        );
      },
    );
  }
}
