import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// A picked file's bytes, held under a name of SkulGen's own choosing. See the
/// phone and computer version (media_local_files_io.dart) for the full story.
class CopiedMediaFile {
  const CopiedMediaFile({required this.localPath, required this.byteSize, required this.sha256});

  final String localPath;
  final int byteSize;
  final String sha256;
}

/// In a browser there is no app folder, so a file waiting to upload is kept in
/// this page's memory. It uploads while the page is open; a file still waiting
/// when the page is closed is gone, and its queued upload then says the file is
/// missing and asks for it to be picked again - the same thing the app already
/// says on a phone whose local copy was cleared.
class MediaLocalFiles {
  const MediaLocalFiles({Object? rootDirectory});

  static final _held = <String, Uint8List>{};

  Future<CopiedMediaFile> copyIntoAppStorage(Uint8List bytes, {required String suggestedExtension}) async {
    final random = Random.secure();
    final suffix = List<int>.generate(8, (_) => random.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final path = 'memory://${DateTime.now().microsecondsSinceEpoch}-$suffix$suggestedExtension';
    _held[path] = bytes;
    return CopiedMediaFile(localPath: path, byteSize: bytes.length, sha256: crypto.sha256.convert(bytes).toString());
  }

  Future<Uint8List> read(String localPath) async {
    final bytes = _held[localPath];
    if (bytes == null) throw StateError('That file is no longer on this page. Pick it again.');
    return bytes;
  }

  Future<bool> exists(String localPath) async => _held.containsKey(localPath);

  Future<void> delete(String localPath) async => _held.remove(localPath);
}
