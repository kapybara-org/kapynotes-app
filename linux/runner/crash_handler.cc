#include "crash_handler.h"

#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <flutter_linux/flutter_linux.h>

// The same directory lib/diagnostics/crash_box.dart names, so a crash before
// Dart runs is still there on the next open.
static char inbox_dir[512];

static int module_ok(const char* name) {
  if (name == nullptr || name[0] == '\0') return 0;
  int length = 0;
  for (const char* cursor = name; *cursor != '\0'; cursor++) {
    char character = *cursor;
    int letter = (character >= 'A' && character <= 'Z') ||
                 (character >= 'a' && character <= 'z');
    int digit = character >= '0' && character <= '9';
    int mark = character == '.' || character == '_' || character == '+' ||
               character == '-';
    if (length == 0 && !letter && !digit) return 0;
    if (!letter && !digit && !mark) return 0;
    if (++length > 64) return 0;
  }
  return 1;
}

static const char* base_name(const char* path) {
  const char* slash = strrchr(path, '/');
  return slash == nullptr ? path : slash + 1;
}

static void hex_write(char* out, int* used, int cap, unsigned long value) {
  char reversed[16];
  int count = 0;
  if (value == 0) {
    reversed[count++] = '0';
  } else {
    while (value != 0 && count < 16) {
      unsigned digit = value & 0xfu;
      reversed[count++] =
          static_cast<char>(digit < 10 ? '0' + digit : 'a' + digit - 10);
      value >>= 4;
    }
  }
  for (int index = count - 1; index >= 0 && *used < cap - 1; index--) {
    out[(*used)++] = reversed[index];
  }
}

static int append(char* out, int used, int cap, const char* text) {
  for (const char* cursor = text; *cursor != '\0' && used < cap - 1; cursor++) {
    out[used++] = *cursor;
  }
  out[used] = '\0';
  return used;
}

static void write_uuid(char out[37]) {
  unsigned char bytes[16];
  int random = open("/dev/urandom", O_RDONLY);
  if (random < 0) {
    memset(bytes, 0, sizeof(bytes));
  } else {
    ssize_t got = read(random, bytes, sizeof(bytes));
    close(random);
    if (got != static_cast<ssize_t>(sizeof(bytes))) memset(bytes, 0, sizeof(bytes));
  }
  bytes[6] = static_cast<unsigned char>((bytes[6] & 0x0f) | 0x40);
  bytes[8] = static_cast<unsigned char>((bytes[8] & 0x3f) | 0x80);
  static const char* digits = "0123456789abcdef";
  int at = 0;
  for (int index = 0; index < 16; index++) {
    if (index == 4 || index == 6 || index == 8 || index == 10) out[at++] = '-';
    out[at++] = digits[bytes[index] >> 4];
    out[at++] = digits[bytes[index] & 0x0f];
  }
  out[at] = '\0';
}

static const char* signal_name(int sig) {
  switch (sig) {
    case SIGSEGV:
      return "SIGSEGV";
    case SIGABRT:
      return "SIGABRT";
    case SIGBUS:
      return "SIGBUS";
    case SIGFPE:
      return "SIGFPE";
    case SIGILL:
      return "SIGILL";
    case SIGTRAP:
      return "SIGTRAP";
    default:
      return nullptr;
  }
}

static void write_native_crash(int sig) {
  const char* name = signal_name(sig);
  if (name == nullptr || inbox_dir[0] == '\0') return;
  void* frames[32];
  int count = backtrace(frames, 32);
  char body[8192];
  int used = 0;
  char id[37];
  write_uuid(id);
  used = append(body, used, sizeof(body), "{\"id\":\"");
  used = append(body, used, sizeof(body), id);
  used = append(body, used, sizeof(body), "\",\"kind\":\"native\",\"signal\":\"");
  used = append(body, used, sizeof(body), name);
  used = append(body, used, sizeof(body), "\",\"frames\":[");
  int written = 0;
  for (int index = 0; index < count && written < 32; index++) {
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr(frames[index], &info) == 0 || info.dli_fname == nullptr) continue;
    const char* module = base_name(info.dli_fname);
    if (!module_ok(module)) continue;
    auto address = reinterpret_cast<uintptr_t>(frames[index]);
    auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    unsigned long offset = address >= base ? address - base : address;
    if (written > 0) used = append(body, used, sizeof(body), ",");
    used = append(body, used, sizeof(body), "{\"module\":\"");
    used = append(body, used, sizeof(body), module);
    used = append(body, used, sizeof(body), "\",\"offset\":\"");
    hex_write(body, &used, sizeof(body), offset);
    used = append(body, used, sizeof(body), "\"}");
    written++;
  }
  used = append(body, used, sizeof(body), "]}");
  char path[640];
  int path_used = append(path, 0, sizeof(path), inbox_dir);
  path_used = append(path, path_used, sizeof(path), "/");
  path_used = append(path, path_used, sizeof(path), id);
  append(path, path_used, sizeof(path), ".json");
  int file = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (file < 0) return;
  const char* cursor = body;
  int left = used;
  while (left > 0) {
    ssize_t wrote = write(file, cursor, static_cast<size_t>(left));
    if (wrote < 0) {
      if (errno == EINTR) continue;
      break;
    }
    cursor += wrote;
    left -= static_cast<int>(wrote);
  }
  close(file);
}

static struct sigaction previous_segv;
static struct sigaction previous_abrt;
static struct sigaction previous_bus;
static struct sigaction previous_fpe;
static struct sigaction previous_ill;
static struct sigaction previous_trap;

