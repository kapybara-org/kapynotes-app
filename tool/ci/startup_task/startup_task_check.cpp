// The app's own startup-task code (windows/runner/startup_task.cpp), run
// from inside the MSIX package by tool/ci/windows_msix_check.ps1, which adds
// this exe to a test copy of the package as a second application. A process
// outside a package has no startup task to ask about.
//
//   startup_task_check.exe <on|off|state> <result file>
//
// Writes one line: whether it ran with package identity, the task's state
// before, what turning it on or off answered, and its state after.

#include <cstdio>
#include <optional>
#include <string>

#include "startup_task.h"

namespace {

const char* Describe(const std::optional<bool>& enabled) {
  if (!enabled) return "none";
  return *enabled ? "on" : "off";
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc != 3) return 2;
  const std::wstring action = argv[1];

  const bool identity = startup_task::HasPackageIdentity();
  const std::optional<bool> before = startup_task::IsEnabled();
  const char* answer = "";
  if (action == L"on" || action == L"off") {
    const char* problem = startup_task::SetEnabled(action == L"on");
    answer = problem == nullptr ? "ok" : problem;
  }
  const std::optional<bool> after = startup_task::IsEnabled();

  FILE* out = nullptr;
  if (_wfopen_s(&out, argv[2], L"w") != 0 || out == nullptr) return 3;
  std::fprintf(out, "identity=%d before=%s answer=%s after=%s\n",
               identity ? 1 : 0, Describe(before), answer, Describe(after));
  std::fclose(out);
  return 0;
}
