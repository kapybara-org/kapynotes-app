#include "meeting_control_panel.h"

#include <dlfcn.h>
#include <math.h>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

// How far the control sits from the screen's top edge, and from the corner.
static constexpr int kEdgeGap = 8;
static constexpr int kCornerGap = 10;

// gtk-layer-shell's calls, by its header's enums: GTK_LAYER_SHELL_LAYER_OVERLAY
// is 3, the edges LEFT 0, RIGHT 1, TOP 2, BOTTOM 3, and keyboard mode NONE 0.
struct LayerShell {
  gboolean (*is_supported)();
  void (*init_for_window)(GtkWindow*);
  gboolean (*is_layer_window)(GtkWindow*);
  void (*set_layer)(GtkWindow*, int);
  void (*set_anchor)(GtkWindow*, int, gboolean);
  void (*set_margin)(GtkWindow*, int, int);
  void (*set_keyboard_mode)(GtkWindow*, int);
  void (*set_namespace)(GtkWindow*, const char*);
};
static constexpr int kOverlay = 3;
static constexpr int kRight = 1;
static constexpr int kTop = 2;

struct _MeetingControlPanel {
  FlMethodChannel* channel;
  FlBinaryMessenger* messenger;
  FlEngine* engine;
  GtkWindow* main_window;
  // The control is up while the app's window is hidden, and Flutter was told
  // the app can be seen.
  gboolean seen_for_main;
  GtkWindow* window;
  FlView* view;
  gboolean layered;
  gboolean hovering;
  guint keep_above;
  int width;
  int height;
  gboolean corner;
};

static gboolean is_x11() {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gdk_display_get_default());
#else
  return FALSE;
#endif
}

static gboolean is_wayland() {
#ifdef GDK_WINDOWING_WAYLAND
  return GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default());
#else
  return FALSE;
#endif
}

// Loaded once, and only on Wayland. Null without the library, or with one
// too old to say whether the compositor has layer shell.
static const LayerShell* layer_shell() {
  static LayerShell shell;
  static gboolean tried = FALSE;
  static gboolean loaded = FALSE;
  if (tried) return loaded ? &shell : nullptr;
  tried = TRUE;
  void* library = dlopen("libgtk-layer-shell.so.0", RTLD_NOW | RTLD_LOCAL);
  if (library == nullptr) return nullptr;
#define FIND(field, symbol)                                         \
  shell.field = reinterpret_cast<decltype(shell.field)>(           \
      dlsym(library, symbol));                                      \
  if (shell.field == nullptr) return nullptr;
  FIND(is_supported, "gtk_layer_is_supported")
  FIND(init_for_window, "gtk_layer_init_for_window")
  FIND(is_layer_window, "gtk_layer_is_layer_window")
  FIND(set_layer, "gtk_layer_set_layer")
  FIND(set_anchor, "gtk_layer_set_anchor")
  FIND(set_margin, "gtk_layer_set_margin")
  FIND(set_keyboard_mode, "gtk_layer_set_keyboard_mode")
  FIND(set_namespace, "gtk_layer_set_namespace")
#undef FIND
  loaded = TRUE;
  return &shell;
}

static gboolean supported() {
  if (is_x11()) return TRUE;
  if (!is_wayland()) return FALSE;
  const LayerShell* shell = layer_shell();
  return shell != nullptr && shell->is_supported();
}

static double number(FlValue* arguments, const char* key, double otherwise) {
  if (arguments == nullptr || fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP)
    return otherwise;
  FlValue* value = fl_value_lookup_string(arguments, key);
  if (value == nullptr) return otherwise;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_FLOAT:
      return fl_value_get_float(value);
    case FL_VALUE_TYPE_INT:
      return static_cast<double>(fl_value_get_int(value));
    default:
      return otherwise;
  }
}

static gboolean in_corner(FlValue* arguments) {
  if (arguments == nullptr || fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP)
    return FALSE;
  FlValue* value = fl_value_lookup_string(arguments, "place");
  return value != nullptr &&
         fl_value_get_type(value) == FL_VALUE_TYPE_STRING &&
         g_strcmp0(fl_value_get_string(value), "corner") == 0;
}

