import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

/// The AppImage this copy of the app was started from, when it is one the
/// app may put a newer release in place of: a file the person owns and may
/// write, in a folder they may write to.
///
/// Anything else stays as it was before the app updated itself on Linux: the
/// .deb and the tarball, an AppImage someone else owns or keeps read-only,
/// and one in a folder the person can't write to.
class RunningAppImage {
  const RunningAppImage({
    required this.path,
    required this.identity,
    required this.architecture,
  });

  /// The AppImage file itself, as its runtime resolved it.
  final String path;

  /// The file as it was when the app first looked, so that an install can
  /// tell whether it is still the same file in the same place.
  final FileIdentity identity;

  /// `x86_64` or `aarch64`, as the release names its AppImages.
  final String architecture;

  String get folder => File(path).parent.path;

  @visibleForTesting
  static RunningAppImage? debugOverride;

  /// Looked up once, the first time anything asks. Never under
  /// `flutter test`, whose host must not be mistaken for an app to replace.
  static RunningAppImage? get current => debugOverride ?? _current;

  static final RunningAppImage? _current =
      !kIsWeb &&
          Platform.isLinux &&
          Platform.environment['FLUTTER_TEST'] != 'true'
      ? detect()
      : null;

  /// The AppImage runtime names its file in APPIMAGE and its mount in APPDIR.
  /// Both are inherited by anything the app starts, and by anything started
  /// from a terminal inside another AppImage, so APPIMAGE alone could name
  /// some other program. Only a binary running from inside APPDIR was started
  /// by the runtime that set them.
  @visibleForTesting
  static RunningAppImage? detect({
    Map<String, String>? environment,
    String? executable,
    String? architecture,
    LinuxFiles files = const LinuxFiles(),
  }) {
    try {
      final env = environment ?? Platform.environment;
      final path = env['APPIMAGE'] ?? '';
      var mount = env['APPDIR'] ?? '';
      while (mount.length > 1 && mount.endsWith('/')) {
        mount = mount.substring(0, mount.length - 1);
      }
      if (!path.startsWith('/') || !mount.startsWith('/') || mount == '/') {
        return null;
      }
      final running = executable ?? Platform.resolvedExecutable;
      if (!running.startsWith('$mount/')) return null;

      final arch = architecture ?? _architecture();
      if (arch == null) return null;

      final identity = files.identify(path);
      if (identity == null || !identity.isRegularFile) return null;
      if (identity.owner != files.userId() || identity.mode & 0x80 == 0) {
        return null;
      }
      // A folder everyone may write in, like /tmp, lets other people plant
      // files under the names the download uses.
      final folder = File(path).parent.path;
      final folderIdentity = files.identify(folder);
      if (folderIdentity == null || folderIdentity.mode & 0x2 != 0) return null;
      if (!files.canWriteFolder(folder)) return null;
      if (!isAppImageFor(arch, _head(path))) return null;
      return RunningAppImage(
        path: path,
        identity: identity,
        architecture: arch,
      );
    } catch (error) {
      debugPrint('KapyNotes: could not look at the AppImage: $error');
      return null;
    }
  }

  static String? _architecture() => switch (Abi.current()) {
    Abi.linuxX64 => 'x86_64',
    Abi.linuxArm64 => 'aarch64',
    _ => null,
  };

  static Uint8List _head(String path) {
    final file = File(path).openSync();
    try {
      return file.readSync(headerLength);
    } finally {
      file.closeSync();
    }
  }

  /// How much of a file [isAppImageFor] reads.
  static const headerLength = 20;

  /// Whether [head], the start of a file, is a type 2 AppImage for
  /// [architecture]: a little-endian 64-bit ELF for that processor, with
  /// AppImage's magic bytes in the ELF header's padding. A file meant for
  /// another processor, or for another system altogether, would put
  /// something in the app's place that cannot start.
  static bool isAppImageFor(String architecture, List<int> head) {
    final machine = switch (architecture) {
      'x86_64' => 0x3E,
      'aarch64' => 0xB7,
      _ => null,
    };
    if (machine == null || head.length < headerLength) return false;
    return head[0] == 0x7F &&
        head[1] == 0x45 &&
        head[2] == 0x4C &&
        head[3] == 0x46 &&
        head[4] == 2 &&
        head[5] == 1 &&
        head[8] == 0x41 &&
        head[9] == 0x49 &&
        head[10] == 2 &&
        head[18] == machine &&
        head[19] == 0;
  }
}

