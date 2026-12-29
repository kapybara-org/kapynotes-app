// The Windows meeting recorder's check on a CI runner (KAP-1009), built by
// tool/ci/meeting_windows/run.ps1 with windows/runner/meeting_recorder.cpp
// and call_watcher.cpp, the app's own, and run once per mode. Each mode
// prints PASS and FAIL lines and exits non-zero on a failure.
//
//   hearing      the Windows build, and whether it hears other apps
//   watch        the call watcher sees another process take the microphone,
//                never this one, which holds it too, and a call app closed
//                mid-call
//   quiet        a quiet call, off the record and back: heard all through
//   callapp      the film's stand-in call holds the microphone for 8 s, alone
//                and while also playing to the speakers: its call lasts
//   watchlog     beside the film: the watcher's view and the microphone's
//                sessions each second
//   record       two tracks, each with its own tone; off the record; asleep;
//                then checks each piece
//   idle         nothing playing: the call's piece is silence, as long as the
//                room's
//   stall        the recorder's thread held up three times for 0.5 s: no
//                hole in either track, nothing added
//   device       the default speakers change twice mid-recording: new pieces,
//                each with both tracks the same length
//   refused      desktop apps may not use the microphone: start says so
//   kill         records, then dies; verify-kill reads what is left
//   quit         records, then ends normally; verify-quit reads it
//   disk         records onto a small disk and fills it
//
// The call's tone (1 kHz) is played by run.ps1, outside this process's tree,
// to the default speakers. The room's tone (3 kHz) is played into the
// microphone's cable by a child of this process, which the call's track
// leaves out, as it leaves out Kapy Notes' own sounds.

#include <algorithm>
#include <chrono>
#include <map>
#include <mutex>
#include <thread>

#include "../../../windows/runner/call_watcher.h"
#include "../../../windows/runner/meeting_recorder.h"
#include "common.h"

namespace {

int failures = 0;
void Expect(bool ok, const std::string& what) {
  Say((ok ? "PASS " : "FAIL ") + what);
  if (!ok) ++failures;
}

void Wait(double seconds) {
  std::this_thread::sleep_for(std::chrono::milliseconds((int)(seconds * 1000)));
}

std::wstring Env(const wchar_t* name, const wchar_t* otherwise) {
  wchar_t value[512];
  DWORD got = GetEnvironmentVariableW(name, value, 512);
  return got ? std::wstring(value, got) : std::wstring(otherwise);
}

std::wstring Here() {
  wchar_t path[MAX_PATH];
  GetModuleFileNameW(nullptr, path, MAX_PATH);
  std::wstring dir(path);
  return dir.substr(0, dir.find_last_of(L'\\'));
}

// A child of this process, so in its tree.
PROCESS_INFORMATION Spawn(const std::wstring& args) {
  std::wstring line = L"\"" + Here() + L"\\kapyaudio.exe\" " + args;
  STARTUPINFOW startup{sizeof(startup)};
  PROCESS_INFORMATION process{};
  CreateProcessW(nullptr, line.data(), nullptr, nullptr, FALSE, 0, nullptr,
                 nullptr, &startup, &process);
  Wait(1);
  return process;
}

void Kill(PROCESS_INFORMATION& process) {
  if (!process.hProcess) return;
  TerminateProcess(process.hProcess, 0);
  CloseHandle(process.hProcess);
  CloseHandle(process.hThread);
  process = {};
}

std::string Describe(const MeetingEvent& event) {
  switch (event.type) {
    case MeetingEvent::Type::kSegment:
      return "segment " + std::to_string(event.index) + " at " +
             std::to_string(event.at);
    case MeetingEvent::Type::kCallSoundLost:
      return "callSoundLost";
    case MeetingEvent::Type::kCallSilent:
      return std::string("callSilent ") + (event.silent ? "true" : "false");
    case MeetingEvent::Type::kLevel:
      return "level";
    case MeetingEvent::Type::kDiskFull:
      return "diskFull";
    case MeetingEvent::Type::kFailed:
      return "failed " + event.code;
  }
  return "?";
}

class Events {
 public:
  void Add(const MeetingEvent& event) {
    std::lock_guard<std::mutex> lock(mutex_);
    all_.push_back(event);
    if (event.type != MeetingEvent::Type::kLevel)
      Say("event " + Describe(event));
  }
  int Count(MeetingEvent::Type type) {
    std::lock_guard<std::mutex> lock(mutex_);
    return (int)std::count_if(all_.begin(), all_.end(),
                              [&](const auto& e) { return e.type == type; });
  }

