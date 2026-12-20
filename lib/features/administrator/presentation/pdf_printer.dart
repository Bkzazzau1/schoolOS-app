import 'dart:typed_data';

import 'package:printing/printing.dart';

/// Hands a finished PDF to the platform's print/share/save sheet. Screens take
/// one of these so tests can see what would have been printed.
typedef PdfPrinter = Future<void> Function(Uint8List pdf, String name);

Future<void> printPdfBytes(Uint8List pdf, String name) =>
    Printing.layoutPdf(onLayout: (format) async => pdf, name: name);
