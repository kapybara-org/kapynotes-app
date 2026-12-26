#ifndef RUNNER_MEETING_AUDIO_H_
#define RUNNER_MEETING_AUDIO_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/method_channel.h>

#include <functional>
#include <memory>

#include "call_watcher.h"
#include "meeting_recorder.h"

// Backs lib/meetings/platform_meeting_audio.dart on Windows: the
// kapynotes/meeting_audio channel and its two event channels, one for a
// recording's events and one for calls starting and ending. The same
// messages as macos/Runner/MeetingAudio.swift.
//
// The recorder exists from the first start, and the call watcher only while
// Dart listens for calls. Both report on threads of their own; what they
// report is handed to the platform thread through a message-only window.
class MeetingAudio {
 public:
  explicit MeetingAudio(flutter::BinaryMessenger* messenger);
  // Ends any recording with every piece closed.
  ~MeetingAudio();

  MeetingAudio(const MeetingAudio&) = delete;
  MeetingAudio& operator=(const MeetingAudio&) = delete;

 private:
  using Sink = flutter::EventSink<flutter::EncodableValue>;

  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);
  MeetingRecorder& Recorder();
  void OnPlatform(std::function<void()> task);
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> events_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> calls_;
  std::unique_ptr<Sink> event_sink_;
  std::unique_ptr<Sink> call_sink_;
  std::unique_ptr<MeetingRecorder> recorder_;
  std::unique_ptr<CallWatcher> watcher_;
};

#endif  // RUNNER_MEETING_AUDIO_H_