 private:
  std::mutex mutex_;
  std::vector<MeetingEvent> all_;
};

std::wstring folder;
Events events;

std::string StartNow(MeetingRecorder& recorder) {
  HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  std::string failure;
  const auto began = std::chrono::steady_clock::now();
  recorder.Start(folder, [&](const std::string& error) {
    failure = error;
    SetEvent(done);
  });
  WaitForSingleObject(done, 30000);
  CloseHandle(done);
  const double took =
      std::chrono::duration<double>(std::chrono::steady_clock::now() - began)
          .count();
  Say("start took " + std::to_string(took) + " s" +
      (failure.empty() ? "" : ", error " + failure));
  return failure;
}

void Call(MeetingRecorder& recorder,
          void (MeetingRecorder::*method)(std::function<void()>)) {
  HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  (recorder.*method)([done] { SetEvent(done); });
  WaitForSingleObject(done, 30000);
  CloseHandle(done);
}

std::wstring Piece(const wchar_t* track, int index) {
  wchar_t name[32];
  swprintf(name, 32, L"\\%s-%03d.aac", track, index);
  return folder + name;
}

bool Exists(const std::wstring& path) {
  return GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

int PieceCount(const wchar_t* track) {
  int count = 0;
  while (Exists(Piece(track, count + 1))) ++count;
  return count;
}

double Seconds(const Heard& heard) {
  return heard.rate > 0 ? heard.samples.size() / heard.rate : 0;
}

// Each piece: the call's tone on the call's track and not the room's, and
// the other way round; both tracks the same length.
double CheckPieces(double call_hz, double room_hz, bool call_quiet) {
  // With one cable the call plays into the microphone as well, as on a PC
  // without headphones: only the call's track must keep the other out.
  const bool call_in_room =
      Env(L"KAPY_SPEAKERS", L"") == Env(L"KAPY_ROOM_OUT", L"");
  double total = 0;
  const int pieces = PieceCount(L"room");
  Expect(pieces == PieceCount(L"call"),
         "as many call pieces as room pieces (" + std::to_string(pieces) + ")");
  for (int i = 1; i <= pieces; ++i) {
    const Heard call = Decode(Piece(L"call", i));
    const Heard room = Decode(Piece(L"room", i));
    const double length = Seconds(room);
    total += length;
    const std::string n = "piece " + std::to_string(i);
    char line[256];
    snprintf(line, sizeof(line),
             "%s: call %.3f s, room %.3f s; call %g Hz %.2e, %g Hz %.2e; "
             "room %g Hz %.2e, %g Hz %.2e",
             n.c_str(), Seconds(call), length, call_hz,
             Loudness(call, call_hz, 0.3, Seconds(call) - 0.3), room_hz,
             Loudness(call, room_hz, 0.3, Seconds(call) - 0.3), room_hz,
             Loudness(room, room_hz, 0.3, length - 0.3), call_hz,
             Loudness(room, call_hz, 0.3, length - 0.3));
    Say(line);
    Expect(std::abs(Seconds(call) - length) <= 2048.0 / 48000 + 0.001,
           n + ": both tracks the same length");
    const double room_own = Loudness(room, room_hz, 0.3, length - 0.3);
    const double room_other = Loudness(room, call_hz, 0.3, length - 0.3);
    if (call_in_room) {
      Expect(room_own > 1e-3, n + ": the room hears its own tone");
    } else {
      Expect(room_own > 1e-3 && room_own > 20 * room_other,
             n + ": the room hears its own tone, not the call's");
    }
    // Each piece hears from close to its start, after a resume as at first.
    const double room_from = Leading(room, room_hz);
    snprintf(line, sizeof(line), "%s: room hears from %.2f s", n.c_str(),
             room_from);
    Say(line);
    Expect(room_from < 0.6, n + ": the room is heard from the start");
    if (!call_quiet) {
      const double call_from = Leading(call, call_hz);
      snprintf(line, sizeof(line), "%s: call hears from %.2f s", n.c_str(),
               call_from);
      Say(line);
      Expect(call_from < 0.6, n + ": the call is heard from the start");
    }
    const double call_own = Loudness(call, call_hz, 0.3, Seconds(call) - 0.3);
    const double call_other = Loudness(call, room_hz, 0.3, Seconds(call) - 0.3);
    if (call_quiet) {
      Expect(call_own < 1e-4 && call_other < 1e-4, n + ": the call is silence");
    } else {
      Expect(call_own > 1e-3 && call_own > 20 * call_other,
             n + ": the call hears its own tone, not the room's");
    }
  }
  return total;
}

int64_t Filler(const std::wstring& dir, int64_t leave) {
  const int64_t free = FreeBytesAt(dir);
  const int64_t size = free - leave;
  if (size <= 0) return 0;
  HANDLE file = CreateFileW((dir + L"\\..\\filler.bin").c_str(), GENERIC_WRITE,
                            0, nullptr, CREATE_ALWAYS, 0, nullptr);
  LARGE_INTEGER at;
  at.QuadPart = size;
  SetFilePointerEx(file, at, nullptr, FILE_BEGIN);
  SetEndOfFile(file);
  CloseHandle(file);
  return size;
}

const char* ChangeName(CallWatcher::Change change) {
  switch (change) {
    case CallWatcher::Change::kStarted:
      return "started";
    case CallWatcher::Change::kEnded:
      return "ended";
    case CallWatcher::Change::kPlaying:
      return "playing";
    case CallWatcher::Change::kStoppedPlaying:
      return "stopped playing";
  }
  return "";
}

void CheckWatch() {
  std::mutex mutex;
  std::vector<std::pair<CallWatcher::Change, MicUser>> seen;
  const auto began = std::chrono::steady_clock::now();
  double noticed = -1;
  // This process holds the microphone too, the whole time.
  ComPtr<IMMDevice> mic = DeviceNamed(L"default", true);
  ComPtr<IAudioClient> client;
  if (mic) {
    mic->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                  reinterpret_cast<void**>(client.GetAddressOf()));
    WAVEFORMATEX* mix = nullptr;
    client->GetMixFormat(&mix);
    client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 2000000, 0, mix, nullptr);
    client->Start();
  }
  Say("own pid " + std::to_string(GetCurrentProcessId()));
  PROCESS_INFORMATION call{};
  {
    CallWatcher watcher([&](CallWatcher::Change change, const MicUser& user) {
      std::lock_guard<std::mutex> lock(mutex);
      const double at = std::chrono::duration<double>(
                            std::chrono::steady_clock::now() - began)
                            .count();
      Say(std::string("mic user ") + ChangeName(change) + " pid " +
          std::to_string(user.pid) + " " + user.bundle_id + " \"" + user.name +
          "\" at " + std::to_string(at));
      if (change == CallWatcher::Change::kStarted && noticed < 0 &&
          user.bundle_id == "kapyaudio.exe") {
        noticed = at;
      }
      seen.push_back({change, user});
    });
    Wait(3);
    const auto spawned = std::chrono::steady_clock::now();
    call = Spawn(L"hold 5");
    WaitForSingleObject(call.hProcess, 15000);
    Wait(3);
    // A call app that's closed while it holds the microphone.
    PROCESS_INFORMATION closed = Spawn(L"hold 60");
    Wait(3);
    TerminateProcess(closed.hProcess, 1);
    Say("closed the second stand-in");
    Wait(4);
    std::lock_guard<std::mutex> lock(mutex);
    bool started = false, ended = false, own = false, closed_ended = false;
    for (const auto& [change, user] : seen) {
      if (user.pid == call.dwProcessId) {
        if (change == CallWatcher::Change::kStarted) started = true;
        if (change == CallWatcher::Change::kEnded) ended = true;
      }
      if (user.pid == closed.dwProcessId &&
          change == CallWatcher::Change::kEnded) {
        closed_ended = true;
      }
      if (user.pid == GetCurrentProcessId() &&
          (change == CallWatcher::Change::kStarted ||
           change == CallWatcher::Change::kEnded)) {
        own = true;
      }
    }
    Expect(closed_ended, "a call app closed mid-call ended its call");
    CloseHandle(closed.hProcess);
    CloseHandle(closed.hThread);
    const double delay =
        noticed - std::chrono::duration<double>(spawned - began).count();
    Say("noticed " + std::to_string(delay) + " s after the stand-in started");
    Expect(started, "the stand-in call's start was seen");
    Expect(ended, "the stand-in call's end was seen");
    Expect(!own, "this process's own microphone never counted");
  }
  if (client) client->Stop();
  Say(std::string("others playing now: ") +
      (OtherAppsPlaying(GetCurrentProcessId()) ? "yes" : "no"));
  CloseHandle(call.hProcess);
  CloseHandle(call.hThread);
}

