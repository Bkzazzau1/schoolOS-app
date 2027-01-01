import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The ink a signature is drawn in: a dark blue, like a pen.
const signatureInk = Color(0xFF14205A);

/// Holds the strokes of a signature being drawn, so the screen around the pad can clear, undo and save it.
class SignatureController extends ChangeNotifier {
  final List<List<Offset>> _strokes = [];
  Size _size = Size.zero;

  List<List<Offset>> get strokes => List.unmodifiable(_strokes);
  bool get isEmpty => _strokes.every((stroke) => stroke.isEmpty);

  void _start(Offset point) {
    _strokes.add([point]);
    notifyListeners();
  }

  void _extend(Offset point) {
    if (_strokes.isEmpty) return;
    _strokes.last.add(point);
    notifyListeners();
  }

  void undo() {
    if (_strokes.isEmpty) return;
    _strokes.removeLast();
    notifyListeners();
  }

  void clear() {
    _strokes.clear();
    notifyListeners();
  }

  /// Adds a whole stroke at once (for tests, and for anything that already has the points).
  void addStroke(List<Offset> points) {
    if (points.isEmpty) return;
    _strokes.add(List.of(points));
    notifyListeners();
  }

  /// The signature as a PNG on a transparent page, drawn at [scale] times the pad's size so it prints sharply.
  /// Null when nothing has been drawn.
  Future<Uint8List?> toPng({double scale = 3}) async {
    if (isEmpty) return null;
    final size = _size == Size.zero ? const Size(600, 200) : _size;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    paintStrokes(canvas, _strokes);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * scale).ceil(),
      (size.height * scale).ceil(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data?.buffer.asUint8List();
  }
}

void paintStrokes(Canvas canvas, List<List<Offset>> strokes) {
  final pen = Paint()
    ..color = signatureInk
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  for (final stroke in strokes) {
    if (stroke.isEmpty) continue;
    if (stroke.length == 1) {
      canvas.drawCircle(stroke.first, 1.6, Paint()..color = signatureInk);
      continue;
    }
    final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
    for (var i = 1; i < stroke.length - 1; i++) {
      final mid = Offset(
        (stroke[i].dx + stroke[i + 1].dx) / 2,
        (stroke[i].dy + stroke[i + 1].dy) / 2,
      );
      path.quadraticBezierTo(stroke[i].dx, stroke[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(stroke.last.dx, stroke.last.dy);
    canvas.drawPath(path, pen);
  }
}

/// Where the signer signs with a finger (or a mouse or stylus): a white card with a line to sign on.
class SignaturePad extends StatelessWidget {
  const SignaturePad({super.key, required this.controller, this.height = 190});

  final SignatureController controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          controller._size = Size(constraints.maxWidth, constraints.maxHeight);
          return GestureDetector(
            key: const Key('signature-pad'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) => controller._start(details.localPosition),
            onPanUpdate: (details) => controller._extend(details.localPosition),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => CustomPaint(
                painter: _PadPainter(controller.strokes, scheme.outline),
                child: controller.isEmpty
                    ? Center(
                        child: Text(
                          'Sign here',
                          style: TextStyle(color: scheme.outline, fontSize: 16),
                        ),
                      )
                    : const SizedBox.expand(),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.strokes, this.guide);

  final List<List<Offset>> strokes;
  final Color guide;

  @override
  void paint(Canvas canvas, Size size) {
    final line = size.height * 0.74;
    canvas.drawLine(
      Offset(24, line),
      Offset(size.width - 24, line),
      Paint()
        ..color = guide.withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );
    paintStrokes(canvas, strokes);
  }

  @override
  bool shouldRepaint(_PadPainter oldDelegate) => true;
}
