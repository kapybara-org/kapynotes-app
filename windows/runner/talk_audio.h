#ifndef RUNNER_TALK_AUDIO_H_
#define RUNNER_TALK_AUDIO_H_

#include <flutter/event_channel.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>

class TalkDevice;

class TalkAudio {
 public:
  static constexpr UINT kReady = WM_APP + 74;
  TalkAudio(flutter::BinaryMessenger* messenger, HWND window);
  ~TalkAudio();
  void Deliver();

 private:
  using Value = flutter::EncodableValue;
  using Reply = std::shared_ptr<flutter::MethodResult<Value>>;
  using Task = std::function<void()>;
  void Handle(const flutter::MethodCall<Value>& call, Reply reply);
  void Post(Task task);
  void OnPlatform(Task task);
  void Run();

  HWND window_;
  flutter::MethodChannel<Value> channel_;
  flutter::EventChannel<Value> sound_;
  std::unique_ptr<flutter::EventSink<Value>> sink_;
  int generation_ = 0;
  std::mutex mutex_;
  std::condition_variable wake_;
  std::deque<Task> commands_;
  std::deque<Task> results_;
  bool quit_ = false;
  std::thread worker_;
  std::unique_ptr<TalkDevice> device_;
  int session_ = 0;
};

#endif