// How long Windows keeps a stand-in call's microphone session active while
// it holds the microphone for 8 s: alone, and while it also plays to the
// speakers (the cable the microphone hears), as a real call app does both.
void CheckCallApp() {
  struct Variant {
    const char* name;
    std::wstring line;
    const wchar_t* window;
    std::string bundle;
  };
  const std::wstring call = L"\"" + Here() + L"\\Call.exe\" 8 none ";
  const Variant variants[] = {
      {"stand-in call", call + L"call 0", L"1", "call.exe"},
      {"stand-in call, no window", call + L"call 0", L"0", "call.exe"},
      {"stand-in call, playing too", call + L"call+speakers 0", L"1",
       "call.exe"},
      {"kapyaudio hold", L"\"" + Here() + L"\\kapyaudio.exe\" hold 8", L"1",
       "kapyaudio.exe"},
  };
  for (const Variant& variant : variants) {
    std::mutex mutex;
    double started = -1, ended = -1, played = -1;
    const auto began = std::chrono::steady_clock::now();
    PROCESS_INFORMATION app{};
    SetEnvironmentVariableW(L"KAPY_CALL_WINDOW", variant.window);
    {
      CallWatcher watcher([&](CallWatcher::Change change, const MicUser& user) {
        std::lock_guard<std::mutex> lock(mutex);
        if (user.bundle_id != variant.bundle) return;
        const double at = std::chrono::duration<double>(
                              std::chrono::steady_clock::now() - began)
                              .count();
        if (change == CallWatcher::Change::kStarted) started = at;
        if (change == CallWatcher::Change::kEnded) ended = at;
        if (change == CallWatcher::Change::kPlaying && played < 0) played = at;
      });
      std::wstring line = variant.line;
      STARTUPINFOW startup{sizeof(startup)};
      CreateProcessW(nullptr, line.data(), nullptr, nullptr, FALSE, 0, nullptr,
                     nullptr, &startup, &app);
      WaitForSingleObject(app.hProcess, 15000);
      Wait(2);
    }
    std::lock_guard<std::mutex> lock(mutex);
    char text[160];
    snprintf(text, sizeof(text),
             "%s: started at %.1f s, ended at %.1f s, played at %.1f s",
             variant.name, started, ended, played);
    Say(text);
    Expect(
        started >= 0 && ended - started > 6,
        std::string(variant.name) + ": the call lasted while it held the mic");
    if (variant.line.find(L"speakers") != std::wstring::npos) {
      Expect(played >= 0,
             std::string(variant.name) + ": it was seen playing as well");
    }
    CloseHandle(app.hProcess);
    CloseHandle(app.hThread);
  }
  SetEnvironmentVariableW(L"KAPY_CALL_WINDOW", nullptr);
}