/// What tells one file from another, and the little an update needs to keep.
@immutable
class FileIdentity {
  const FileIdentity({
    required this.device,
    required this.inode,
    required this.size,
    required this.modified,
    required this.mode,
    required this.owner,
  });

  final int device;
  final int inode;
  final int size;

  /// Nanoseconds since the epoch.
  final int modified;

  /// The type and permission bits, as `st_mode` holds them.
  final int mode;
  final int owner;

  bool get isRegularFile => mode & 0xF000 == 0x8000;

  /// The permission bits alone, without set-user-ID and the like.
  int get permissions => mode & 0x1FF;

  /// The same file, unchanged: not one put in its place, and not one written
  /// to since.
  bool isSameFileAs(FileIdentity other) =>
      device == other.device &&
      inode == other.inode &&
      size == other.size &&
      modified == other.modified;
}

/// The few calls into the C library that dart:io has no word for. Only on
/// Linux, where the layout of `statx` is the same on every processor.
class LinuxFiles {
  const LinuxFiles();

  static final _libc = DynamicLibrary.process();

  static final _statx = _libc
      .lookupFunction<
        Int32 Function(Int32, Pointer<Utf8>, Int32, Uint32, Pointer<Uint8>),
        int Function(int, Pointer<Utf8>, int, int, Pointer<Uint8>)
      >('statx');
  static final _access = _libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('access');
  static final _chmod = _libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Uint32),
        int Function(Pointer<Utf8>, int)
      >('chmod');
  static final _open = _libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  static final _fsync = _libc
      .lookupFunction<Int32 Function(Int32), int Function(int)>('fsync');
  static final _close = _libc
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _geteuid = _libc
      .lookupFunction<Uint32 Function(), int Function()>('geteuid');

  static const _atCurrentFolder = -100;
  static const _symlinkNoFollow = 0x100;
  static const _basicStats = 0x7FF;
  static const _statxSize = 256;
  static const _writable = 2;
  static const _searchable = 1;
  static const _readOnly = 0;
  static const _closeOnExec = 0x80000;

  /// [path]'s identity, or null when it can't be read. A symbolic link is
  /// followed unless [followLinks] is false, and then it is never a file.
  FileIdentity? identify(String path, {bool followLinks = true}) =>
      using((arena) {
        final buffer = arena<Uint8>(_statxSize);
        final result = _statx(
          _atCurrentFolder,
          path.toNativeUtf8(allocator: arena),
          followLinks ? 0 : _symlinkNoFollow,
          _basicStats,
          buffer,
        );
        if (result != 0) return null;
        final data = buffer.asTypedList(_statxSize).buffer.asByteData();
        int u32(int at) => data.getUint32(at, Endian.host);
        int u64(int at) => data.getUint64(at, Endian.host);
        return FileIdentity(
          owner: u32(20),
          mode: data.getUint16(28, Endian.host),
          inode: u64(32),
          size: u64(40),
          modified: data.getInt64(112, Endian.host) * 1000000000 + u32(120),
          device: (u32(136) << 32) | u32(140),
        );
      });

  int userId() => _geteuid();

  /// Whether a file can be made in [path] and renamed there.
  bool canWriteFolder(String path) => using(
    (arena) =>
        _access(path.toNativeUtf8(allocator: arena), _writable | _searchable) ==
        0,
  );

  bool setPermissions(String path, int permissions) => using(
    (arena) =>
        _chmod(path.toNativeUtf8(allocator: arena), permissions & 0x1FF) == 0,
  );

  /// Waits until what is written to [path], a file or a folder, is on the
  /// disk. Before a rename this keeps a power cut from leaving an empty file
  /// in the old one's place; after it, the rename itself.
  bool sync(String path) => using((arena) {
    final fd = _open(
      path.toNativeUtf8(allocator: arena),
      _readOnly | _closeOnExec,
    );
    if (fd < 0) return false;
    try {
      return _fsync(fd) == 0;
    } finally {
      _close(fd);
    }
  });
}
