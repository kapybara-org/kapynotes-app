#include <glib.h>
#include <stdio.h>
#include <unistd.h>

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

// The app has saved before the main loop stops, but the engine's raster thread
// can still be drawing a frame then. exit() would run the GL driver's own
// teardown under it and crash the process on its way out, so the process ends
// here without the exit-time handlers.
int main(int argc, char** argv) {
  prepend_bundled_helpers_to_path();
  int status;
  {
    g_autoptr(MyApplication) app = my_application_new();
    status = g_application_run(G_APPLICATION(app), argc, argv);
  }
  fflush(nullptr);
  _exit(status);
}