// A quiet call (run.ps1 plays its tone at a tenth of the usual level), off
// the record for 11 s and back: the call's track hears the quiet tone all
// through both pieces, as the film's quiet hum must be.
void CheckQuiet() {
  {
    MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
    Expect(StartNow(recorder).empty(), "the recording started");
    Wait(4);
    Call(recorder, &MeetingRecorder::Pause);
    Say("off the record");
    Wait(11);
    Call(recorder, &MeetingRecorder::Resume);
    Wait(6);
    Call(recorder, &MeetingRecorder::Stop);
  }
  const int pieces = PieceCount(L"call");
  Expect(pieces == 2, "two pieces (" + std::to_string(pieces) + ")");
  for (int i = 1; i <= pieces; ++i) {
    const Heard call = Decode(Piece(L"call", i));
    const double length = Seconds(call);
    std::string levels;
    int quiet = 0, windows = 0;
    for (double at = 0.6; at + 0.25 <= length; at += 0.25) {
      const double level = Loudness(call, 1000, at, at + 0.25);
      char one[16];
      snprintf(one, sizeof(one), " %.3f", level);
      levels += one;
      ++windows;
      if (level < 0.005) ++quiet;
    }
    const std::string n = "piece " + std::to_string(i);
    Say(n + ": the quiet tone, each 0.25 s:" + levels);
    Expect(windows > 0 && quiet == 0,
           n + ": the quiet call is heard all through (" +
               std::to_string(quiet) + " of " + std::to_string(windows) +
               " moments missing)");
  }
}

