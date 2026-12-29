#ifndef RUNNER_CALL_WATCHER_H_
#define RUNNER_CALL_WATCHER_H_

#include <windows.h>

#include <functional>
#include <map>
#include <set>
#include <string>
#include <thread>

// An app using a microphone or playing sound, other than Kapy Notes.
struct MicUser {
  DWORD pid = 0;
  // The exe's file name in lower case, zoom.exe: what Windows apps are known
  // by here, as a Mac app is by its bundle id. Empty when the process can't
  // be read.
  std::string bundle_id;
  // What the exe calls itself (its file description), else its file name.
  std::string name;
};

// What tells calls from other uses of a microphone: which apps start and
// stop using one, and which start and stop playing sound, Kapy Notes never
// among them. Which of them are calls is the app's to judge.
//
// Each active microphone's and speaker's audio sessions are listed with
// IAudioSessionManager2, which names the process holding each and whether it
// is capturing, or playing, now: a session plays while its stream runs, so
// a call with nobody speaking yet plays too. That asks the person for nothing. The registry's consent
// store, which many tools read instead, stopped being written on Windows 11
// 26200, so it isn't used. A call in a browser is held by the browser's audio
// process, which is the browser's own exe. A call in an app built on WebView2,
// the new Teams among them, is held by a WebView2 process: it is told as the
// app's.
//
// Sessions are read again every second, and at once when Windows says a new
// one was made.
class CallWatcher {
 public:
  enum class Change { kStarted, kEnded, kPlaying, kStoppedPlaying };
  // On the watcher's own thread.
  using Handler = std::function<void(Change, const MicUser&)>;

  // |also_ignored| leaves out more processes than Kapy Notes itself. Only the
  // check on CI uses it.
  explicit CallWatcher(Handler on_change, std::set<DWORD> also_ignored = {});
  // Stops watching, reporting nothing more, not even calls that were going.
  ~CallWatcher();

  CallWatcher(const CallWatcher&) = delete;
  CallWatcher& operator=(const CallWatcher&) = delete;

 private:
  void Loop();

  Handler on_change_;
  std::set<DWORD> ignored_;
  HANDLE stop_ = nullptr;
  HANDLE rescan_ = nullptr;
  std::thread thread_;
};

// Whether any process but |excluded| and Windows' own sounds is playing to
// any speaker now.
bool OtherAppsPlaying(DWORD excluded);

// Where the exe an app was seen with lives, else where Windows' App Paths say
// it does: for its icon. Empty when unknown.
std::wstring ExePathFor(const std::string& bundle_id);

#endif  // RUNNER_CALL_WATCHER_H_