static void hover(MeetingControlPanel* self, gboolean over) {
  if (self->hovering == over) return;
  self->hovering = over;
  g_autoptr(FlValue) value = fl_value_new_bool(over);
  fl_method_channel_invoke_method(self->channel, "hover", value, nullptr,
                                  nullptr, nullptr);
}

static gboolean crossing_cb(GtkWidget* widget, GdkEventCrossing* event,
                            gpointer user_data) {
  // Into or out of the view inside it is still over the control.
  if (event->detail == GDK_NOTIFY_INFERIOR) return FALSE;
  hover(static_cast<MeetingControlPanel*>(user_data),
        event->type == GDK_ENTER_NOTIFY);
  return FALSE;
}

// The screen the person is looking at: the one with the pointer.
static GdkMonitor* call_screen() {
  GdkDisplay* display = gdk_display_get_default();
  GdkSeat* seat = gdk_display_get_default_seat(display);
  GdkDevice* pointer = seat == nullptr ? nullptr : gdk_seat_get_pointer(seat);
  if (pointer != nullptr) {
    int x = 0;
    int y = 0;
    gdk_device_get_position(pointer, nullptr, &x, &y);
    GdkMonitor* monitor = gdk_display_get_monitor_at_point(display, x, y);
    if (monitor != nullptr) return monitor;
  }
  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  return primary != nullptr ? primary : gdk_display_get_monitor(display, 0);
}

// At the top edge, centred, just under the top of the work area; or in the
// top right corner, clear of a panel at the top either way.
static void place(MeetingControlPanel* self) {
  if (self->window == nullptr) return;
  gtk_window_resize(self->window, self->width, self->height);
  gtk_widget_set_size_request(GTK_WIDGET(self->view), self->width,
                              self->height);
  if (self->layered) {
    const LayerShell* shell = layer_shell();
    shell->set_anchor(self->window, kTop, TRUE);
    shell->set_anchor(self->window, kRight, self->corner);
    shell->set_margin(self->window, kTop,
                      self->corner ? kCornerGap : kEdgeGap);
    shell->set_margin(self->window, kRight, self->corner ? kCornerGap : 0);
    return;
  }
  GdkMonitor* monitor = call_screen();
  if (monitor == nullptr) return;
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  GdkRectangle whole;
  gdk_monitor_get_geometry(monitor, &whole);
  int x;
  int y;
  if (self->corner) {
    x = area.x + area.width - self->width - kCornerGap;
    y = area.y + kCornerGap;
  } else {
    x = whole.x + (whole.width - self->width) / 2;
    y = area.y + kEdgeGap;
  }
  gtk_window_move(self->window, x, y);
}

static gboolean keep_above_cb(gpointer user_data) {
  MeetingControlPanel* self = static_cast<MeetingControlPanel*>(user_data);
  GdkWindow* window = self->window == nullptr
                          ? nullptr
                          : gtk_widget_get_window(GTK_WIDGET(self->window));
  if (window != nullptr && gtk_widget_get_visible(GTK_WIDGET(self->window)))
    gdk_window_raise(window);
  return G_SOURCE_CONTINUE;
}

static gboolean main_hidden(MeetingControlPanel* self) {
  if (!gtk_widget_get_visible(GTK_WIDGET(self->main_window))) return TRUE;
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->main_window));
  if (window == nullptr) return TRUE;
  GdkWindowState state = gdk_window_get_state(window);
  return (state & (GDK_WINDOW_STATE_WITHDRAWN | GDK_WINDOW_STATE_ICONIFIED)) !=
         0;
}

static void send_lifecycle(MeetingControlPanel* self, const gchar* state) {
  g_autoptr(FlValue) value = fl_value_new_string(state);
  g_autoptr(FlStringCodec) codec = fl_string_codec_new();
  g_autoptr(GBytes) message = fl_message_codec_encode_message(
      FL_MESSAGE_CODEC(codec), value, nullptr);
  if (message == nullptr) return;
  fl_binary_messenger_send_on_channel(self->messenger, "flutter/lifecycle",
                                      message, nullptr, nullptr, nullptr);
}