static void on_crash(int sig, siginfo_t* info, void* context) {
  write_native_crash(sig);
  struct sigaction* previous = nullptr;
  switch (sig) {
    case SIGSEGV:
      previous = &previous_segv;
      break;
    case SIGABRT:
      previous = &previous_abrt;
      break;
    case SIGBUS:
      previous = &previous_bus;
      break;
    case SIGFPE:
      previous = &previous_fpe;
      break;
    case SIGILL:
      previous = &previous_ill;
      break;
    case SIGTRAP:
      previous = &previous_trap;
      break;
    default:
      break;
  }
  if (previous != nullptr) sigaction(sig, previous, nullptr);
  raise(sig);
}

// mkdir does not create parents. A crash at start, before Dart has made
// ~/.local/share, has to land anyway.
static void mkdir_parents(const char* path) {
  char copy[512];
  size_t length = strlen(path);
  if (length == 0 || length >= sizeof(copy)) return;
  memcpy(copy, path, length + 1);
  for (size_t index = 1; index < length; index++) {
    if (copy[index] != '/') continue;
    copy[index] = '\0';
    if (mkdir(copy, 0700) != 0 && errno != EEXIST) return;
    copy[index] = '/';
  }
  mkdir(copy, 0700);
}

static void remember_directory() {
  const char* home = getenv("HOME");
  const char* xdg = getenv("XDG_DATA_HOME");
  char base[512];
  base[0] = '\0';
  if (xdg != nullptr && xdg[0] == '/' && strchr(xdg, '\n') == nullptr &&
      strlen(xdg) < 400) {
    snprintf(base, sizeof(base), "%s", xdg);
  } else if (home != nullptr && home[0] != '\0' && strlen(home) < 400) {
    snprintf(base, sizeof(base), "%s/.local/share", home);
  } else {
    return;
  }
  char crashes[512];
  snprintf(crashes, sizeof(crashes), "%s/kapynotes/crashes", base);
  snprintf(inbox_dir, sizeof(inbox_dir), "%s/inbox", crashes);
  mkdir_parents(inbox_dir);
}

static void install_one(int sig, struct sigaction* previous) {
  struct sigaction action;
  memset(&action, 0, sizeof(action));
  action.sa_sigaction = on_crash;
  action.sa_flags = SA_SIGINFO;
  sigemptyset(&action.sa_mask);
  sigaction(sig, &action, previous);
}

void install_crash_handler() {
  remember_directory();
  install_one(SIGSEGV, &previous_segv);
  install_one(SIGABRT, &previous_abrt);
  install_one(SIGBUS, &previous_bus);
  install_one(SIGFPE, &previous_fpe);
  install_one(SIGILL, &previous_ill);
  install_one(SIGTRAP, &previous_trap);
#ifndef NDEBUG
  const char* probe = getenv("KAPYNOTES_CRASH");
  if (probe != nullptr && strcmp(probe, "segv") == 0) raise(SIGSEGV);
#endif
}

struct _CrashChannel {
  FlMethodChannel* channel;
};

static int id_ok(const char* id) {
  // 8-4-4-4-12 hex, version nibble 1-8, variant 8-b. Enough to refuse a path.
  static const int groups[] = {8, 4, 4, 4, 12};
  int at = 0;
  for (int group = 0; group < 5; group++) {
    if (group > 0) {
      if (id[at++] != '-') return 0;
    }
    for (int index = 0; index < groups[group]; index++) {
      char character = id[at++];
      int hex = (character >= '0' && character <= '9') ||
                (character >= 'a' && character <= 'f');
      if (!hex) return 0;
    }
  }
  return id[at] == '\0';
}

static FlValue* read_inbox() {
  g_autoptr(GDir) dir = inbox_dir[0] == '\0' ? nullptr : g_dir_open(inbox_dir, 0, nullptr);
  FlValue* list = fl_value_new_list();
  if (dir == nullptr) return list;
  const gchar* name;
  while ((name = g_dir_read_name(dir)) != nullptr) {
    if (!g_str_has_suffix(name, ".json")) continue;
    gchar* path = g_build_filename(inbox_dir, name, nullptr);
    gchar* contents = nullptr;
    gsize length = 0;
    if (g_file_get_contents(path, &contents, &length, nullptr) && contents != nullptr) {
      if (length > 0 && length < 65536 && strchr(contents, '\0') == nullptr) {
        fl_value_append_take(list, fl_value_new_string(contents));
      }
      g_free(contents);
    }
    g_free(path);
  }
  return list;
}

static void delete_acked(FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_LIST) return;
  size_t count = fl_value_get_length(args);
  for (size_t index = 0; index < count; index++) {
    FlValue* item = fl_value_get_list_value(args, index);
    if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_STRING) continue;
    const gchar* id = fl_value_get_string(item);
    if (!id_ok(id)) continue;
    gchar* named = g_strdup_printf("%s.json", id);
    gchar* path = g_build_filename(inbox_dir, named, nullptr);
    g_free(named);
    unlink(path);
    g_free(path);
  }
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  if (strcmp(method, "take") == 0) {
    fl_method_call_respond_success(method_call, read_inbox(), nullptr);
    return;
  }
  if (strcmp(method, "ack") == 0) {
    delete_acked(fl_method_call_get_args(method_call));
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

CrashChannel* crash_channel_new(FlBinaryMessenger* messenger) {
  if (inbox_dir[0] == '\0') remember_directory();
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  CrashChannel* self = g_new0(CrashChannel, 1);
  self->channel = fl_method_channel_new(messenger, "kapynotes/crashes",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb, self,
                                            nullptr);
  return self;
}

void crash_channel_free(CrashChannel* channel) {
  if (channel == nullptr) return;
  g_clear_object(&channel->channel);
  g_free(channel);
}
