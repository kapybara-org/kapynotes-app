#include "ai_media.h"

#include <windows.h>

#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <objbase.h>
#include <oleauto.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include <flutter/standard_method_codec.h>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

constexpr char kChannelName[] = "kapynotes/ai_media";

// Posted by the worker thread to hand a finished call back to the platform
// thread. Flutter's method results may only be completed there.
constexpr UINT kAiMediaFinished = WM_APP + 73;

constexpr DWORD kVideo =
    static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
constexpr DWORD kAudio =
    static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);

// The last still is taken this far before the end, in 100 ns units, where
// there is still a frame to take.
constexpr LONGLONG kEndMargin = 500000;

// The rate and bit rate, in bytes per second, a track that isn't AAC is
// encoded at: one Media Foundation's AAC encoder takes.
constexpr UINT32 kAacSampleRate = 48000;
constexpr UINT32 kAacBytesPerSecond = 16000;

std::wstring Widen(const std::string& value) {
  if (value.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                                 static_cast<int>(value.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(), static_cast<int>(value.size()),
                      out.data(), size);
  return out;
}

// Media Foundation started for the life of one call. Reference-counted by the
// platform, so calls running at the same time are safe.
class MediaFoundationSession {
 public:
  MediaFoundationSession() : ok_(SUCCEEDED(MFStartup(MF_VERSION))) {}
  ~MediaFoundationSession() {
    if (ok_) MFShutdown();
  }
  bool ok() const { return ok_; }

 private:
  bool ok_;
};

// One finished call, on its way back to the platform thread.
struct Completion {
  std::unique_ptr<flutter::MethodResult<EncodableValue>> result;
  EncodableValue value;
};

template <typename T>
const T* Argument(const EncodableMap* arguments, const char* key) {
  if (arguments == nullptr) return nullptr;
  const auto found = arguments->find(EncodableValue(key));
  return found == arguments->end() ? nullptr : std::get_if<T>(&found->second);
}

// A decoded RGB32 frame of `width` by `height`, turned clockwise by
// `rotation` degrees, as a JPEG at quality 80. Empty when WIC can't.
std::vector<uint8_t> Jpeg(IWICImagingFactory* wic, IMFSample* sample,
                          UINT32 width, UINT32 height, UINT32 rotation) {
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->ConvertToContiguousBuffer(buffer.GetAddressOf()))) {
    return {};
  }
  const UINT32 row = width * 4;
  std::vector<BYTE> pixels(static_cast<size_t>(row) * height);
  ComPtr<IMF2DBuffer> lines;
  BYTE* first = nullptr;
  LONG pitch = 0;
  if (SUCCEEDED(buffer.As(&lines)) &&
      SUCCEEDED(lines->Lock2D(&first, &pitch))) {
    for (UINT32 y = 0; y < height; ++y) {
      memcpy(pixels.data() + static_cast<size_t>(y) * row,
             first + static_cast<LONG_PTR>(y) * pitch, row);
    }
    lines->Unlock2D();
  } else {
    BYTE* bytes = nullptr;
    DWORD length = 0;
    if (FAILED(buffer->Lock(&bytes, nullptr, &length))) return {};
    const bool whole = length >= pixels.size();
    if (whole) memcpy(pixels.data(), bytes, pixels.size());
    buffer->Unlock();
    if (!whole) return {};
  }

  ComPtr<IWICBitmap> bitmap;
  if (FAILED(wic->CreateBitmapFromMemory(
          width, height, GUID_WICPixelFormat32bppBGR, row,
          static_cast<UINT>(pixels.size()), pixels.data(),
          bitmap.GetAddressOf()))) {
    return {};
  }
  ComPtr<IWICBitmapSource> turned = bitmap;
  ComPtr<IWICBitmapFlipRotator> rotator;
  if (rotation != 0 &&
      SUCCEEDED(wic->CreateBitmapFlipRotator(rotator.GetAddressOf())) &&
      SUCCEEDED(rotator->Initialize(
          bitmap.Get(), rotation == 90    ? WICBitmapTransformRotate90
                        : rotation == 180 ? WICBitmapTransformRotate180
                                          : WICBitmapTransformRotate270))) {
    turned = rotator;
  }
  ComPtr<IWICFormatConverter> converter;
  UINT out_width = 0;
  UINT out_height = 0;
  if (FAILED(wic->CreateFormatConverter(converter.GetAddressOf())) ||
      FAILED(converter->Initialize(turned.Get(), GUID_WICPixelFormat24bppBGR,
                                   WICBitmapDitherTypeNone, nullptr, 0,
                                   WICBitmapPaletteTypeCustom)) ||
      FAILED(converter->GetSize(&out_width, &out_height))) {
    return {};
  }

  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> options;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, stream.GetAddressOf())) ||
      FAILED(wic->CreateEncoder(GUID_ContainerFormatJpeg, nullptr,
                                encoder.GetAddressOf())) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(frame.GetAddressOf(),
                                     options.GetAddressOf()))) {
    return {};
  }
  PROPBAG2 option = {};
  option.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
  VARIANT quality;
  VariantInit(&quality);
  quality.vt = VT_R4;
  quality.fltVal = 0.8f;
  options->Write(1, &option, &quality);
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  if (FAILED(frame->Initialize(options.Get())) ||
      FAILED(frame->SetSize(out_width, out_height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(frame->WriteSource(converter.Get(), nullptr)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }

  HGLOBAL memory = nullptr;
  STATSTG stat = {};
  if (FAILED(GetHGlobalFromStream(stream.Get(), &memory)) ||
      FAILED(stream->Stat(&stat, STATFLAG_NONAME))) {
    return {};
  }
  const auto* data = static_cast<const uint8_t*>(GlobalLock(memory));
  if (data == nullptr) return {};
  std::vector<uint8_t> jpeg(data, data + stat.cbSize.LowPart);
  GlobalUnlock(memory);
  return jpeg;
}

// Stills at `fractions` of the video's length, its longest side at most
// `max_side`, in order. A still that can't be read is left out.
EncodableValue Frames(const std::string& path,
                      const std::vector<double>& fractions, int max_side) {
  EncodableList frames;
  MediaFoundationSession session;
  ComPtr<IWICImagingFactory> wic;
  ComPtr<IMFAttributes> attributes;
  ComPtr<IMFSourceReader> reader;
  if (!session.ok() || max_side <= 0 ||
      FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(wic.GetAddressOf()))) ||
      FAILED(MFCreateAttributes(attributes.GetAddressOf(), 1)) ||
      FAILED(attributes->SetUINT32(
          MF_SOURCE_READER_ENABLE_ADVANCED_VIDEO_PROCESSING, TRUE)) ||
      FAILED(MFCreateSourceReaderFromURL(Widen(path).c_str(), attributes.Get(),
                                         reader.GetAddressOf()))) {
    return EncodableValue(frames);
  }

  PROPVARIANT duration;
  PropVariantInit(&duration);
  if (FAILED(reader->GetPresentationAttribute(
          static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION,
          &duration))) {
    return EncodableValue(frames);
  }
  const LONGLONG length = static_cast<LONGLONG>(duration.uhVal.QuadPart);
  PropVariantClear(&duration);

  ComPtr<IMFMediaType> native;
  UINT32 width = 0;
  UINT32 height = 0;
  if (length <= 0 ||
      FAILED(reader->GetNativeMediaType(kVideo, 0, native.GetAddressOf())) ||
      FAILED(MFGetAttributeSize(native.Get(), MF_MT_FRAME_SIZE, &width,
                                &height)) ||
      width == 0 || height == 0) {
    return EncodableValue(frames);
  }
  const UINT32 rotation =
      MFGetAttributeUINT32(native.Get(), MF_MT_VIDEO_ROTATION, 0);

  // The reader's video processor scales as it converts, so each frame
  // arrives at the size it is kept at.
  const double scale = std::min(
      1.0, static_cast<double>(max_side) / std::max(width, height));
  const UINT32 out_width =
      std::max<UINT32>(2, static_cast<UINT32>(width * scale) & ~1u);
  const UINT32 out_height =
      std::max<UINT32>(2, static_cast<UINT32>(height * scale) & ~1u);
  ComPtr<IMFMediaType> rgb;
  reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS),
                             FALSE);
  reader->SetStreamSelection(kVideo, TRUE);
  if (FAILED(MFCreateMediaType(rgb.GetAddressOf()))) {
    return EncodableValue(frames);
  }
  rgb->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  rgb->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
  rgb->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  MFSetAttributeSize(rgb.Get(), MF_MT_FRAME_SIZE, out_width, out_height);
  MFSetAttributeRatio(rgb.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  if (FAILED(reader->SetCurrentMediaType(kVideo, nullptr, rgb.Get()))) {
    return EncodableValue(frames);
  }

  for (const double fraction : fractions) {
    const LONGLONG target =
        std::min(static_cast<LONGLONG>(fraction * length),
                 std::max<LONGLONG>(0, length - kEndMargin));
    PROPVARIANT position;
    PropVariantInit(&position);
    position.vt = VT_I8;
    position.hVal.QuadPart = target;
    if (FAILED(reader->SetCurrentPosition(GUID_NULL, position))) continue;
    // A seek lands on the key frame before the time asked for, so frames are
    // read until one reaches it, or the video ends.
    ComPtr<IMFSample> still;
    while (true) {
      DWORD flags = 0;
      LONGLONG time = 0;
      ComPtr<IMFSample> sample;
      if (FAILED(reader->ReadSample(kVideo, 0, nullptr, &flags, &time,
                                    sample.GetAddressOf())) ||
          (flags & MF_SOURCE_READERF_ENDOFSTREAM)) {
        break;
      }
      if (!sample) continue;
      still = sample;
      if (time >= target) break;
    }
    if (!still) continue;
    std::vector<uint8_t> jpeg =
        Jpeg(wic.Get(), still.Get(), out_width, out_height, rotation);
    if (!jpeg.empty()) frames.push_back(EncodableValue(std::move(jpeg)));
  }
  return EncodableValue(frames);
}

