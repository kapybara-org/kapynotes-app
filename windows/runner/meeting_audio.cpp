#include "meeting_audio.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <vector>

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

constexpr char kChannel[] = "kapynotes/meeting_audio";
constexpr char kEvents[] = "kapynotes/meeting_audio/events";
constexpr char kCalls[] = "kapynotes/meeting_audio/calls";
constexpr wchar_t kWindowClass[] = L"KapyNotesMeetingAudio";
constexpr UINT kRunTask = WM_APP + 1;

std::wstring Wide(const std::string& text) {
  if (text.empty()) return {};
  const int size = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        out.data(), size);
  return out;
}

const std::string* StringArgument(const EncodableValue* arguments,
                                  const char* key) {
  const auto* map = std::get_if<EncodableMap>(arguments);
  if (!map) return nullptr;
  auto found = map->find(EncodableValue(key));
  if (found == map->end()) return nullptr;
  return std::get_if<std::string>(&found->second);
}

EncodableValue Message(const MeetingEvent& event) {
  switch (event.type) {
    case MeetingEvent::Type::kSegment:
      return EncodableValue(EncodableMap{
          {EncodableValue("type"), EncodableValue("segment")},
          {EncodableValue("index"), EncodableValue(event.index)},
          {EncodableValue("atMs"),
           EncodableValue(static_cast<int>(event.at * 1000 + 0.5))},
      });
    case MeetingEvent::Type::kCallSoundLost:
      return EncodableValue(EncodableMap{
          {EncodableValue("type"), EncodableValue("callSoundLost")}});
    case MeetingEvent::Type::kCallSilent:
      return EncodableValue(EncodableMap{
          {EncodableValue("type"), EncodableValue("callSilent")},
          {EncodableValue("silent"), EncodableValue(event.silent)},
      });
    case MeetingEvent::Type::kLevel:
      return EncodableValue(EncodableMap{
          {EncodableValue("type"), EncodableValue("level")},
          {EncodableValue("value"), EncodableValue(event.level)},
      });
    case MeetingEvent::Type::kDiskFull:
      return EncodableValue(
          EncodableMap{{EncodableValue("type"), EncodableValue("diskFull")}});
    case MeetingEvent::Type::kFailed:
      break;
  }
  return EncodableValue(EncodableMap{
      {EncodableValue("type"), EncodableValue("failed")},
      {EncodableValue("code"), EncodableValue(event.code)},
  });
}

// |exe|'s icon at |side| pixels square, as PNG: what Settings › Meetings
// shows beside an app's name. Empty when Windows gives none.
std::vector<uint8_t> IconPng(const std::wstring& exe, int side) {
  ComPtr<IShellItemImageFactory> factory;
  if (FAILED(::SHCreateItemFromParsingName(exe.c_str(), nullptr,
                                           IID_PPV_ARGS(&factory)))) {
    return {};
  }
  HBITMAP bitmap = nullptr;
  if (FAILED(factory->GetImage(
          {side, side}, SIIGBF_ICONONLY | SIIGBF_BIGGERSIZEOK, &bitmap))) {
    return {};
  }
  std::vector<uint8_t> png;
  ComPtr<IWICImagingFactory> wic;
  ComPtr<IWICBitmap> source;
  ComPtr<IStream> stream(::SHCreateMemStream(nullptr, 0));
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (stream &&
      SUCCEEDED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                   CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic))) &&
      SUCCEEDED(wic->CreateBitmapFromHBITMAP(bitmap, nullptr, WICBitmapUseAlpha,
                                             &source)) &&
      SUCCEEDED(
          wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) &&
      SUCCEEDED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
      SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) &&
      SUCCEEDED(frame->Initialize(nullptr)) &&
      SUCCEEDED(frame->SetSize(side, side)) &&
      SUCCEEDED(frame->SetPixelFormat(&format)) &&
      SUCCEEDED(frame->WriteSource(source.Get(), nullptr)) &&
      SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit())) {
    ULARGE_INTEGER size{};
    if (SUCCEEDED(::IStream_Size(stream.Get(), &size)) &&
        SUCCEEDED(::IStream_Reset(stream.Get()))) {
      png.resize(static_cast<size_t>(size.QuadPart));
      if (FAILED(::IStream_Read(stream.Get(), png.data(),
                                static_cast<ULONG>(png.size())))) {
        png.clear();
      }
    }
  }
  ::DeleteObject(bitmap);
  return png;
}

}  // namespace

