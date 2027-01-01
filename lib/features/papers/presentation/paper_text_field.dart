import 'package:flutter/material.dart';

import '../domain/paper_markup.dart';
import 'paper_text.dart';

/// A box for a question's words, with buttons for bold, italic, underline, a blank and maths, and a preview of how it
/// prints. The teacher never types code: the buttons put the markers in (docs/contracts/question-papers.md).
class PaperTextField extends StatefulWidget {
  const PaperTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.fieldKey,
    this.minLines = 1,
    this.maxLines = 6,
    this.blanks = false,
    this.maxLength = 4000,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final Key? fieldKey;
  final int minLines;
  final int maxLines;

  /// Offer the "blank" button (fill in the blank questions).
  final bool blanks;
  final int maxLength;

  @override
  State<PaperTextField> createState() => _PaperTextFieldState();
}

class _PaperTextFieldState extends State<PaperTextField> {
  late final TextEditingController _controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(PaperTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) _controller.text = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _changed() {
    widget.onChanged(_controller.text);
    setState(() {});
  }

  void _wrap(String marker) {
    final selection = _controller.selection;
    final text = _controller.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final chosen = text.substring(start, end);
    final inner = chosen.isEmpty ? 'words' : chosen;
    final replaced = text.replaceRange(start, end, '$marker$inner$marker');
    _controller.value = TextEditingValue(
      text: replaced,
      selection: TextSelection(baseOffset: start + marker.length, extentOffset: start + marker.length + inner.length),
    );
    _changed();
  }

  void _insert(String value) {
    final selection = _controller.selection;
    final text = _controller.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    _controller.value = TextEditingValue(
      text: text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    _changed();
  }

  Future<void> _maths() async {
    final tex = await showDialog<String>(context: context, builder: (_) => const MathsDialog());
    if (tex != null && tex.trim().isNotEmpty) _insert('\\(${tex.trim()}\\)');
  }

  @override
  Widget build(BuildContext context) {
    final text = _controller.text;
    final problem = checkText(text);
    final scheme = Theme.of(context).colorScheme;
    Widget button(String tooltip, Widget icon, VoidCallback onPressed, String key) => IconButton(
          key: ValueKey('${widget.label}-$key'),
          tooltip: tooltip,
          icon: icon,
          visualDensity: VisualDensity.compact,
          onPressed: onPressed,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: widget.fieldKey,
          controller: _controller,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          maxLength: widget.maxLength,
          decoration: InputDecoration(labelText: widget.label, counterText: ''),
          onChanged: (_) => _changed(),
        ),
        Wrap(
          children: [
            button('Bold', const Icon(Icons.format_bold), () => _wrap('**'), 'bold'),
            button('Italic', const Icon(Icons.format_italic), () => _wrap('*'), 'italic'),
            button('Underline', const Icon(Icons.format_underline), () => _wrap('__'), 'underline'),
            if (widget.blanks) button('A blank to fill in', const Icon(Icons.space_bar), () => _insert('___'), 'blank'),
            TextButton.icon(
              key: ValueKey('${widget.label}-maths'),
              onPressed: _maths,
              icon: const Icon(Icons.functions),
              label: const Text('Maths'),
            ),
          ],
        ),
        if (problem.isNotEmpty)
          Text(problem, style: TextStyle(color: scheme.error, fontSize: 12))
        else if (text.isNotEmpty && !isPlainText(text))
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(border: Border.all(color: scheme.outlineVariant), borderRadius: BorderRadius.circular(6)),
            child: PaperText(text),
          ),
      ],
    );
  }
}

/// One button of the maths keyboard: what it shows, and the TeX it puts in ("|" is where the cursor goes).
class MathsKey {
  const MathsKey(this.label, this.insert, {this.tooltip = ''});
  final String label;
  final String insert;
  final String tooltip;
}

