import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../images/image_ingest.dart' show mimeForFilename;
import 'import_model.dart';

/// The files of one input a source reads, a zip or an unzipped folder, each
/// read only when asked, so an export of many gigabytes never sits in memory.
abstract class ImportEntries {
  ImportEntries();

  /// A zip's entries, or a folder's files by their paths inside it.
  factory ImportEntries.of(ImportInput input) => input.isDirectory
      ? FolderImportEntries(input.path)
      : ZipImportEntries(input.path);

  /// Every file's path, with "/" between folders.
  List<String> get names;

  int size(String name);

  Future<Uint8List> load(String name);

  /// Files handed out and not yet read.
  int pending = 0;

  /// Lets go of the file once nothing more needs it; it is opened again if
  /// something does.
  void release() {}

  /// The entry [name] as a note's file, read when the note is written; the
  /// input is let go once its last handed-out file is read.
  ImportedFile file(String name, {String? mime}) {
    pending++;
    return ImportedFile(
      name: importEntryLeaf(name),
      mime: mime ?? mimeForFilename(name),
      size: size(name),
      read: () async {
        try {
          return await load(name);
        } finally {
          if (--pending <= 0) release();
        }
      },
    );
  }
}

/// The last part of an entry's path: its file name.
String importEntryLeaf(String entry) =>
    entry.substring(entry.lastIndexOf('/') + 1);

/// Whether an entry is one a person made, not a hidden file or the folder
/// of extras a Mac adds to a zip.
bool importEntryVisible(String entry) =>
    !entry.split('/').any((part) => part.startsWith('.') || part == '__MACOSX');

class FolderImportEntries extends ImportEntries {
  FolderImportEntries(this.root);

  final String root;

  @override
  late final List<String> names = [
    for (final e in Directory(root).listSync(recursive: true))
      if (e is File)
        e.path
            .substring(root.length + 1)
            .replaceAll(Platform.pathSeparator, '/'),
  ];

  File _file(String name) => File(
    '$root${Platform.pathSeparator}${name.replaceAll('/', Platform.pathSeparator)}',
  );

  @override
  int size(String name) => _file(name).lengthSync();

  @override
  Future<Uint8List> load(String name) => _file(name).readAsBytes();
}

class ZipImportEntries extends ImportEntries {
  ZipImportEntries(this.path) {
    names = [
      for (final f in _archive.files)
        if (f.isFile) f.name,
    ];
  }

  final String path;
  InputFileStream? _stream;
  Archive? _open;

  @override
  late final List<String> names;

  Archive get _archive =>
      _open ??= ZipDecoder().decodeStream(_stream = InputFileStream(path));

  @override
  int size(String name) => _archive.findFile(name)?.size ?? 0;

  /// Inflates no more than the entry says it holds, because the import
  /// judges a file by that size before it reads it.
  @override
  Future<Uint8List> load(String name) async {
    final file = _archive.findFile(name);
    if (file == null) throw FileSystemException('Missing entry', name);
    // bzip2 decodes whole before it writes out, past any cap; the exports
    // Import reads only store or deflate.
    if (file.compression == CompressionType.bzip2) {
      throw FormatException('Compressed in a way no export uses', name);
    }
    final out = _Capped(file.size);
    file.writeContent(out);
    return out.getBytes();
  }

  @override
  void release() {
    _stream?.closeSync();
    _stream = null;
    _open = null;
  }
}

class _Capped extends OutputMemoryStream {
  _Capped(this.cap);

  final int cap;

  void _check(int more) {
    if (length + more > cap) {
      throw const FormatException('The entry is larger than it says');
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }
}
