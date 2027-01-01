# Link a device: phone reader

This is the raw-pixel reader from [flutter_zxing 4.2.0](https://pub.dev/packages/flutter_zxing/versions/4.2.0),
including its bundled ZXing-C++ 3.2.1. Only phones scan. The build hook
returns without producing a native asset on other targets, so computers
don't ship a decoder or need its C++20 toolchain.

`lib/core.dart` keeps the isolate, FFI bindings and pixel reader. The UI,
web, image-file and writer APIs are omitted. `native/generated/Version.h`
and the hook's source list select QR reading with libzueci, without the
other readers, writing or Zint. `native/fzx.{h,cpp}` omit the file decoder.
The app bundles the notices in `lib/licenses` on Android and iOS only.

When updating, check the turned, inverted and blank frames in
`integration_test/phone_link_test.dart` on both phones.
