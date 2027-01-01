import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Number of static libraries zxing-cpp's C++ sources are split into.
const int _chunks = 8;

const List<String> _includes = <String>[
  'third_party/zxing-cpp/core/src',
  'native/generated',
];

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }
    final OS os = input.config.code.targetOS;
    if (os != OS.android && os != OS.iOS) return;
    final Logger logger = Logger('')
      ..level = Level.INFO
      // stdout: Flutter labels every stderr line of a hook as an error.
      ..onRecord.listen((LogRecord r) => stdout.writeln(r.message));
    const flags = <String>[
      '-fvisibility=hidden',
      '-fvisibility-inlines-hidden',
      '-ffunction-sections',
      '-fdata-sections',
    ];
    // 1. zxing-cpp's C++ sources, in parallel chunks.
    final int chunkSize = (zxingCppSources.length / _chunks).ceil();
    final List<String> libraries = <String>[];
    final List<CBuilder> builders = <CBuilder>[];
    for (int i = 0; i * chunkSize < zxingCppSources.length; i++) {
      libraries.add('fzx_core$i');
      builders.add(
        CBuilder.library(
          name: 'fzx_core$i',
          sources: zxingCppSources.skip(i * chunkSize).take(chunkSize).toList(),
          includes: _includes,
          defines: const {'ZXING_INTERNAL': null},
          flags: flags,
          language: Language.cpp,
          std: 'c++20',
          linkModePreference: LinkModePreference.static,
        ),
      );
    }
    libraries.add('fzx_zueci');
    builders.add(
      CBuilder.library(
        name: 'fzx_zueci',
        sources: const ['third_party/zxing-cpp/core/src/libzueci/zueci.c'],
        includes: _includes,
        defines: const {'ZUECI_EMBED_NO_TO_ECI': null},
        flags: flags,
        linkModePreference: LinkModePreference.static,
      ),
    );
    // A C builder names its object files out0.o, out1.o... in the output
    // directory, so parallel builders need a directory each. The static
    // libraries are intermediates: without an assetName they are not
    // reported as assets.
    final List<String> libraryDirectories = <String>[];
    await Future.wait(<Future<void>>[
      for (final (int i, CBuilder builder) in builders.indexed)
        () {
          final BuildInput part = BuildInput(<String, Object?>{
            ...input.json,
            'out_dir_shared': input.outputDirectory
                .resolve('part$i/')
                .toFilePath(),
          });
          libraryDirectories.add(part.outputDirectory.toFilePath());
          return builder.run(input: part, output: output, logger: logger);
        }(),
    ]);

    // 2. The shared library with the C ABI.
    final CBuilder engine = CBuilder.library(
      name: 'fzx',
      assetName: 'fzx',
      sources: const <String>['native/fzx.cpp'],
      includes: _includes,
      defines: const {'ZXING_INTERNAL': null},
      flags: <String>[
        ...flags,
        if (os == OS.iOS) '-Wl,-dead_strip',
        if (os == OS.android) ...[
          '-Wl,--gc-sections',
          '-Wl,--exclude-libs,ALL',
          '-Wl,-z,max-page-size=16384',
        ],
      ],
      language: Language.cpp,
      std: 'c++20',
      cppLinkStdLib: os == OS.android ? 'c++_static' : null,
      libraries: [...libraries, if (os == OS.android) 'm'],
      libraryDirectories: libraryDirectories,
    );
    await engine.run(input: input, output: output, logger: logger);
    output.dependencies.add(input.packageRoot.resolve('native/fzx.h'));
    output.dependencies.add(
      input.packageRoot.resolve('native/generated/Version.h'),
    );
  });
}

const zxingCppSources = [
  'third_party/zxing-cpp/core/src/Barcode.cpp',
  'third_party/zxing-cpp/core/src/BarcodeFormat.cpp',
  'third_party/zxing-cpp/core/src/BinaryBitmap.cpp',
  'third_party/zxing-cpp/core/src/BitArray.cpp',
  'third_party/zxing-cpp/core/src/BitMatrix.cpp',
  'third_party/zxing-cpp/core/src/BitSource.cpp',
  'third_party/zxing-cpp/core/src/CharacterSet.cpp',
  'third_party/zxing-cpp/core/src/ConcentricFinder.cpp',
  'third_party/zxing-cpp/core/src/Content.cpp',
  'third_party/zxing-cpp/core/src/ECI.cpp',
  'third_party/zxing-cpp/core/src/Error.cpp',
  'third_party/zxing-cpp/core/src/GTIN.cpp',
  'third_party/zxing-cpp/core/src/GlobalHistogramBinarizer.cpp',
  'third_party/zxing-cpp/core/src/GridSampler.cpp',
  'third_party/zxing-cpp/core/src/HRI.cpp',
  'third_party/zxing-cpp/core/src/HybridBinarizer.cpp',
  'third_party/zxing-cpp/core/src/JSON.cpp',
  'third_party/zxing-cpp/core/src/LocalGrid.cpp',
  'third_party/zxing-cpp/core/src/MultiFormatReader.cpp',
  'third_party/zxing-cpp/core/src/PerspectiveTransform.cpp',
  'third_party/zxing-cpp/core/src/ReadBarcode.cpp',
  'third_party/zxing-cpp/core/src/ReedSolomon.cpp',
  'third_party/zxing-cpp/core/src/ResultPoint.cpp',
  'third_party/zxing-cpp/core/src/TextDecoder.cpp',
  'third_party/zxing-cpp/core/src/Utf.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRBitMatrixParser.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRCodecMode.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRDataBlock.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRDecoder.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRDetector.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRErrorCorrectionLevel.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRFormatInformation.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRReader.cpp',
  'third_party/zxing-cpp/core/src/qrcode/QRVersion.cpp',
];