// An audio type with everything the sink writer insists on spelled out.
ComPtr<IMFMediaType> AudioType(const GUID& subtype, UINT32 channels,
                               UINT32 bytes_per_second) {
  ComPtr<IMFMediaType> type;
  if (FAILED(MFCreateMediaType(type.GetAddressOf()))) return nullptr;
  type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
  type->SetGUID(MF_MT_SUBTYPE, subtype);
  type->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
  type->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, channels);
  type->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, kAacSampleRate);
  type->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, bytes_per_second);
  if (subtype == MFAudioFormat_PCM) {
    type->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, channels * 2);
  }
  return type;
}

// The first audio track into an `.m4a` at `out_path`. An AAC track's
// samples go in as they are, since the sink writer adds no encoder when what
// it is given is what it stores; any other track is decoded by the reader and
// encoded to AAC by the writer.
bool Audio(const std::string& path, const std::string& out_path) {
  MediaFoundationSession session;
  ComPtr<IMFSourceReader> reader;
  ComPtr<IMFMediaType> native;
  GUID subtype = GUID_NULL;
  if (!session.ok() ||
      FAILED(MFCreateSourceReaderFromURL(Widen(path).c_str(), nullptr,
                                         reader.GetAddressOf())) ||
      FAILED(reader->GetNativeMediaType(kAudio, 0, native.GetAddressOf())) ||
      FAILED(native->GetGUID(MF_MT_SUBTYPE, &subtype))) {
    return false;
  }
  reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS),
                             FALSE);
  reader->SetStreamSelection(kAudio, TRUE);

  ComPtr<IMFMediaType> stored = native;
  ComPtr<IMFMediaType> given = native;
  if (subtype != MFAudioFormat_AAC) {
    const UINT32 channels = std::clamp<UINT32>(
        MFGetAttributeUINT32(native.Get(), MF_MT_AUDIO_NUM_CHANNELS, 2), 1, 2);
    stored = AudioType(MFAudioFormat_AAC, channels, kAacBytesPerSecond);
    const ComPtr<IMFMediaType> pcm =
        AudioType(MFAudioFormat_PCM, channels, kAacSampleRate * channels * 2);
    if (stored == nullptr || pcm == nullptr ||
        FAILED(reader->SetCurrentMediaType(kAudio, nullptr, pcm.Get())) ||
        FAILED(reader->GetCurrentMediaType(
            kAudio, given.ReleaseAndGetAddressOf()))) {
      return false;
    }
  }

  const std::wstring out = Widen(out_path);
  DeleteFileW(out.c_str());
  ComPtr<IMFSinkWriter> writer;
  DWORD stream = 0;
  bool written =
      SUCCEEDED(MFCreateSinkWriterFromURL(out.c_str(), nullptr, nullptr,
                                          writer.GetAddressOf())) &&
      SUCCEEDED(writer->AddStream(stored.Get(), &stream)) &&
      SUCCEEDED(writer->SetInputMediaType(stream, given.Get(), nullptr)) &&
      SUCCEEDED(writer->BeginWriting());
  LONGLONG start = -1;
  bool any = false;
  while (written) {
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample(kAudio, 0, nullptr, &flags, &time,
                                  sample.GetAddressOf()))) {
      written = false;
      break;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!sample) continue;
    if (start < 0) start = time;
    sample->SetSampleTime(time - start);
    written = SUCCEEDED(writer->WriteSample(stream, sample.Get()));
    any = true;
  }
  written = written && any && SUCCEEDED(writer->Finalize());
  writer.Reset();
  if (!written) DeleteFileW(out.c_str());
  return written;
}