// Flutter draws nothing while the app is hidden, and the engine calls the app
// hidden when its window is closed to the tray or minimized. The control is
// then the app's only window, and on screen, so Flutter is told the app can
// be seen, though not in front, for as long as the control is up; the
// window's own changes tell it again once it is back.
static void keep_drawing(MeetingControlPanel* self) {
  gboolean up = self->window != nullptr &&
                gtk_widget_get_visible(GTK_WIDGET(self->window));
  gboolean needed = up && main_hidden(self);
  if (needed == self->seen_for_main) return;
  self->seen_for_main = needed;
  if (needed) {
    send_lifecycle(self, "AppLifecycleState.inactive");
  } else if (main_hidden(self)) {
    send_lifecycle(self, "AppLifecycleState.hidden");
  }
}

// Kapy Notes' own window in front or not, by the keyboard's focus rather
// than the window's state, which some window managers never set: while it
// is, a recording steps aside for the window's own.
static void main_active_cb(GObject* window, GParamSpec* spec,
                           gpointer user_data) {
  MeetingControlPanel* self = static_cast<MeetingControlPanel*>(user_data);
  g_autoptr(FlValue) value =
      fl_value_new_bool(gtk_window_is_active(GTK_WINDOW(window)));
  fl_method_channel_invoke_method(self->channel, "front", value, nullptr,
                                  nullptr, nullptr);
}

static gboolean main_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                              gpointer user_data) {
  MeetingControlPanel* self = static_cast<MeetingControlPanel*>(user_data);
  // After the engine's own handler has sent what the window alone says.
  self->seen_for_main = FALSE;
  keep_drawing(self);
  return FALSE;
}

// On X11 the engine makes its own EGL context current on this thread while
// it sets up a new view's compositor, and leaves it so. Then GDK's next GLX
// context, the one it paints a window with, is refused (BadAccess: the thread
// has another API's context) and GDK ends the app. Whether the engine's call
// succeeds depends on its raster thread being idle, as it is while the app's
// own window is closed to the tray, which is when the control was lost. So
// the EGL context is let go as soon as the view is set up.
static void release_egl_cb(GtkWidget* view, gpointer user_data) {
  using GetCurrentContext = void* (*)();
  using GetCurrentDisplay = void* (*)();
  using MakeCurrent = unsigned (*)(void*, void*, void*, void*);
  // The engine reaches EGL through libepoxy, which loads it privately.
  static void* egl = dlopen("libEGL.so.1", RTLD_NOW | RTLD_LOCAL);
  if (egl == nullptr) return;
  static auto current_context = reinterpret_cast<GetCurrentContext>(
      dlsym(egl, "eglGetCurrentContext"));
  static auto current_display = reinterpret_cast<GetCurrentDisplay>(
      dlsym(egl, "eglGetCurrentDisplay"));
  static auto make_current =
      reinterpret_cast<MakeCurrent>(dlsym(egl, "eglMakeCurrent"));
  if (current_context == nullptr || current_display == nullptr ||
      make_current == nullptr || current_context() == nullptr) {
    return;
  }
  make_current(current_display(), nullptr, nullptr, nullptr);
}

static gboolean ensure(MeetingControlPanel* self) {
  if (self->window != nullptr) return TRUE;
  if (!supported()) return FALSE;
  self->layered = !is_x11();
  GtkWindow* window = GTK_WINDOW(
      gtk_window_new(self->layered ? GTK_WINDOW_TOPLEVEL : GTK_WINDOW_POPUP));
  gtk_window_set_title(window, "Kapy Notes");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_NOTIFICATION);
  // What Flutter leaves clear shows what is behind it, where a compositor
  // draws that.
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr && gdk_screen_is_composited(screen)) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  }
  if (self->layered) {
    const LayerShell* shell = layer_shell();
    shell->init_for_window(window);
    if (!shell->is_layer_window(window)) {
      gtk_widget_destroy(GTK_WIDGET(window));
      return FALSE;
    }
    shell->set_namespace(window, "kapynotes-meeting-control");
    shell->set_layer(window, kOverlay);
    shell->set_keyboard_mode(window, 0);
  }
  gtk_widget_add_events(GTK_WIDGET(window),
                        GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK);
  g_signal_connect(window, "enter-notify-event", G_CALLBACK(crossing_cb), self);
  g_signal_connect(window, "leave-notify-event", G_CALLBACK(crossing_cb), self);
  FlView* view = fl_view_new_for_engine(self->engine);
  if (is_x11()) {
    g_signal_connect_after(view, "realize", G_CALLBACK(release_egl_cb),
                           nullptr);
  }
  GdkRGBA clear = {0, 0, 0, 0};
  fl_view_set_background_color(view, &clear);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  self->window = window;
  self->view = view;
  return TRUE;
}

