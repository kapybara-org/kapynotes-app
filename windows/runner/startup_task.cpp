#include "startup_task.h"

#include <windows.h>
#include <appmodel.h>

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
template <typename Work>
void OffTheCallingThread(Work&& work) {
  std::thread([&work] {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    work();
    winrt::uninit_apartment();
  }).join();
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
             "Turn it on there first.";
    case StartupTaskState::DisabledByPolicy:
      return "Your organization keeps Kapy Notes from opening at login.";
    case StartupTaskState::EnabledByPolicy:
      return "Your organization opens Kapy Notes at login.";
    default:
      return kCouldNotChange;
  }
}

}  // namespace startup_task