MeetingAudio::MeetingAudio(flutter::BinaryMessenger* messenger) {
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.lpszClassName = kWindowClass;
  ::RegisterClassW(&window_class);
  window_ = ::CreateWindowExW(0, kWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                              nullptr, window_class.hInstance, nullptr);

  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannel, &codec);
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });

  events_ = std::make_unique<flutter::EventChannel<EncodableValue>>(
      messenger, kEvents, &codec);
  events_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [this](const EncodableValue*, std::unique_ptr<Sink>&& sink)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            event_sink_ = std::move(sink);
            return nullptr;
          },
          [this](const EncodableValue*)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            event_sink_ = nullptr;
            return nullptr;
          }));

  calls_ = std::make_unique<flutter::EventChannel<EncodableValue>>(
      messenger, kCalls, &codec);
  calls_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [this](const EncodableValue*, std::unique_ptr<Sink>&& sink)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            call_sink_ = std::move(sink);
            watcher_ = std::make_unique<CallWatcher>(
                [this](CallWatcher::Change change, const MicUser& user) {
                  using Change = CallWatcher::Change;
                  const bool playing = change == Change::kPlaying;
                  const char* type = change == Change::kStarted ? "started"
                                     : change == Change::kEnded ? "ended"
                                                                : "playing";
                  EncodableValue message(EncodableMap{
                      {EncodableValue("type"), EncodableValue(type)},
                      {EncodableValue("playing"), EncodableValue(playing)},
                      {EncodableValue("pid"),
                       EncodableValue(static_cast<int>(user.pid))},
                      {EncodableValue("bundleId"),
                       EncodableValue(user.bundle_id)},
                      {EncodableValue("name"), EncodableValue(user.name)},
                  });
                  OnPlatform([this, message] {
                    if (call_sink_) call_sink_->Success(message);
                  });
                });
            return nullptr;
          },
          [this](const EncodableValue*)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            watcher_ = nullptr;
            call_sink_ = nullptr;
            return nullptr;
          }));
}

MeetingAudio::~MeetingAudio() {
  // Synchronously, so every piece is closed before the app exits.
  recorder_ = nullptr;
  watcher_ = nullptr;
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  if (events_) events_->SetStreamHandler(nullptr);
  if (calls_) calls_->SetStreamHandler(nullptr);
  if (window_) {
    // Tasks posted and never run are freed, not run: what they'd reach is gone.
    MSG message;
    while (::PeekMessageW(&message, window_, kRunTask, kRunTask, PM_REMOVE)) {
      delete reinterpret_cast<std::function<void()>*>(message.lParam);
    }
    ::DestroyWindow(window_);
  }
}

MeetingRecorder& MeetingAudio::Recorder() {
  if (!recorder_) {
    recorder_ =
        std::make_unique<MeetingRecorder>([this](const MeetingEvent& event) {
          EncodableValue message = Message(event);
          OnPlatform([this, message] {
            if (event_sink_) event_sink_->Success(message);
          });
        });
  }
  return *recorder_;
}

void MeetingAudio::Handle(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  std::shared_ptr<flutter::MethodResult<EncodableValue>> reply(
      std::move(result));
  auto done = [this, reply] { OnPlatform([reply] { reply->Success(); }); };
  if (method == "hearing") {
    reply->Success(EncodableValue(MeetingRecorder::HearsCalls() ? "callAndRoom"
                                                                : "roomOnly"));
  } else if (method == "start") {
    const std::string* folder = StringArgument(call.arguments(), "folder");
    if (!folder) return reply->Error("badArguments");
    Recorder().Start(Wide(*folder), [this, reply](const std::string& error) {
      OnPlatform([reply, error] {
        if (error.empty()) {
          reply->Success();
        } else {
          reply->Error(error);
        }
      });
    });
  } else if (method == "microphoneRefused") {
    reply->Success(EncodableValue(MicrophoneRefusedByWindows()));
  } else if (method == "pause") {
    Recorder().Pause(done);
  } else if (method == "resume") {
    Recorder().Resume(done);
  } else if (method == "stop") {
    Recorder().Stop(done);
  } else if (method == "appIcon") {
    const std::string* id = StringArgument(call.arguments(), "bundleId");
    const std::wstring exe = id ? ExePathFor(*id) : std::wstring();
    std::vector<uint8_t> png =
        exe.empty() ? std::vector<uint8_t>() : IconPng(exe, 64);
    if (png.empty()) return reply->Success();
    reply->Success(EncodableValue(std::move(png)));
  } else {
    reply->NotImplemented();
  }
}

void MeetingAudio::OnPlatform(std::function<void()> task) {
  auto* posted = new std::function<void()>(std::move(task));
  if (!window_ ||
      !::PostMessageW(window_, kRunTask, 0, reinterpret_cast<LPARAM>(posted))) {
    delete posted;
  }
}

LRESULT CALLBACK MeetingAudio::WindowProc(HWND window, UINT message,
                                          WPARAM wparam, LPARAM lparam) {
  if (message == kRunTask) {
    std::unique_ptr<std::function<void()>> task(
        reinterpret_cast<std::function<void()>*>(lparam));
    (*task)();
    return 0;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}