void CheckRecord(bool idle) {
  PROCESS_INFORMATION room = Spawn(
      L"tone 3000 120 \"" + Env(L"KAPY_ROOM_OUT", L"CABLE Input") + L"\" 0.4");
  {
    MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
    Expect(StartNow(recorder).empty(), "the recording started");
    if (idle) {
      // What recording costs, with nothing else in this process.
      const auto used = [] {
        FILETIME created, exited, kernel, user;
        GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user);
        const auto value = [](FILETIME t) {
          return (((uint64_t)t.dwHighDateTime) << 32) | t.dwLowDateTime;
        };
        return (value(kernel) + value(user)) / 1e7;
      };
      PROCESS_MEMORY_COUNTERS memory{sizeof(memory)};
      const double before = used();
      Wait(6);
      const double seconds = used() - before;
      GetProcessMemoryInfo(GetCurrentProcess(), &memory, sizeof(memory));
      char line[128];
      snprintf(line, sizeof(line),
               "recording used %.1f%% of one core, %.0f MB in memory",
               seconds / 6 * 100, memory.WorkingSetSize / 1048576.0);
      Say(line);
    } else {
      Wait(4);
      Call(recorder, &MeetingRecorder::Pause);
      Say("off the record");
      Wait(11);
      Call(recorder, &MeetingRecorder::Resume);
      Wait(4);
      recorder.Sleep();
      Say("asleep");
      Wait(2);
      recorder.Wake();
      Wait(4);
    }
    Call(recorder, &MeetingRecorder::Stop);
  }
  Kill(room);
  const int segments = events.Count(MeetingEvent::Type::kSegment);
  Expect(segments == (idle ? 1 : 3),
         "pieces began: " + std::to_string(segments));
  Expect(events.Count(MeetingEvent::Type::kCallSoundLost) == 0,
         "the call's sound was never lost");
  const double total = CheckPieces(1000, 3000, idle);
  if (!idle) {
    // run.ps1 plays 2 kHz from another process: the call's track is all
    // the computer plays but Kapy Notes' own sound, as on a Mac.
    const Heard call = Decode(Piece(L"call", 1));
    const double other = Loudness(call, 2000, 0.3, Seconds(call) - 0.3);
    char line[128];
    snprintf(line, sizeof(line), "call track, 2 kHz from another app: %.2e",
             other);
    Say(line);
    Expect(other > 1e-3, "the call's track hears other apps too, as on a Mac");
  }
  const double expected = idle ? 6 : 12;
  Say("recorded " + std::to_string(total) + " s");
  Expect(std::abs(total - expected) < 1.5,
         "about " + std::to_string((int)expected) +
             " s recorded, nothing while off the record or asleep");
}

void CheckStall() {
  PROCESS_INFORMATION room = Spawn(
      L"tone 3000 60 \"" + Env(L"KAPY_ROOM_OUT", L"CABLE Input") + L"\" 0.4");
  {
    MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
    Expect(StartNow(recorder).empty(), "the recording started");
    for (int i = 0; i < 3; ++i) {
      Wait(1.5);
      recorder.Hold(500);
    }
    Wait(2);
    Call(recorder, &MeetingRecorder::Stop);
  }
  Kill(room);
  for (auto [track, hz] :
       {std::pair{L"call", 1000.0}, std::pair{L"room", 3000.0}}) {
    const Heard heard = Decode(Piece(track, 1));
    const double length = Seconds(heard);
    double longest = 0, hole = 0;
    for (double at = 0.3; at + 0.05 < length - 0.3; at += 0.05) {
      if (Loudness(heard, hz, at, at + 0.05) < 1e-3) {
        hole += 0.05;
        longest = std::max(longest, hole);
      } else {
        hole = 0;
      }
    }
    Say(Narrow(track) + ": " + std::to_string(length) + " s, longest hole " +
        std::to_string(longest * 1000) + " ms");
    Expect(longest <= 0.05,
           Narrow(track) + ": no hole while the thread was held");
    Expect(std::abs(length - 6.5) < 0.7, Narrow(track) + ": nothing added");
  }
}

