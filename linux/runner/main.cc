#include <glib.h>
#include <stdio.h>
#include <unistd.h>

#include "crash_handler.h"
#include "my_application.h"

// The helper the packages ship beside the binary, in libexec/: the ffmpeg
// that voice notes record, play back and decode for transcription with.
// Found by name on PATH, so the bundle's own copy goes first and every package
// behaves the same whatever the system has installed. A build run from the
// source tree has no libexec/ and uses the system's.
static void prepend_bundled_helpers_to_path() {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return;
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* helpers = g_build_filename(directory, "libexec", nullptr);
  if (!g_file_test(helpers, G_FILE_TEST_IS_DIR)) return;
  const gchar* path = g_getenv("PATH");
  g_autofree gchar* value = path != nullptr && path[0] != '\0'
                                ? g_strconcat(helpers, ":", path, nullptr)
                                : g_strdup(helpers);
  g_setenv("PATH", value, TRUE);
}

// A copy that can't take the app's name on the session bus, nor reach the
// copy holding it, runs on its own rather than quitting without a word. The
// snap meets this when the .deb, the tarball or the AppImage is open: its
// confinement keeps it from handing its command line over. Opened on the
// same notes, it then shows that Kapy Notes is already open
// (lib/core/one_copy.dart); on notes of its own, it opens them.
static void register_or_run_alone(GApplication* app) {
  g_autoptr(GError) error = nullptr;
  if (g_application_register(app, nullptr, &error)) return;
  g_warning("Not the one copy on the session bus: %s", error->message);
  g_application_set_flags(
      app, static_cast<GApplicationFlags>(g_application_get_flags(app) |
                                          G_APPLICATION_NON_UNIQUE));
}

// The app has saved before the main loop stops, but the engine's raster thread
// can still be drawing a frame then. exit() would run the GL driver's own
// teardown under it and crash the process on its way out, so the process ends
// here without the exit-time handlers.
int main(int argc, char** argv) {
  prepend_bundled_helpers_to_path();
  install_crash_handler();
  int status;
  {
    g_autoptr(MyApplication) app = my_application_new();
    register_or_run_alone(G_APPLICATION(app));
    status = g_application_run(G_APPLICATION(app), argc, argv);
  }
  fflush(nullptr);
  _exit(status);
}
