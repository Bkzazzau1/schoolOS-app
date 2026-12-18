import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// In a browser there is no app folder to write to: the file is handed to
/// the browser, which saves it wherever the person's downloads go.
Future<String> saveBytesToDevice(String fileName, Uint8List bytes) async {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream'));
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName
    ..style.display = 'none';
  web.document.body!.appendChild(link);
  link.click();
  link.remove();
  web.URL.revokeObjectURL(url);
  return 'your Downloads folder ($fileName)';
}

Future<String> saveTextToDevice(String fileName, String text) =>
    saveBytesToDevice(fileName, Uint8List.fromList(utf8.encode(text)));