void CheckDevice() {
  PROCESS_INFORMATION room = Spawn(
      L"tone 3000 60 \"" + Env(L"KAPY_ROOM_OUT", L"CABLE Input") + L"\" 0.4");
  {
    MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
    Expect(StartNow(recorder).empty(), "the recording started");
    Wait(3);
    Say(SetDefault(Env(L"KAPY_ALT_SPEAKERS", L"CABLE Input"), false)
            ? "speakers changed"
            : "speakers not changed");
    Wait(3);
    Say(SetDefault(Env(L"KAPY_SPEAKERS", L"CABLE-B Input"), false)
            ? "speakers changed back"
            : "speakers not changed back");
    Wait(3);
    Call(recorder, &MeetingRecorder::Stop);
  }
  Kill(room);
  const int segments = events.Count(MeetingEvent::Type::kSegment);
  Expect(segments >= 2, "a new piece after the speakers changed (" +
                            std::to_string(segments) + " pieces)");
  Expect(events.Count(MeetingEvent::Type::kFailed) == 0,
         "the recording went on");
  const int pieces = PieceCount(L"room");
  for (int i = 1; i <= pieces; ++i) {
    const double call = Seconds(Decode(Piece(L"call", i)));
    const double room_length = Seconds(Decode(Piece(L"room", i)));
    Expect(std::abs(call - room_length) <= 2048.0 / 48000 + 0.001,
           "piece " + std::to_string(i) + ": both tracks the same length (" +
               std::to_string(call) + ", " + std::to_string(room_length) + ")");
  }
}

void CheckRefused() {
  MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
  Expect(MicrophoneRefusedByWindows(),
         "Windows says the microphone is refused");
  Expect(StartNow(recorder) == "microphoneRefused",
         "start said microphoneRefused");
  Expect(PieceCount(L"room") == 0 && PieceCount(L"call") == 0,
         "nothing written");
}

void CheckKillOrQuit(bool kill) {
  PROCESS_INFORMATION room = Spawn(
      L"tone 3000 30 \"" + Env(L"KAPY_ROOM_OUT", L"CABLE Input") + L"\" 0.4");
  auto* recorder =
      new MeetingRecorder([](const MeetingEvent& e) { events.Add(e); });
  Expect(StartNow(*recorder).empty(), "the recording started");
  Wait(5);
  Kill(room);
  if (kill) {
    Say("killed");
    TerminateProcess(GetCurrentProcess(), 9);
  }
  delete recorder;
  Say("quit");
}

void VerifyKillOrQuit(bool kill) {
  for (const wchar_t* track : {L"call", L"room"}) {
    const auto [frames, whole] = Frames(Piece(track, 1));
    const double seconds = frames * 1024.0 / 48000;
    Say(Narrow(track) + ": " + std::to_string(frames) + " frames, " +
        std::to_string(seconds) + " s, last frame " +
        (whole ? "whole" : "cut"));
    Expect(seconds > 4, Narrow(track) + ": the sound before the end is there");
    if (!kill) Expect(whole, Narrow(track) + ": closed whole");
  }
  if (!kill) {
    const auto [call, a] = Frames(Piece(L"call", 1));
    const auto [room, b] = Frames(Piece(L"room", 1));
    Expect(std::abs(call - room) <= 2, "both tracks the same length");
  }
}

void CheckDisk() {
  PROCESS_INFORMATION room = Spawn(
      L"tone 3000 30 \"" + Env(L"KAPY_ROOM_OUT", L"CABLE Input") + L"\" 0.4");
  {
    MeetingRecorder recorder([](const MeetingEvent& e) { events.Add(e); });
    Expect(StartNow(recorder).empty(), "the recording started");
    Wait(2);
    const int64_t filled = Filler(folder, 190ll * 1024 * 1024);
    Say("filled " + std::to_string(filled / 1048576) + " MB, " +
        std::to_string(FreeBytesAt(folder) / 1048576) + " MB free");
    for (int i = 0; i < 50 && events.Count(MeetingEvent::Type::kDiskFull) == 0;
         ++i) {
      Wait(0.1);
    }
    Expect(events.Count(MeetingEvent::Type::kDiskFull) == 1,
           "the recording stopped on the full disk");
    Call(recorder, &MeetingRecorder::Stop);
  }
  Kill(room);
  const auto [frames, whole] = Frames(Piece(L"room", 1));
  Say("room: " + std::to_string(frames) + " frames, last " +
      (whole ? "whole" : "cut"));
  Expect(whole && frames > 50, "the room's piece is whole");
}

}  // namespace

