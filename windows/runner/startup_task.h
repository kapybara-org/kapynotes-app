#ifndef RUNNER_STARTUP_TASK_H_
#define RUNNER_STARTUP_TASK_H_

#include <optional>

// "Open at login" for the Microsoft Store's copy, which runs from an MSIX
// package: Windows starts it at login through the startup task its manifest
// declares (packaging/windows/msix/AppxManifest.xml), not through a Run entry,
// which would point into WindowsApps at a folder named after one version.
namespace startup_task {

// The id the manifest gives the task. Change the two together.
inline constexpr wchar_t kTaskId[] = L"KapyNotesStartup";

// Whether this process was started from an MSIX package.
bool HasPackageIdentity();

// Whether Windows will start the app at login, or nothing when the package
// declares no startup task.
std::optional<bool> IsEnabled();

// Turns the task on or off. Null when it now matches, and otherwise what the
// person reads in Settings: a task someone turned off in Windows' Startup apps
// can't be turned back on from the app, and one an organization manages can't
// be changed at all.
const char* SetEnabled(bool enabled);

}  // namespace startup_task

#endif  // RUNNER_STARTUP_TASK_H_
