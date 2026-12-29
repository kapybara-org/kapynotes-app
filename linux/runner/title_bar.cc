#include "title_bar.h"

#include <string.h>

struct _TitleBar {
  FlMethodChannel* channel;
  gboolean header_bar;
  GtkSettings* settings;
  gulong theme_handler;
  // GNOME's own record of the desktop theme. Once the app has set the theme
  // name, GTK stops passing the desktop's later changes to |settings|, so a
  // switch to another theme is seen here.
  GSettings* desktop;
  // The theme the desktop chose, kept so the app can go back to it.
  gchar* desktop_theme;
  // What the app last asked for: -1 before it has asked, else 0 or 1.
  gint dark;
  // Set while this side changes the theme, so its own change isn't taken
  // for the desktop's.
  gboolean applying;
  TitleBarPaperCallback paper;
  gpointer paper_data;
};

// |theme| without a trailing "-dark" in any case ("Adwaita-dark",
// "Yaru-blue-dark", "Arc-Dark"), or a copy of it as it is. Themes that come
// in two variants name the dark one that way, and the plain name holds both:
// the light by default and the dark through prefer-dark.
static gchar* light_side(const gchar* theme) {
  if (theme == nullptr) return nullptr;
  const gsize length = strlen(theme);
  const gsize suffix = strlen("-dark");
  if (length > suffix &&
      g_ascii_strcasecmp(theme + length - suffix, "-dark") == 0) {
    return g_strndup(theme, length - suffix);
  }
  return g_strdup(theme);
}

static void apply(TitleBar* self) {
  if (!self->header_bar || self->dark < 0) return;
  g_autofree gchar* theme = light_side(self->desktop_theme);
  g_autofree gchar* current = nullptr;
  g_object_get(self->settings, "gtk-theme-name", &current, nullptr);
  self->applying = TRUE;
  if (theme != nullptr && g_strcmp0(theme, current) != 0) {
    g_object_set(self->settings, "gtk-theme-name", theme, nullptr);
  }
  g_object_set(self->settings, "gtk-application-prefer-dark-theme",
               self->dark ? TRUE : FALSE, nullptr);
  self->applying = FALSE;
}

// The desktop switched theme, light to dark or to another theme altogether.
// Remember its choice and put the app's light or dark back over it.
static void desktop_theme_is(TitleBar* self, gchar* theme) {
  g_free(self->desktop_theme);
  self->desktop_theme = theme;
  apply(self);
}

static void theme_changed_cb(GtkSettings* settings, GParamSpec* pspec,
                             TitleBar* self) {
  if (self->applying) return;
  gchar* theme = nullptr;
  g_object_get(settings, "gtk-theme-name", &theme, nullptr);
  desktop_theme_is(self, theme);
}

static void desktop_changed_cb(GSettings* desktop, const gchar* key,
                               TitleBar* self) {
  desktop_theme_is(self, g_settings_get_string(desktop, "gtk-theme"));
}

static GSettings* gnome_desktop_interface() {
  GSettingsSchemaSource* source = g_settings_schema_source_get_default();
  if (source == nullptr) return nullptr;
  g_autoptr(GSettingsSchema) schema = g_settings_schema_source_lookup(
      source, "org.gnome.desktop.interface", TRUE);
  if (schema == nullptr || !g_settings_schema_has_key(schema, "gtk-theme")) {
    return nullptr;
  }
  return g_settings_new_full(schema, nullptr, nullptr);
}

static void set_paper(TitleBar* self, FlMethodCall* method_call) {
  FlValue* args = fl_method_call_get_args(method_call);
  FlValue* color = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                       ? fl_value_lookup_string(args, "color")
                       : nullptr;
  if (color == nullptr || fl_value_get_type(color) != FL_VALUE_TYPE_INT) {
    fl_method_call_respond_error(method_call, "bad-arguments",
                                 "Expected a color.", nullptr, nullptr);
    return;
  }
  const guint32 argb = static_cast<guint32>(fl_value_get_int(color));
  const GdkRGBA paper = {((argb >> 16) & 0xff) / 255.0,
                         ((argb >> 8) & 0xff) / 255.0, (argb & 0xff) / 255.0,
                         1.0};
  self->paper(&paper, self->paper_data);
  fl_method_call_respond_success(method_call, nullptr, nullptr);
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  TitleBar* self = static_cast<TitleBar*>(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "setPaper") == 0) {
    set_paper(self, method_call);
    return;
  }
  if (g_strcmp0(name, "setTitleBar") != 0) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(method_call);
  FlValue* dark = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                      ? fl_value_lookup_string(args, "dark")
                      : nullptr;
  if (dark == nullptr || fl_value_get_type(dark) != FL_VALUE_TYPE_BOOL) {
    fl_method_call_respond_error(method_call, "bad-arguments",
                                 "Expected a dark flag.", nullptr, nullptr);
    return;
  }
  self->dark = fl_value_get_bool(dark) ? 1 : 0;
  apply(self);
  fl_method_call_respond_success(method_call, nullptr, nullptr);
}

TitleBar* title_bar_new(FlBinaryMessenger* messenger,
                        gboolean header_bar,
                        TitleBarPaperCallback paper,
                        gpointer paper_data) {
  TitleBar* self = g_new0(TitleBar, 1);
  self->header_bar = header_bar;
  self->paper = paper;
  self->paper_data = paper_data;
  self->dark = -1;
  self->settings = gtk_settings_get_default();
  if (header_bar && self->settings != nullptr) {
    g_object_ref(self->settings);
    g_object_get(self->settings, "gtk-theme-name", &self->desktop_theme,
                 nullptr);
    self->theme_handler =
        g_signal_connect(self->settings, "notify::gtk-theme-name",
                         G_CALLBACK(theme_changed_cb), self);
    self->desktop = gnome_desktop_interface();
    if (self->desktop != nullptr) {
      g_signal_connect(self->desktop, "changed::gtk-theme",
                       G_CALLBACK(desktop_changed_cb), self);
    }
  } else {
    self->header_bar = FALSE;
    self->settings = nullptr;
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "kapynotes/window_material",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  return self;
}

void title_bar_free(TitleBar* self) {
  g_clear_object(&self->channel);
  if (self->desktop != nullptr) {
    g_signal_handlers_disconnect_by_data(self->desktop, self);
    g_clear_object(&self->desktop);
  }
  if (self->settings != nullptr) {
    g_clear_signal_handler(&self->theme_handler, self->settings);
    g_clear_object(&self->settings);
  }
  g_free(self->desktop_theme);
  g_free(self);
}