uint64_t UnixMs() {
  FILETIME now;
  GetSystemTimePreciseAsFileTime(&now);
  return ((((uint64_t)now.dwHighDateTime) << 32) | now.dwLowDateTime) / 10000 -
         11644473600000ull;
}

int wmain(int argc, wchar_t** argv) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  MFStartup(MF_VERSION);
  const std::wstring mode = argc > 1 ? argv[1] : L"record";
  std::wstring base = mode.rfind(L"verify-", 0) == 0 ? mode.substr(7) : mode;
  folder = argc > 2 ? argv[2]
                    : Env(L"RUNNER_TEMP", L"C:\\Temp") + L"\\check-" + base;
  if (mode.rfind(L"verify-", 0) != 0) {
    CreateDirectoryW(folder.c_str(), nullptr);
  }
  Say("== " + Narrow(mode) + " into " + Narrow(folder));
  if (mode == L"hearing") {
    Say(std::string("hears calls: ") +
        (MeetingRecorder::HearsCalls() ? "yes" : "no"));
    Expect(MeetingRecorder::HearsCalls(), "this Windows hears other apps");
  } else if (mode == L"watch") {
    CheckWatch();
  } else if (mode == L"quiet") {
    CheckQuiet();
  } else if (mode == L"callapp") {
    CheckCallApp();
  } else if (mode == L"watchlog") {
    // Beside the film: what the watcher sees, for as long as the film runs.
    CallWatcher watcher([](CallWatcher::Change change, const MicUser& user) {
      Say(std::string(ChangeName(change)) + " pid " + std::to_string(user.pid) +
          " " + user.bundle_id + " at unix ms " + std::to_string(UnixMs()));
    });
    // And each second, every session on the default microphone, as Windows
    // reports it.
    const int seconds = _wtoi(Env(L"KAPY_WATCH_SECONDS", L"80").c_str());
    ComPtr<IMMDevice> mic = DeviceNamed(L"default", true);
    ComPtr<IAudioSessionManager2> manager;
    if (mic) {
      mic->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                    reinterpret_cast<void**>(manager.GetAddressOf()));
    }
    for (int i = 0; i < seconds; ++i) {
      std::string line = "sessions at " + std::to_string(UnixMs()) + ":";
      ComPtr<IAudioSessionEnumerator> sessions;
      if (manager && SUCCEEDED(manager->GetSessionEnumerator(&sessions))) {
        int count = 0;
        sessions->GetCount(&count);
        for (int j = 0; j < count; ++j) {
          ComPtr<IAudioSessionControl> control;
          ComPtr<IAudioSessionControl2> session;
          if (FAILED(sessions->GetSession(j, &control)) ||
              FAILED(control.As(&session))) {
            continue;
          }
          AudioSessionState state = AudioSessionStateInactive;
          session->GetState(&state);
          DWORD pid = 0;
          session->GetProcessId(&pid);
          line += " " + std::to_string(pid) + "=" +
                  (state == AudioSessionStateActive     ? "active"
                   : state == AudioSessionStateInactive ? "inactive"
                                                        : "expired");
        }
      }
      Say(line);
      Wait(1);
    }
  } else if (mode == L"record") {
    CheckRecord(false);
  } else if (mode == L"idle") {
    CheckRecord(true);
  } else if (mode == L"stall") {
    CheckStall();
  } else if (mode == L"device") {
    CheckDevice();
  } else if (mode == L"refused") {
    CheckRefused();
  } else if (mode == L"kill" || mode == L"quit") {
    CheckKillOrQuit(mode == L"kill");
  } else if (mode == L"verify-kill" || mode == L"verify-quit") {
    VerifyKillOrQuit(mode == L"verify-kill");
  } else if (mode == L"disk") {
    CheckDisk();
  } else {
    Say("unknown mode");
    return 2;
  }
  Say("== " + std::to_string(failures) + " failed");
  return failures == 0 ? 0 : 1;
}
