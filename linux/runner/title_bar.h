#ifndef RUNNER_TITLE_BAR_H_
#define RUNNER_TITLE_BAR_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Backs the `kapynotes/window_material` channel on Linux, which carries two
// calls here:
//
//   setTitleBar {dark: bool}  -> null, the header bar's light or dark, which
//                                follows Kapy Notes' theme rather than the
//                                desktop's
//   setPaper {color: int}     -> null, the page's colour as 0xAARRGGBB, handed
//                                to |paper| for the window to paint until
//                                Flutter draws
//
// Only the GTK header bar the runner adds under GNOME is the app's to colour.
// Where the desktop draws the title bar, setTitleBar changes nothing.
// Transparency's setGlass is not implemented, so the Dart side keeps its
// opaque paint as before.
typedef struct _TitleBar TitleBar;

typedef void (*TitleBarPaperCallback)(const GdkRGBA* paper, gpointer user_data);

TitleBar* title_bar_new(FlBinaryMessenger* messenger,
                        gboolean header_bar,
                        TitleBarPaperCallback paper,
                        gpointer paper_data);

void title_bar_free(TitleBar* title_bar);

#endif  // RUNNER_TITLE_BAR_H_