const mathsKeyGroups = <String, List<MathsKey>>{
  'Numbers': [
    MathsKey('a/b', r'\frac{|}{}', tooltip: 'Fraction'),
    MathsKey('1 a/b', r'1\frac{|}{}', tooltip: 'Mixed fraction'),
    MathsKey('x²', r'^{|}', tooltip: 'Power'),
    MathsKey('x₂', r'_{|}', tooltip: 'Subscript'),
    MathsKey('√', r'\sqrt{|}', tooltip: 'Square root'),
    MathsKey('∛', r'\sqrt[3]{|}', tooltip: 'Cube root'),
    MathsKey('×', r'\times '),
    MathsKey('÷', r'\div '),
    MathsKey('±', r'\pm '),
    MathsKey('≠', r'\ne '),
    MathsKey('≈', r'\approx '),
    MathsKey('≤', r'\le '),
    MathsKey('≥', r'\ge '),
    MathsKey('%', r'\%'),
    MathsKey('( )', r'\left( | \right)', tooltip: 'Brackets that grow'),
    MathsKey('·', r'\cdot '),
  ],
  'Geometry': [
    MathsKey('°', r'^{\circ}', tooltip: 'Degrees'),
    MathsKey('∠', r'\angle ', tooltip: 'Angle'),
    MathsKey('△', r'\triangle ', tooltip: 'Triangle'),
    MathsKey('∥', r'\parallel ', tooltip: 'Parallel'),
    MathsKey('⊥', r'\perp ', tooltip: 'Perpendicular'),
    MathsKey('≅', r'\cong ', tooltip: 'Congruent'),
    MathsKey('AB⃗', r'\vec{|}', tooltip: 'Vector'),
    MathsKey('A̅B̅', r'\overline{|}', tooltip: 'Line segment'),
    MathsKey('→AB', r'\overrightarrow{|}', tooltip: 'Ray'),
    MathsKey('π', r'\pi '),
    MathsKey('θ', r'\theta '),
  ],
  'Algebra': [
    MathsKey('Σ', r'\sum_{i=1}^{n} |', tooltip: 'Sum'),
    MathsKey('∫', r'\int_{|}^{} ', tooltip: 'Integral'),
    MathsKey('lim', r'\lim_{x \to |} ', tooltip: 'Limit'),
    MathsKey('∞', r'\infty '),
    MathsKey('log', r'\log_{|} ', tooltip: 'Logarithm'),
    MathsKey('sin', r'\sin '),
    MathsKey('cos', r'\cos '),
    MathsKey('tan', r'\tan '),
    MathsKey('matrix', r'\begin{pmatrix} | & b \\ c & d \end{pmatrix}', tooltip: 'Matrix'),
    MathsKey('∴', r'\therefore ', tooltip: 'Therefore'),
    MathsKey('∵', r'\because ', tooltip: 'Because'),
    MathsKey('⇒', r'\Rightarrow '),
  ],
  'Sets': [
    MathsKey('∈', r'\in '),
    MathsKey('∉', r'\notin '),
    MathsKey('⊂', r'\subset '),
    MathsKey('⊆', r'\subseteq '),
    MathsKey('∪', r'\cup '),
    MathsKey('∩', r'\cap '),
    MathsKey('∅', r'\emptyset '),
    MathsKey('{ }', r'\{ | \}', tooltip: 'Set braces'),
  ],
  'Greek': [
    MathsKey('α', r'\alpha '),
    MathsKey('β', r'\beta '),
    MathsKey('γ', r'\gamma '),
    MathsKey('δ', r'\delta '),
    MathsKey('λ', r'\lambda '),
    MathsKey('μ', r'\mu '),
    MathsKey('σ', r'\sigma '),
    MathsKey('φ', r'\phi '),
    MathsKey('ω', r'\omega '),
    MathsKey('Δ', r'\Delta '),
    MathsKey('Σ', r'\Sigma '),
    MathsKey('Ω', r'\Omega '),
  ],
  'Chemistry': [
    MathsKey('H₂O', r'\mathrm{|}', tooltip: 'A formula, upright (type H_2O inside)'),
    MathsKey('→', r'\rightarrow ', tooltip: 'Gives'),
    MathsKey('⇌', r'\rightleftharpoons ', tooltip: 'Reversible'),
    MathsKey('ⁿ⁺', r'^{|+}', tooltip: 'Charge'),
    MathsKey('text', r'\text{|}', tooltip: 'Words inside maths'),
  ],
};

/// The maths keyboard: buttons put TeX in, and the preview shows how it will print.
class MathsDialog extends StatefulWidget {
  const MathsDialog({super.key, this.initial = ''});

  final String initial;

  @override
  State<MathsDialog> createState() => _MathsDialogState();
}

class _MathsDialogState extends State<MathsDialog> {
  late final TextEditingController _tex = TextEditingController(text: widget.initial);
  String _group = mathsKeyGroups.keys.first;

  @override
  void dispose() {
    _tex.dispose();
    super.dispose();
  }

  void _press(MathsKey key) {
    final text = _tex.text;
    final selection = _tex.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final cursor = key.insert.indexOf('|');
    final insert = key.insert.replaceFirst('|', '');
    _tex.value = TextEditingValue(
      text: text.replaceRange(start, end, insert),
      selection: TextSelection.collapsed(offset: start + (cursor < 0 ? insert.length : cursor)),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final problem = checkMaths(_tex.text);
    return AlertDialog(
      title: const Text('Maths'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                key: const ValueKey('maths-preview'),
                constraints: const BoxConstraints(minHeight: 56),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: _tex.text.trim().isEmpty
                    ? const Text('Tap the buttons below.')
                    : SingleChildScrollView(scrollDirection: Axis.horizontal, child: MathsView(_tex.text, style: const TextStyle(fontSize: 20))),
              ),
              if (_tex.text.trim().isNotEmpty && problem.isNotEmpty)
                Text(problem, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                children: [
                  for (final group in mathsKeyGroups.keys)
                    ChoiceChip(
                      key: ValueKey('maths-group-$group'),
                      label: Text(group),
                      selected: group == _group,
                      onSelected: (_) => setState(() => _group = group),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final key in mathsKeyGroups[_group]!)
                    Tooltip(
                      message: key.tooltip.isEmpty ? key.label : key.tooltip,
                      child: OutlinedButton(
                        key: ValueKey('maths-key-${key.insert}'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(44, 40), padding: const EdgeInsets.symmetric(horizontal: 8)),
                        onPressed: () => _press(key),
                        child: Text(key.label),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('maths-tex'),
                controller: _tex,
                decoration: const InputDecoration(labelText: 'Numbers and letters', helperText: 'Type numbers and letters here; the buttons add the rest.'),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('maths-insert'),
          onPressed: _tex.text.trim().isEmpty || problem.isNotEmpty ? null : () => Navigator.pop(context, _tex.text),
          child: const Text('Put it in'),
        ),
      ],
    );
  }
}
