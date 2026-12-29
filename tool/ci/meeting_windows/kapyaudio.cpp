// The Windows meeting check's sound tool (KAP-1009), CI only:
//
//   kapyaudio devices
//   kapyaudio default render|capture <name part>
//   kapyaudio tone <hertz> <seconds> [render device name part] [amplitude]
//   kapyaudio beeps <hertz> <seconds> <period ms> [device] : 100 ms bursts
//   kapyaudio wav <file> [render device name part]
//   kapyaudio hold <seconds> [capture device name part] : a stand-in call
//       holding a microphone
#include "common.h"

#include <chrono>
#include <thread>

namespace {

// Plays |make|'s samples (mono, 48 kHz) to |device| for |seconds|.
template <typename Make>
int Play(const std::wstring& device_name, double seconds, Make make) {
  ComPtr<IMMDevice> device = DeviceNamed(device_name, false);
  if (!device) {
    Say("no render device " + Narrow(device_name));
    return 1;
  }
  ComPtr<IAudioClient> client;
  device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                   reinterpret_cast<void**>(client.GetAddressOf()));
  WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, 48000, 48000 * 4, 4, 16, 0};
  HANDLE ready = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  HRESULT hr = client->Initialize(
      AUDCLNT_SHAREMODE_SHARED,
      AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
          AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
      2000000, 0, &format, nullptr);
  if (FAILED(hr)) {
    std::printf("render init failed 0x%08lx\n", hr);
    return 1;
  }
  client->SetEventHandle(ready);
  ComPtr<IAudioRenderClient> render;
  client->GetService(IID_PPV_ARGS(&render));
  UINT32 size = 0;
  client->GetBufferSize(&size);
  int64_t written = 0;
  const int64_t total = (int64_t)(seconds * 48000);
  client->Start();
  while (written < total) {
    WaitForSingleObject(ready, 200);
    UINT32 padding = 0;
    client->GetCurrentPadding(&padding);
    UINT32 frames = size - padding;
    if (frames == 0) continue;
    BYTE* data = nullptr;
    if (FAILED(render->GetBuffer(frames, &data))) break;
    int16_t* out = reinterpret_cast<int16_t*>(data);
    for (UINT32 i = 0; i < frames; ++i) {
      const int16_t value = (int16_t)(32767 * make(written + i));
      out[2 * i] = value;
      out[2 * i + 1] = value;
    }
    render->ReleaseBuffer(frames, 0);
    written += frames;
  }
  std::this_thread::sleep_for(std::chrono::milliseconds(300));
  client->Stop();
  return 0;
}

int Hold(double seconds, const std::wstring& name) {
  ComPtr<IMMDevice> device = DeviceNamed(name, true);
  if (!device) {
    Say("no microphone");
    return 1;
  }
  ComPtr<IAudioClient> client;
  device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                   reinterpret_cast<void**>(client.GetAddressOf()));
  WAVEFORMATEX* mix = nullptr;
  client->GetMixFormat(&mix);
  HRESULT hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 2000000, 0, mix,
                                  nullptr);
  if (FAILED(hr)) {
    std::printf("capture init failed 0x%08lx\n", hr);
    return 1;
  }
  ComPtr<IAudioCaptureClient> capture;
  client->GetService(IID_PPV_ARGS(&capture));
  client->Start();
  std::printf("holding the microphone, pid %lu\n", GetCurrentProcessId());
  std::fflush(stdout);
  const auto until = std::chrono::steady_clock::now() +
                     std::chrono::milliseconds((int)(seconds * 1000));
  while (std::chrono::steady_clock::now() < until) {
    UINT32 next = 0;
    while (SUCCEEDED(capture->GetNextPacketSize(&next)) && next > 0) {
      BYTE* data;
      UINT32 frames;
      DWORD flags;
      capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
      capture->ReleaseBuffer(frames);
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(20));
  }
  client->Stop();
  Say("let go of the microphone");
  return 0;
}

int Wav(const std::wstring& path, const std::wstring& device) {
  FILE* file = _wfopen(path.c_str(), L"rb");
  if (!file) return 1;
  std::vector<uint8_t> bytes;
  uint8_t chunk[65536];
  size_t got;
  while ((got = fread(chunk, 1, sizeof(chunk), file)) > 0) {
    bytes.insert(bytes.end(), chunk, chunk + got);
  }
  fclose(file);
  // A plain PCM WAV: find "fmt " and "data".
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
  if (!data || bits != 16) return 1;
  const int16_t* pcm = reinterpret_cast<const int16_t*>(&bytes[data]);
  const size_t frames = length / 2 / channels;
  const double seconds = (double)frames / rate;
  return Play(device, seconds, [&](int64_t i) {
    const size_t at = (size_t)(i * rate / 48000);
    return at < frames ? pcm[at * channels] / 32768.0 : 0.0;
  });
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const std::wstring command = argc > 1 ? argv[1] : L"devices";
  auto arg = [&](int i, const wchar_t* otherwise) {
    return std::wstring(argc > i ? argv[i] : otherwise);
  };
  if (command == L"devices") {
    for (const Endpoint& endpoint : Endpoints()) {
      Say((endpoint.capture ? "capture  " : "render   ") + Narrow(endpoint.name));
    }
    return 0;
  }
  if (command == L"default") {
    const bool ok = SetDefault(arg(3, L""), arg(2, L"render") == L"capture");
    Say(ok ? "default set" : "default not set");
    return ok ? 0 : 1;
  }
  if (command == L"tone") {
    const double hertz = _wtof(arg(2, L"1000").c_str());
    const double amplitude = _wtof(arg(5, L"0.4").c_str());
    return Play(arg(4, L"default"), _wtof(arg(3, L"10").c_str()), [&](int64_t i) {
      return amplitude * std::sin(2 * 3.14159265358979 * hertz * i / 48000.0);
    });
  }
  if (command == L"beeps") {
    const double hertz = _wtof(arg(2, L"2000").c_str());
    const int64_t period = (int64_t)(_wtof(arg(4, L"1000").c_str()) * 48);
    return Play(arg(5, L"default"), _wtof(arg(3, L"10").c_str()), [&](int64_t i) {
      return (i % period) < 4800
                 ? 0.4 * std::sin(2 * 3.14159265358979 * hertz * i / 48000.0)
                 : 0.0;
    });
  }
  if (command == L"wav") return Wav(arg(2, L""), arg(3, L"default"));
  if (command == L"hold") return Hold(_wtof(arg(2, L"5").c_str()), arg(3, L""));
  Say("unknown command");
  return 2;
}
