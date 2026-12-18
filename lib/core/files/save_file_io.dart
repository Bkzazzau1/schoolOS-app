import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> saveBytesToDevice(String fileName, Uint8List bytes) async {
  final directory = await getApplicationDocumentsDirectory();
  final target = File(p.join(directory.path, fileName));
  await target.writeAsBytes(bytes, flush: true);
  return target.path;
}

Future<String> saveTextToDevice(String fileName, String text) =>
    saveBytesToDevice(fileName, Uint8List.fromList(utf8.encode(text)));