// Hands the window that is brought forward next the token a notification's
// button press came with, so GNOME on Wayland raises it (xdg-activation)
// rather than saying it's ready. Looked up, as an older GTK lacks the call.
static void activation_token(const gchar* token) {
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* display = gdk_display_get_default();
  if (!GDK_IS_WAYLAND_DISPLAY(display)) return;
  using SetId = void (*)(GdkDisplay*, const char*);
  static SetId set_id = reinterpret_cast<SetId>(
      dlsym(RTLD_DEFAULT, "gdk_wayland_display_set_startup_notification_id"));
  if (set_id != nullptr) set_id(display, token);
#endif
}

static void respond_null(FlMethodCall* method_call) {
  fl_method_call_respond_success(method_call, nullptr, nullptr);
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  MeetingControlPanel* self = static_cast<MeetingControlPanel*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* arguments = fl_method_call_get_args(method_call);
  if (g_strcmp0(method, "isSupported") == 0) {
    g_autoptr(FlValue) answer = fl_value_new_bool(supported());
    fl_method_call_respond_success(method_call, answer, nullptr);
  } else if (g_strcmp0(method, "screen") == 0) {
    g_autoptr(FlValue) answer = fl_value_new_map();
    fl_value_set_string_take(
        answer, "front",
        fl_value_new_bool(gtk_window_is_active(self->main_window)));
    fl_method_call_respond_success(method_call, answer, nullptr);
  } else if (g_strcmp0(method, "show") == 0) {
    if (!ensure(self)) return respond_null(method_call);
    self->width = static_cast<int>(ceil(number(arguments, "width", 360)));
    self->height = static_cast<int>(ceil(number(arguments, "height", 40)));
    self->corner = in_corner(arguments);
    // Up and drawing, but unseen until "reveal", so its first frame is drawn
    // before anyone sees it, where a compositor can hide it.
    gtk_widget_set_opacity(GTK_WIDGET(self->window), 0);
    place(self);
    gtk_widget_show(GTK_WIDGET(self->window));
    place(self);
    keep_drawing(self);
    if (!self->layered && self->keep_above == 0) {
      self->keep_above = g_timeout_add_seconds(1, keep_above_cb, self);
    }
    g_autoptr(FlValue) answer = fl_value_new_int(fl_view_get_id(self->view));
    fl_method_call_respond_success(method_call, answer, nullptr);
  } else if (g_strcmp0(method, "place") == 0) {
    if (self->window != nullptr) {
      self->width = static_cast<int>(ceil(number(arguments, "width", 360)));
      self->height = static_cast<int>(ceil(number(arguments, "height", 40)));
      self->corner = in_corner(arguments);
      place(self);
    }
    respond_null(method_call);
  } else if (g_strcmp0(method, "reveal") == 0) {
    if (self->window != nullptr &&
        gtk_widget_get_visible(GTK_WIDGET(self->window))) {
      gtk_widget_set_opacity(GTK_WIDGET(self->window), 1);
      keep_above_cb(self);
    }
    respond_null(method_call);
  } else if (g_strcmp0(method, "activationToken") == 0) {
    if (fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING) {
      activation_token(fl_value_get_string(arguments));
    }
    respond_null(method_call);
  } else if (g_strcmp0(method, "hide") == 0) {
    g_clear_handle_id(&self->keep_above, g_source_remove);
    if (self->window != nullptr) gtk_widget_hide(GTK_WIDGET(self->window));
    hover(self, FALSE);
    keep_drawing(self);
    respond_null(method_call);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

MeetingControlPanel* meeting_control_panel_new(FlBinaryMessenger* messenger,
                                               FlEngine* engine,
                                               GtkWindow* window) {
  MeetingControlPanel* self = g_new0(MeetingControlPanel, 1);
  self->messenger = messenger;
  self->engine = engine;
  self->main_window = window;
  g_signal_connect_after(window, "window-state-event",
                         G_CALLBACK(main_state_cb), self);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(main_active_cb),
                   self);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "kapynotes/meeting_control",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  return self;
}
