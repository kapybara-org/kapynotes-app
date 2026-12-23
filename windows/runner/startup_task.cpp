#include "startup_task.h"

#include <windows.h>
#include <appmodel.h>
#include <combaseapi.h>

#include <thread>

#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.h>

namespace startup_task {

namespace {

using winrt::Windows::ApplicationModel::StartupTask;
using winrt::Windows::ApplicationModel::StartupTaskState;

constexpr char kCouldNotChange[] =
    "Windows would not change the startup entry for Kapy Notes.";

// The task's calls are asynchronous, and C++/WinRT won't wait on one from
// the platform thread, which is single-threaded. Each runs on a thread of
// its own while the caller waits: they answer at once, since nothing here
// asks the person anything.
//
// The multithreaded apartment those threads join is kept for the life of the
// process. C++/WinRT caches the startup task's factory from the first call,
// and an apartment torn down after each call would leave the next one using
// a released factory.
template <typename Work>
void OffTheCallingThread(Work&& work) {
  static const bool apartment = [] {
    CO_MTA_USAGE_COOKIE cookie;
    return SUCCEEDED(::CoIncrementMTAUsage(&cookie));
  }();
  if (!apartment) {
    return;
  }
  std::thread([&work] { work(); }).join();
}

bool IsOn(StartupTaskState state) {
  return state == StartupTaskState::Enabled ||
         state == StartupTaskState::EnabledByPolicy;
}

}  // namespace

bool HasPackageIdentity() {
  UINT32 length = 0;
  return ::GetCurrentPackageFamilyName(&length, nullptr) ==
         ERROR_INSUFFICIENT_BUFFER;
}

std::optional<bool> IsEnabled() {
  std::optional<bool> enabled;
  OffTheCallingThread([&enabled] {
    try {
      enabled = IsOn(StartupTask::GetAsync(kTaskId).get().State());
    } catch (const winrt::hresult_error&) {
    }
  });
  return enabled;
}

const char* SetEnabled(bool enabled) {
  std::optional<StartupTaskState> state;
  OffTheCallingThread([&state, enabled] {
    try {
      StartupTask task = StartupTask::GetAsync(kTaskId).get();
      if (enabled) {
        state = task.RequestEnableAsync().get();
      } else {
        task.Disable();
        state = task.State();
      }
    } catch (const winrt::hresult_error&) {
    }
  });
  if (!state) {
    return kCouldNotChange;
  }
  if (IsOn(*state) == enabled) {
    return nullptr;
  }
  switch (*state) {
    case StartupTaskState::DisabledByUser:
      return "Kapy Notes is turned off in Startup apps in Windows Settings. "
             "Turn it on there.";
    case StartupTaskState::DisabledByPolicy:
      return "Your organization keeps Kapy Notes from opening at login, so "
             "it can't be turned on here.";
    case StartupTaskState::EnabledByPolicy:
      return "Your organization has Kapy Notes open at login, so it can't be "
             "turned off here.";
    default:
      return kCouldNotChange;
  }
}

}  // namespace startup_task
