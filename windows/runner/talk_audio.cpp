#include "talk_audio.h"

#include <avrt.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>

#include "meeting_recorder.h"
#include "talk_device.h"

namespace {
template <typename T>
T Argument(const flutter::EncodableValue* args, const char* name) {
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (map) {
    auto it = map->find(flutter::EncodableValue(name));
    if (it != map->end()) {
      if (const auto* value = std::get_if<T>(&it->second)) return *value;
    }
  }
  return {};
}
}  // namespace

TalkAudio::TalkAudio(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      channel_(messenger, "kapynotes/talk_audio",
               &flutter::StandardMethodCodec::GetInstance()),
      sound_(messenger, "kapynotes/talk_audio/sound",
             &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
  sound_.SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<Value>>(
          [this](const Value*, std::unique_ptr<flutter::EventSink<Value>>&& sink)
              -> std::unique_ptr<flutter::StreamHandlerError<Value>> {
            sink_ = std::move(sink);
            return nullptr;
          },
          [this](const Value*)
              -> std::unique_ptr<flutter::StreamHandlerError<Value>> {
            sink_.reset();
            return nullptr;
          }));
}

TalkAudio::~TalkAudio() {
  channel_.SetMethodCallHandler(nullptr);
  sound_.SetStreamHandler(nullptr);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    quit_ = true;
  }
  wake_.notify_one();
  if (worker_.joinable()) worker_.join();
}

void TalkAudio::Handle(const flutter::MethodCall<Value>& call, Reply reply) {
  const auto& method = call.method_name();
  const auto* args = call.arguments();
  if (method == "allowed") {
    reply->Success(Value(!MicrophoneRefusedByWindows()));
  } else if (method == "hear" || method == "carryOn") {
    const bool start = method == "hear";
    if (start) ++generation_;
    Post([this, start, generation = generation_, reply] {
      if (start) {
        session_ = generation;
        device_ = std::make_unique<TalkDevice>();
      }
      const HRESULT hr = device_ ? device_->Open() : E_FAIL;
      if (start && FAILED(hr)) device_.reset();
      OnPlatform([reply, start, hr] {
        if (start && hr == E_ACCESSDENIED) {
          reply->Error("microphoneRefused");
        } else {
          reply->Success(Value(SUCCEEDED(hr)));
        }
      });
    });
  } else if (method == "play") {
    Post([this, turn = Argument<int>(args, "turn"),
          block = Argument<TalkPcm::Bytes>(args, "pcm")] {
      if (device_) device_->pcm.Play(turn, block);
    });
    reply->Success();
  } else if (method == "ring") {
    Post([this, block = Argument<TalkPcm::Bytes>(args, "pcm")]() mutable {
      if (!device_) return;
      device_->Flush();
      device_->pcm.Ring(std::move(block));
    });
    reply->Success();
  } else if (method == "stop") {
    Post([this, turn = Argument<int>(args, "turn"), reply] {
      if (device_) device_->Flush();
      const int ms = device_ ? device_->pcm.Stop(turn) : 0;
      OnPlatform([reply, ms] { reply->Success(Value(ms)); });
    });
  } else if (method == "close") {
    ++generation_;
    Post([this, tone = Argument<TalkPcm::Bytes>(args, "tone"), reply] {
      if (device_) device_->Finish(tone);
      device_.reset();
      OnPlatform([reply] { reply->Success(); });
    });
  } else {
    reply->NotImplemented();
  }
}

void TalkAudio::Post(Task task) {
  if (!worker_.joinable()) worker_ = std::thread(&TalkAudio::Run, this);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    commands_.push_back(std::move(task));
  }
  wake_.notify_one();
}

void TalkAudio::OnPlatform(Task task) {
  std::lock_guard<std::mutex> lock(mutex_);
  results_.push_back(std::move(task));
  if (results_.size() == 1) ::PostMessageW(window_, kReady, 0, 0);
}

void TalkAudio::Deliver() {
  std::deque<Task> results;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    results.swap(results_);
  }
  for (auto& task : results) task();
}

void TalkAudio::Run() {
  const HRESULT com = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HANDLE priority = nullptr;
  bool active = false;
  for (;;) {
    std::deque<Task> commands;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      auto ready = [this] { return quit_ || !commands_.empty(); };
      if (device_) {
        wake_.wait_for(lock, std::chrono::milliseconds(5), ready);
      } else {
        wake_.wait(lock, ready);
      }
      if (quit_) break;
      commands.swap(commands_);
    }
    for (auto& task : commands) task();
    const bool open = device_ && device_->IsOpen();
    if (open && !active) {
      DWORD index = 0;
      priority = ::AvSetMmThreadCharacteristicsW(L"Pro Audio", &index);
    } else if (!open && priority) {
      ::AvRevertMmThreadCharacteristics(priority);
      priority = nullptr;
    }
    active = open;
    if (device_) {
      device_->Pump([this](TalkPcm::Bytes frame) {
        OnPlatform([this, session = session_, frame = std::move(frame)] {
          if (sink_ && generation_ == session) sink_->Success(Value(frame));
        });
      });
    }
  }
  device_.reset();
  if (priority) ::AvRevertMmThreadCharacteristics(priority);
  if (SUCCEEDED(com)) ::CoUninitialize();
}
