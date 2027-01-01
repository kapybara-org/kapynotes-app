#include "talk_pcm.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>

#ifdef _WIN32
#include "talk_device.h"
#endif

void Check(bool ok, const char* what) {
  if (!ok) {
    std::fprintf(stderr, "FAILED: %s\n", what);
    std::exit(1);
  }
}

int main(int argc, char**) {
  TalkPcm pcm;
  TalkPcm::Bytes input(640, 23);
  std::vector<TalkPcm::Bytes> blocks;
  auto hear = [&](TalkPcm::Bytes b) { blocks.push_back(std::move(b)); };
  const TalkPcm::Bytes silent(640, 0);
  pcm.Capture(input.data(), 200, true, 0, hear);
  Check(blocks.empty(), "partial input waits");
  pcm.Capture(input.data(), 440, true, 10, hear);
  Check(blocks.size() == 1 && blocks.back() == input, "20 ms frame");

  int16_t out[960]{};
  pcm.Ring({1, 0, 255, 255});
  pcm.Render(out, 960, 0);
  Check(out[0] == 1 && out[959] == -1, "ring loops at original level");
  pcm.Capture(input.data(), 640, true, 20, hear);
  Check(blocks.back() == silent, "ring stays local");
  pcm.Played(0);
  pcm.Ring({});
  TalkPcm::Bytes voice(960 * 2, 0);
  for (size_t i = 0; i < voice.size(); i += 2) {
    voice[i] = 0x40;
    voice[i + 1] = 0x1f;
  }
  pcm.Play(0, voice);
  pcm.Render(out, 960, 500);
  Check(std::all_of(out, out + 960, [](int v) { return v == 8000; }),
        "voice level unchanged");
  pcm.Capture(input.data(), 640, true, 510, hear);
  Check(blocks.back() == input, "echo-cancelled interruption");
  pcm.Capture(input.data(), 640, false, 510, hear);
  Check(blocks.back() == silent, "no uncancelled echo");
  pcm.Played(480);
  pcm.Rewind();
  pcm.Render(out, 960, 520);
  Check(out[479] == 8000 && out[480] == 0, "new route resumes unheard half");
  pcm.Played(720);
  pcm.Rewind();
  Check(pcm.Stop(0) == 30, "stop excludes padding and silence");
  pcm.Play(0, voice);
  pcm.Render(out, 960, 560);
  Check(out[0] == 0 && pcm.Drained(), "no stale playback after stop");
  pcm.Capture(input.data(), 640, false, 650, hear);
  Check(blocks.back() == silent, "echo tail");
  pcm.Capture(input.data(), 640, false, 1100, hear);
  Check(blocks.back() == input, "fallback resumes");
  pcm.Play(1, voice);
  pcm.Play(2, voice);
  pcm.Stop(1);
  pcm.Render(out, 960, 1200);
  pcm.Played(0);
  Check(pcm.Stop(2) == 40, "stopping one turn preserves the next");
  pcm.Play(TalkPcm::kTone, voice);
  pcm.Render(out, 960, 1300);
  Check(out[0] == 8000 && !pcm.Drained(), "tone waits for the device");
  pcm.Played(0);
  Check(pcm.Drained(), "tone finished");
  pcm.Play(3, TalkPcm::Bytes(2 * TalkPcm::kOutputRate, 1));
  for (int i = 0; i < 25; ++i) pcm.Render(out, 960, 1500);
  pcm.Played(0);
  Check(pcm.Stop(3) == 500, "a lost route cannot accumulate stale speech");
#ifdef _WIN32
  ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  {
    TalkDevice device;
    if (argc == 1) {
      Check(FAILED(device.Open()), "no audio device before installing VB-CABLE");
    } else {
      Check(SUCCEEDED(device.Open()), "open VB-CABLE");
      int frames = 0;
      constexpr double hz = 600 * 2 * 3.141592653589793;
      TalkPcm::Bytes probe(960 * 2);
      for (int i = 0; i < 960; ++i) {
        const auto value = static_cast<int16_t>(
            8000 * std::sin(hz * i / TalkPcm::kOutputRate));
        std::memcpy(probe.data() + 2 * i, &value, sizeof(value));
      }
      uint64_t probeBlocks = 0;
      double peak = 0;
      const auto start = ::GetTickCount64();
      while (::GetTickCount64() - start < 3000) {
        if (::GetTickCount64() - start >= probeBlocks * 40) {
          device.pcm.Play(1, probe);
          ++probeBlocks;
        }
        device.Pump([&](TalkPcm::Bytes frame) {
          Check(frame.size() == 640, "device frame length");
          ++frames;
          if (frames < 60) return;
          double x = 0;
          double y = 0;
          for (int i = 0; i < 320; ++i) {
            int16_t value;
            std::memcpy(&value, frame.data() + 2 * i, sizeof(value));
            x += value * std::cos(hz * i / TalkPcm::kInputRate);
            y += value * std::sin(hz * i / TalkPcm::kInputRate);
          }
          peak = std::max(peak, std::hypot(x, y) / 160);
        });
        ::Sleep(5);
      }
      Check(frames >= 30, "live Windows capture");
      device.Flush();
      Check(device.pcm.Stop(1) > 2000, "live Windows playback");
      if (frames >= 60) {
        std::printf("600 Hz probe: 8000 out, %.1f peak back after warmup\n",
                    peak);
      }
      std::printf("%d frames, %s\n", frames, device.CancellingEcho()
                                                ? "Windows echo cancellation"
                                                : "guarded half-duplex");
    }
  }
  ::CoUninitialize();
#else
  (void)argc;
#endif
  std::puts("Call audio checks passed");
}
