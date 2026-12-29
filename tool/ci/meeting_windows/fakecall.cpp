// A stand-in call for the Windows meeting film (KAP-1009), CI only. As the
// call: a window in front and the microphone held and read (call+speakers:
// and playing the speakers' sounds too). As the speakers: the script's sounds
// for the speakers (the others). As the room, a separate process as a person
// is: the script's sounds for the microphone's cable (you). All start at the
// same moment, so a sound sent to both lands in both at once.
//
//   Call.exe <seconds> <script> <call|call+speakers|speakers|room> <start, unix
//   ms>
//
// Each script line: <seconds from start> <speakers|room|both> <file.wav>
// or <seconds> <speakers|room|both> tone <hertz> <milliseconds> [amplitude].
// Prints when it started, by the performance counter, and each sound as it is
// queued.
#include <atomic>
#include <chrono>
#include <fstream>
#include <memory>
#include <mutex>
#include <sstream>
#include <thread>

#include "common.h"

namespace {

struct Clip {
  int64_t at;  // in samples at 48 kHz from the start
  std::vector<float> samples;
};

std::vector<float> LoadWav(const std::wstring& path) {
  std::vector<float> out;
  FILE* file = _wfopen(path.c_str(), L"rb");
  if (!file) return out;
  std::vector<uint8_t> bytes;
  uint8_t chunk[65536];
  size_t got;
  while ((got = fread(chunk, 1, sizeof(chunk), file)) > 0) {
    bytes.insert(bytes.end(), chunk, chunk + got);
  }
  fclose(file);
  int channels = 1, rate = 16000, bits = 16;
  size_t data = 0, length = 0;
  for (size_t at = 12; at + 8 <= bytes.size();) {
    const uint32_t size = *reinterpret_cast<uint32_t*>(&bytes[at + 4]);
    if (memcmp(&bytes[at], "fmt ", 4) == 0) {
      channels = *reinterpret_cast<uint16_t*>(&bytes[at + 10]);
      rate = *reinterpret_cast<uint32_t*>(&bytes[at + 12]);
      bits = *reinterpret_cast<uint16_t*>(&bytes[at + 22]);
    } else if (memcmp(&bytes[at], "data", 4) == 0) {
      data = at + 8;
      length = std::min<size_t>(size, bytes.size() - data);
      break;
    }
    at += 8 + size + (size & 1);
  }
  if (!data || bits != 16) return out;
  const int16_t* pcm = reinterpret_cast<const int16_t*>(&bytes[data]);
  const size_t frames = length / 2 / channels;
  const size_t count = frames * 48000 / rate;
  out.resize(count);
  for (size_t i = 0; i < count; ++i) {
    out[i] = 0.8f * pcm[(i * rate / 48000) * channels] / 32768.0f;
  }
  return out;
}

// One output, playing every clip queued for it from one shared start.
class Output {
 public:
  Output(const std::wstring& device, std::vector<Clip> clips)
      : device_(device), clips_(std::move(clips)) {}

  bool Open() {
    ComPtr<IMMDevice> device = DeviceNamed(device_, false);
    if (!device) return false;
    device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                     reinterpret_cast<void**>(client_.GetAddressOf()));
    WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, 48000, 48000 * 4, 4, 16, 0};
    ready_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (FAILED(client_->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                   AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                       AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                       AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                   1000000, 0, &format, nullptr))) {
      return false;
    }
    client_->SetEventHandle(ready_);
    client_->GetService(IID_PPV_ARGS(&render_));
    client_->GetBufferSize(&size_);
    // Started now, silent until Run, so starting it changes nothing later.
    return SUCCEEDED(client_->Start());
  }

  void Run(int64_t total, std::atomic<bool>* stop) {
    while (written_ < total && !*stop) {
      WaitForSingleObject(ready_, 200);
      UINT32 padding = 0;
      client_->GetCurrentPadding(&padding);
      UINT32 frames = size_ - padding;
      if (frames == 0) continue;
      BYTE* data = nullptr;
      if (FAILED(render_->GetBuffer(frames, &data))) break;
      int16_t* out = reinterpret_cast<int16_t*>(data);
      for (UINT32 i = 0; i < frames; ++i) {
        const int64_t at = written_ + i;
        float sum = 0;
        for (const Clip& clip : clips_) {
          if (at >= clip.at && at < clip.at + (int64_t)clip.samples.size()) {
            sum += clip.samples[at - clip.at];
          }
        }
        sum = std::max(-1.0f, std::min(1.0f, sum));
        out[2 * i] = out[2 * i + 1] = (int16_t)(32767 * sum);
      }
      render_->ReleaseBuffer(frames, 0);
      written_ += frames;
    }
    client_->Stop();
  }

 private:
  std::wstring device_;
  std::vector<Clip> clips_;
  ComPtr<IAudioClient> client_;
  ComPtr<IAudioRenderClient> render_;
  HANDLE ready_ = nullptr;
  UINT32 size_ = 0;
  int64_t written_ = 0;
};

LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                            LPARAM lparam) {
  if (message == WM_PAINT) {
    PAINTSTRUCT paint;
    HDC dc = BeginPaint(window, &paint);
    RECT r;
    GetClientRect(window, &r);
    HBRUSH back = CreateSolidBrush(RGB(30, 31, 34));
    FillRect(dc, &r, back);
    DeleteObject(back);
    HBRUSH tile = CreateSolidBrush(RGB(44, 46, 51));
    const int w = (r.right - 60) / 2, h = r.bottom - 160;
    RECT left{20, 60, 20 + w, 60 + h}, right{40 + w, 60, 40 + 2 * w, 60 + h};
    FillRect(dc, &left, tile);
    FillRect(dc, &right, tile);
    DeleteObject(tile);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(230, 230, 230));
    HFONT font = CreateFontW(26, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, 0, 0, 0, 0, 0,
                             L"Segoe UI");
    HGDIOBJ old = SelectObject(dc, font);
    RECT title{20, 16, r.right, 56};
    DrawTextW(dc, L"Weekly design sync", -1, &title, DT_LEFT | DT_SINGLELINE);
    DrawTextW(dc, L"Arjun Mehta", -1, &left,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    DrawTextW(dc, L"You", -1, &right, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    SelectObject(dc, old);
    DeleteObject(font);
    EndPaint(window, &paint);
    return 0;
  }
  if (message == WM_DESTROY) {
    PostQuitMessage(0);
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  const double seconds = argc > 1 ? _wtof(argv[1]) : 60;
  const std::wstring mode = argc > 3 ? argv[3] : L"call";
  const bool plays_speakers = mode == L"speakers" || mode == L"call+speakers";
  const uint64_t start_at = argc > 4 ? _wcstoui64(argv[4], nullptr, 10) : 0;
  std::vector<Clip> speakers, room;
  if (argc > 2) {
    std::wifstream script(argv[2]);
    std::wstring line;
    while (std::getline(script, line)) {
      std::wistringstream words(line);
      double at;
      std::wstring where, what;
      if (!(words >> at >> where >> what)) continue;
      Clip clip{(int64_t)(at * 48000), {}};
      if (what == L"tone") {
        double hertz = 2000, ms = 100, amplitude = 0.5;
        words >> hertz >> ms;
        double given = 0;
        if (words >> given) amplitude = given;
        clip.samples.resize((size_t)(ms * 48));
        for (size_t i = 0; i < clip.samples.size(); ++i) {
          clip.samples[i] =
              (float)amplitude *
              (float)std::sin(2 * 3.14159265358979 * hertz * i / 48000.0);
        }
      } else {
        clip.samples = LoadWav(what);
      }
      if (where != L"room" && plays_speakers) speakers.push_back(clip);
      if (where != L"speakers" && mode == L"room") room.push_back(clip);
    }
  }
  wchar_t room_device[512];
  if (!GetEnvironmentVariableW(L"KAPY_ROOM_OUT", room_device, 512)) {
    wcscpy(room_device, L"CABLE Input");
  }

  const auto unix_now = [] {
    FILETIME now;
    GetSystemTimePreciseAsFileTime(&now);
    return ((((uint64_t)now.dwHighDateTime) << 32) | now.dwLowDateTime) /
               10000 -
           11644473600000ull;
  };
  const auto wait_for_start = [&] {
    while (unix_now() < start_at) Sleep(1);
  };
  const int64_t total = (int64_t)(seconds * 48000);
  if (mode == L"room" || mode == L"speakers") {
    const bool to_room = mode == L"room";
    Output out(to_room ? std::wstring(room_device) : L"default",
               to_room ? room : speakers);
    const bool opened = out.Open();
    wait_for_start();
    std::printf("%ls started, pid %lu, unix ms %llu, output %s\n", mode.c_str(),
                GetCurrentProcessId(), unix_now(), opened ? "open" : "FAILED");
    std::fflush(stdout);
    std::atomic<bool> stop{false};
    out.Run(total, &stop);
    std::printf("%ls ended\n", mode.c_str());
    return 0;
  }

  // KAPY_CALL_WINDOW=0: no window, for the check that looks for what keeps
  // a call's microphone session alive.
  wchar_t window_flag[8] = L"1";
  GetEnvironmentVariableW(L"KAPY_CALL_WINDOW", window_flag, 8);
  const bool windowed = window_flag[0] != L'0';
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  window_class.lpszClassName = L"KapyStandInCall";
  RegisterClassW(&window_class);
  // Full screen, as a call is when someone shares their screen: a
  // borderless window over the whole monitor, not topmost.
  const int width = GetSystemMetrics(SM_CXSCREEN);
  const int height = GetSystemMetrics(SM_CYSCREEN);
  HWND window =
      !windowed ? nullptr
                : CreateWindowExW(0, L"KapyStandInCall", L"Weekly design sync",
                                  WS_POPUP, 0, 0, width, height, nullptr,
                                  nullptr, window_class.hInstance, nullptr);
  ShowWindow(window, SW_SHOW);
  SetForegroundWindow(window);
  // Windows may keep another app in front: raised above it all the same.
  SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

  LARGE_INTEGER started, frequency;
  QueryPerformanceFrequency(&frequency);
  Output out_speakers(L"default", speakers);
  const bool opened = !plays_speakers || out_speakers.Open();
  wait_for_start();

  // The microphone, held and read as a call app does (a stream nobody reads
  // goes quiet once its buffer fills), and opened again if it's lost: the
  // cable drops it when an output on it starts, which a real microphone
  // doesn't.
  std::atomic<bool> listening{true};
  std::thread listener([&] {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    while (listening) {
      ComPtr<IMMDevice> mic = DeviceNamed(L"default", true);
      ComPtr<IAudioClient> capture;
      ComPtr<IAudioCaptureClient> reader;
      WAVEFORMATEX* mix = nullptr;
      if (!mic ||
          FAILED(mic->Activate(
              __uuidof(IAudioClient), CLSCTX_ALL, nullptr,
              reinterpret_cast<void**>(capture.GetAddressOf()))) ||
          FAILED(capture->GetMixFormat(&mix)) ||
          FAILED(capture->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 2000000, 0,
                                     mix, nullptr)) ||
          FAILED(capture->GetService(IID_PPV_ARGS(&reader))) ||
          FAILED(capture->Start())) {
        CoTaskMemFree(mix);
        Sleep(200);
        continue;
      }
      CoTaskMemFree(mix);
      bool lost = false;
      while (listening && !lost) {
        UINT32 frames = 0;
        HRESULT hr;
        while (SUCCEEDED(hr = reader->GetNextPacketSize(&frames)) &&
               frames > 0) {
          BYTE* data = nullptr;
          DWORD flags = 0;
          if (FAILED(hr = reader->GetBuffer(&data, &frames, &flags, nullptr,
                                            nullptr))) {
            break;
          }
          reader->ReleaseBuffer(frames);
        }
        lost = FAILED(hr);
        Sleep(20);
      }
      capture->Stop();
      if (lost) {
        std::printf("microphone lost, opened again\n");
        std::fflush(stdout);
      }
    }
    CoUninitialize();
  });
  QueryPerformanceCounter(&started);
  const uint64_t unix_ms = unix_now();
  std::printf(
      "call started, pid %lu, unix ms %llu, qpc %lld/%lld, outputs %s\n",
      GetCurrentProcessId(), unix_ms, started.QuadPart, frequency.QuadPart,
      opened ? "open" : "FAILED");
  std::fflush(stdout);
  std::atomic<bool> stop{false};
  std::thread a([&] {
    if (plays_speakers) out_speakers.Run(total, &stop);
  });
  if (!windowed) Sleep((DWORD)(seconds * 1000));
  if (windowed) SetTimer(window, 1, (UINT)(seconds * 1000), nullptr);
  MSG message;
  while (windowed && GetMessageW(&message, nullptr, 0, 0)) {
    // Only its own timer: Windows sends the thread others of its own.
    if (message.message == WM_TIMER && message.hwnd == window &&
        message.wParam == 1) {
      DestroyWindow(window);
    }
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  stop = true;
  a.join();
  listening = false;
  listener.join();
  std::printf("call ended\n");
  return 0;
}
