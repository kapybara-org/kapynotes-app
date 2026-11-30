#include "system_region.h"

#include <gio/gio.h>
#include <langinfo.h>
#include <locale.h>
#include <string.h>

struct _SystemRegion {
  FlMethodChannel* channel;
};

// What GTK resolved from LC_ALL, LC_NUMERIC and LANG when it called
// setlocale at startup: "en_IN.UTF-8" is IN, and "C" or "POSIX" name no
// territory at all. GNOME's Formats setting and KDE's Numbers setting both
// write LC_NUMERIC.
static FlValue* numeric_territory() {
  const gchar* locale = setlocale(LC_NUMERIC, nullptr);
  const gchar* underscore = locale == nullptr ? nullptr : strchr(locale, '_');
  if (underscore == nullptr) return fl_value_new_null();
  const gchar* territory = underscore + 1;
  return fl_value_new_string_sized(territory, strcspn(territory, ".@"));
}

// LC_TIME's week as Dart's DateTime.weekday. glibc counts first_weekday from
// week_1stday, a date that is a Sunday (19971130) or a Monday (19971201), with
// that day as 1: en_US is Sunday 1, en_GB Sunday 2, so Monday.
static FlValue* first_weekday() {
  const char* first = nl_langinfo(_NL_TIME_FIRST_WEEKDAY);
  union {
    unsigned int word;
    const char* string;
  } origin;
  origin.string = nl_langinfo(_NL_TIME_WEEK_1STDAY);
  int base;
  if (origin.word == 19971130) {
    base = 0;
  } else if (origin.word == 19971201) {
    base = 1;
  } else {
    return fl_value_new_null();
  }
  if (first == nullptr || first[0] < 1 || first[0] > 7) {
    return fl_value_new_null();
  }
  // 0 is Sunday here, and 7 in Dart.
  int day = (base + first[0] - 1) % 7;
  return fl_value_new_int(day == 0 ? 7 : day);
}

// GNOME's own Time Format setting where GNOME is the desktop: it is what its
// top bar shows, and it can differ from LC_TIME. Elsewhere, LC_TIME's time
// format: en_US writes %r, a 12-hour time, and C writes %H:%M:%S.
static FlValue* use_24_hour() {
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  GSettingsSchemaSource* source = g_settings_schema_source_get_default();
  if (desktop != nullptr && strstr(desktop, "GNOME") != nullptr &&
      source != nullptr) {
    g_autoptr(GSettingsSchema) schema = g_settings_schema_source_lookup(
        source, "org.gnome.desktop.interface", TRUE);
    if (schema != nullptr &&
        g_settings_schema_has_key(schema, "clock-format")) {
      g_autoptr(GSettings) settings =
          g_settings_new("org.gnome.desktop.interface");
      g_autofree gchar* format = g_settings_get_string(settings, "clock-format");
      return fl_value_new_bool(g_strcmp0(format, "12h") != 0);
    }
  }
  const gchar* format = nl_langinfo(T_FMT);
  if (format == nullptr) return fl_value_new_null();
  for (const gchar* c = format; c[0] != '\0' && c[1] != '\0'; c++) {
    if (c[0] != '%') continue;
    c++;
    if (strchr("IlrpP", c[0]) != nullptr) return fl_value_new_bool(FALSE);
    if (strchr("HkRT", c[0]) != nullptr) return fl_value_new_bool(TRUE);
  }
  return fl_value_new_null();
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "time") == 0) {
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "firstWeekday", first_weekday());
    fl_value_set_string_take(result, "use24Hour", use_24_hour());
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }
  if (g_strcmp0(name, "region") != 0) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  g_autoptr(FlValue) result = numeric_territory();
  fl_method_call_respond_success(method_call, result, nullptr);
}

SystemRegion* system_region_new(FlBinaryMessenger* messenger) {
  SystemRegion* region = g_new0(SystemRegion, 1);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  region->channel = fl_method_channel_new(messenger, "kapynotes/region",
                                          FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(region->channel, method_call_cb,
                                            nullptr, nullptr);
  return region;
}

void system_region_free(SystemRegion* region) {
  g_clear_object(&region->channel);
  g_free(region);
}
