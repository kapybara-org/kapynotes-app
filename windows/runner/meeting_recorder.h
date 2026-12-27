#ifndef RUNNER_MEETING_RECORDER_H_
#define RUNNER_MEETING_RECORDER_H_

#include <windows.h>

#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

// What a meeting recording reports, on the recorder's own thread.
struct MeetingEvent {
  enum class Type {
    // Both tracks began piece |index|, |at| seconds after the start.
    kSegment,
    // The call's sound could not be got: from here on only the room.
    kCallSoundLost,
    // Other apps are playing, yet the call's track has heard nothing but
    // silence; |silent| goes false once it hears something.
    kCallSilent,
    // How loud the meeting is, the louder track's RMS since the last one, at
    // most about eight times a second and only while on the record.
    kLevel,
    // The disk is all but full; the recording has stopped.
    kDiskFull,
    // The recording stopped on its own for another reason, |code|.
    kFailed,
  };
  explicit MeetingEvent(Type type) : type(type) {}

  Type type;
  int index = 0;
  double at = 0;
  bool silent = false;
  double level = 0;
  std::string code;
};

// Records a meeting as two tracks: everything the PC plays but Kapy Notes,
// which is the call, and the microphone, which is the room. The rules over
// it are in lib/meetings/meeting_recorder.dart; this only records. The same
// job as macos/Runner/MeetingRecorder.swift, kept to the same outcomes.
//
// The call is heard through process loopback of every process outside Kapy
// Notes' own process tree (Windows build 20348 and later), so Kapy Notes' own
// sounds never land in it. It asks the person nothing. Older Windows hears
// the room only.
//
// Each track is written in pieces, call-001.aac and room-001.aac and on, as
// ADTS: every AAC frame carries its own header, so a quit, a crash or a full
// disk leaves a piece readable up to its last whole frame, and
// lib/meetings/meeting_folder.dart joins them. A new piece starts at every
// resume, wake and change of sound device. Off the record, asleep and
// stopped, both captures are stopped outright: nothing is captured, not
// captured and thrown away. Within a piece both tracks follow the clock: a
// stretch a capture gave nothing for (the call while nothing plays) is
// written as silence, so the two stay lined up. The clock is each packet's
// own capture time, so a busy PC that holds packets up only delays them.
//
// Everything happens on one thread of the recorder's own, which owns both
// encoders and both files; the methods below only hand it work. Each capture
// is read on a thread of its own, which keeps what it reads for that thread,
// so a recorder held up by a slow disk writes late rather than losing sound.
class MeetingRecorder {
 public:
  using EventHandler = std::function<void(const MeetingEvent&)>;
  // An empty string for success, else one of microphoneRefused,
  // noMicrophone, noSpace, busy or another code.
  using StartDone = std::function<void(const std::string& error)>;

  // Below this much free space a recording stops and keeps what it has,
  // leaving room to join its pieces.
  static constexpr int64_t kReserveBytes = 200ll * 1024 * 1024;

  // Seconds of other apps playing while the call's track hears nothing
  // before that is reported.
  static constexpr int kCallSilenceLimit = 10;

  // The rate both tracks are encoded at: Windows' AAC encoder takes only
  // 44.1 and 48 kHz.
  static constexpr int kSampleRate = 48000;

  // A track this far behind the clock, in samples, is caught up with
  // silence: 100 ms.
  static constexpr int64_t kLagLimit = kSampleRate / 10;

  // Whether this PC can hear other apps at all: process loopback.
  static bool HearsCalls();

  // |on_event| is called on the recorder's thread. |excluded_tree| is the
  // process whose tree the call's track leaves out, this one unless the
  // check on CI says otherwise.
  explicit MeetingRecorder(EventHandler on_event,
                           DWORD excluded_tree = ::GetCurrentProcessId());
  // Ends any recording with every piece closed, before returning.
  ~MeetingRecorder();

  MeetingRecorder(const MeetingRecorder&) = delete;
  MeetingRecorder& operator=(const MeetingRecorder&) = delete;

  void Start(const std::wstring& folder, StartDone done);
  // Off the record.
  void Pause(std::function<void()> done);
  void Resume(std::function<void()> done);
  void Stop(std::function<void()> done);

  // The PC is going to sleep: returns once both pieces are closed.
  void Sleep();
  void Wake();

  // Holds the recorder's thread for |ms|, as a busy PC can. Only the check on
  // CI uses it.
  void Hold(DWORD ms);

  // Runs |task| on the recorder's thread and waits for it.
  void RunSync(std::function<void()> task);

 private:
  class State;

  void Post(std::function<void()> task);
  void Loop();

  std::unique_ptr<State> state_;
  std::mutex mutex_;
  std::deque<std::function<void()>> tasks_;
  bool quitting_ = false;
  HANDLE wake_ = nullptr;
  // The suspend and resume notification, an HPOWERNOTIFY.
  void* power_ = nullptr;
  DWORD thread_id_ = 0;
  std::thread thread_;
};

// Free space on the volume holding |path|, from the file system each time.
int64_t FreeBytesAt(const std::wstring& path);

// Whether Windows says no to desktop apps using the microphone: Settings ›
// Privacy & security › Microphone, or a policy. Asks nothing.
bool MicrophoneRefusedByWindows();

#endif  // RUNNER_MEETING_RECORDER_H_