LRESULT CALLBACK CompletionWndProc(HWND window, UINT message, WPARAM wparam,
                                   LPARAM lparam) {
  if (message != kAiMediaFinished) {
    return DefWindowProc(window, message, wparam, lparam);
  }
  std::unique_ptr<Completion> done(reinterpret_cast<Completion*>(lparam));
  done->result->Success(done->value);
  return 0;
}

// A message-only window, created on the platform thread, whose only job is to
// be somewhere a worker thread can post to. See audio_decode.cpp.
HWND CreateCompletionWindow() {
  static const wchar_t kClassName[] = L"KapyNotesAiMedia";
  static bool registered = false;
  HINSTANCE instance = GetModuleHandle(nullptr);
  if (!registered) {
    WNDCLASSW window_class = {};
    window_class.lpfnWndProc = CompletionWndProc;
    window_class.hInstance = instance;
    window_class.lpszClassName = kClassName;
    RegisterClassW(&window_class);
    registered = true;
  }
  return CreateWindowExW(0, kClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                         nullptr, instance, nullptr);
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<EncodableValue>>
RegisterAiMediaChannel(flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());

  const HWND completion = CreateCompletionWindow();

  channel->SetMethodCallHandler(
      [completion](
          const flutter::MethodCall<EncodableValue>& call,
          std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const bool frames = call.method_name() == "videoFrames";
        if (!frames && call.method_name() != "videoAudio") {
          result->NotImplemented();
          return;
        }
        const auto* arguments = std::get_if<EncodableMap>(call.arguments());
        const auto* path = Argument<std::string>(arguments, "path");
        const auto* fractions = Argument<EncodableList>(arguments, "fractions");
        const auto* max_side = Argument<int32_t>(arguments, "maxSide");
        const auto* out_path = Argument<std::string>(arguments, "outPath");
        if (path == nullptr ||
            (frames ? fractions == nullptr || max_side == nullptr
                    : out_path == nullptr)) {
          result->Error("arguments");
          return;
        }
        if (completion == nullptr) {
          result->Success(frames ? EncodableValue(EncodableList())
                                 : EncodableValue(false));
          return;
        }
        std::vector<double> at;
        if (frames) {
          for (const auto& fraction : *fractions) {
            if (const auto* value = std::get_if<double>(&fraction)) {
              at.push_back(*value);
            }
          }
        }

        // Off the UI thread: decoding a minute of video for its stills, or
        // copying its sound, is seconds of work.
        auto pending = std::make_unique<Completion>();
        pending->result = std::move(result);
        std::thread([source = *path, out = out_path ? *out_path : std::string(),
                     at = std::move(at), side = max_side ? *max_side : 0,
                     frames, completion, raw = pending.release()]() {
          // Every thread that touches COM initialises it for itself.
          const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
          raw->value = frames ? Frames(source, at, side)
                              : EncodableValue(Audio(source, out));
          if (SUCCEEDED(com)) CoUninitialize();
          // Ownership passes to the window procedure, which runs on the
          // platform thread and is the only place the result may be answered.
          if (!PostMessage(completion, kAiMediaFinished, 0,
                           reinterpret_cast<LPARAM>(raw))) {
            delete raw;
          }
        }).detach();
      });

  return channel;
}
