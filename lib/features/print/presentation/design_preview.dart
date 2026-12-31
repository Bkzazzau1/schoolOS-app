import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

/// Turns a PDF into one PNG picture for each page. Replaceable in tests, where there is no platform to draw with.
typedef PdfPageRasterizer = Stream<Uint8List> Function(Uint8List pdf);

Stream<Uint8List> rasterPdfPages(Uint8List pdf) async* {
  await for (final page in Printing.raster(pdf, dpi: 110)) {
    yield await page.toPng();
  }
}

/// The live preview of a design: the PDF [build] makes, drawn page by page, made again a moment after [signature]
/// stops changing (so typing does not redraw on every letter).
class DesignPreview extends StatefulWidget {
  const DesignPreview({
    super.key,
    required this.build,
    required this.signature,
    this.rasterize = rasterPdfPages,
    this.delay = const Duration(milliseconds: 450),
  });

  final Future<Uint8List> Function() build;

  /// Anything that changes when the design does (its JSON, say).
  final String signature;
  final PdfPageRasterizer rasterize;
  final Duration delay;

  @override
  State<DesignPreview> createState() => _DesignPreviewState();
}

class _DesignPreviewState extends State<DesignPreview> {
  List<Uint8List> _pages = const [];
  bool _drawing = false;
  String? _problem;
  Timer? _timer;
  int _round = 0;

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void didUpdateWidget(DesignPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signature != widget.signature) {
      _timer?.cancel();
      _timer = Timer(widget.delay, _draw);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _draw() async {
    final round = ++_round;
    setState(() => _drawing = true);
    try {
      final pdf = await widget.build();
      final pages = <Uint8List>[];
      await for (final page in widget.rasterize(pdf)) {
        pages.add(page);
      }
      if (!mounted || round != _round) return;
      setState(() {
        _pages = pages;
        _problem = null;
        _drawing = false;
      });
    } catch (_) {
      if (!mounted || round != _round) return;
      setState(() {
        _problem = 'The preview cannot be drawn on this device. Use "Preview as PDF" instead.';
        _drawing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(children: [
      if (_problem != null && _pages.isEmpty)
        Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_problem!, textAlign: TextAlign.center)))
      else
        ListView.separated(
          key: const Key('design-preview-pages'),
          padding: const EdgeInsets.all(16),
          itemCount: _pages.length,
          separatorBuilder: (_, __) => const SizedBox(height: 16),
          itemBuilder: (context, index) => DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [BoxShadow(color: theme.shadowColor.withValues(alpha: 0.18), blurRadius: 8, offset: const Offset(0, 2))],
            ),
            child: Semantics(label: 'Page ${index + 1} of the preview', child: Image.memory(_pages[index], gaplessPlayback: true)),
          ),
        ),
      if (_drawing) const Positioned(top: 8, right: 8, child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
    ]);
  }
}
