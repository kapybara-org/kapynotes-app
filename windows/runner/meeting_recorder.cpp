#include "meeting_recorder.h"

#include <appmodel.h>
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mfapi.h>
#include <mferror.h>
#include <mftransform.h>
#include <mmdeviceapi.h>
#include <powrprof.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <optional>
#include <vector>

#include "call_watcher.h"

using Microsoft::WRL::ComPtr;

namespace {

constexpr uint64_t kHundredNs = 10000000;
// How long a rebuilt call capture has to work before a later failure may
// rebuild it again.
constexpr uint64_t kCallHealedAfter = 60 * kHundredNs;

// Buffers a capture holds between reads: long enough that a busy PC holding
// the recorder's thread up for a second loses nothing.
constexpr REFERENCE_TIME kCaptureBuffer = 2 * kHundredNs;

// The performance counter in 100 ns units: the clock WASAPI stamps each
// captured packet with.
uint64_t Now100ns() {
  LARGE_INTEGER count, frequency;
  ::QueryPerformanceCounter(&count);
  ::QueryPerformanceFrequency(&frequency);
  const uint64_t whole = count.QuadPart / frequency.QuadPart;
  const uint64_t part = count.QuadPart % frequency.QuadPart;
  return whole * kHundredNs + part * kHundredNs / frequency.QuadPart;
}

DWORD WindowsBuild() {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  auto get = reinterpret_cast<RtlGetVersionFn>(
      ::GetProcAddress(::GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
  OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  if (!get || get(&info) != 0) return 0;
  return info.dwBuildNumber;
}

bool HasSound(const int16_t* samples, size_t count) {
  for (size_t i = 0; i < count; ++i) {
    if (samples[i] != 0) return true;
  }
  return false;
}

double Rms(const int16_t* samples, size_t count) {
  if (count == 0) return 0;
  double sum = 0;
  for (size_t i = 0; i < count; ++i) {
    const double value = samples[i] / 32768.0;
    sum += value * value;
  }
  return std::sqrt(sum / count);
}

// One track's piece on disk: AAC-LC, 48 kHz mono, 96 kbps, as ADTS, from
// Media Foundation's AAC encoder, which takes no lower rate or bit rate.
class AacTrackWriter {
 public:
  static std::unique_ptr<AacTrackWriter> Create(const std::wstring& path) {
    std::unique_ptr<AacTrackWriter> writer(new AacTrackWriter(path));
    if (!writer->Open()) {
      writer->Close();
      ::DeleteFileW(path.c_str());
      return nullptr;
    }
    return writer;
  }

  ~AacTrackWriter() { Close(); }

  // Samples handed to the encoder so far.
  int64_t frames_written() const { return frames_written_; }

  bool Write(const int16_t* samples, size_t count) {
    while (count > 0) {
      const size_t chunk = std::min<size_t>(count, 4800);
      if (!Feed(samples, chunk)) return false;
      samples += chunk;
      count -= chunk;
    }
    return true;
  }

  // |count| samples of silence, for a stretch a capture gave nothing for.
  bool WriteSilence(int64_t count) {
    if (count <= 0) return true;
    const std::vector<int16_t> zeros(4800, 0);
    while (count > 0) {
      const size_t chunk = static_cast<size_t>(std::min<int64_t>(count, 4800));
      if (!Feed(zeros.data(), chunk)) return false;
      count -= static_cast<int64_t>(chunk);
    }
    return true;
  }

  // Writes out what the encoder still holds and closes the file.
  void Close() {
    if (encoder_ && file_ && !failed_) {
      encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
      encoder_->ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0);
      Pull();
    }
    encoder_.Reset();
    if (file_) {
      ::FlushFileBuffers(file_);
      ::CloseHandle(file_);
      file_ = nullptr;
    }
  }

  // A piece that never got a frame.
  void RemoveIfEmpty() {
    WIN32_FILE_ATTRIBUTE_DATA data{};
    if (::GetFileAttributesExW(path_.c_str(), GetFileExInfoStandard, &data) &&
        data.nFileSizeHigh == 0 && data.nFileSizeLow < 7) {
      ::DeleteFileW(path_.c_str());
    }
  }

 private:
  explicit AacTrackWriter(std::wstring path) : path_(std::move(path)) {}

  bool Open() {
    file_ = ::CreateFileW(path_.c_str(), GENERIC_WRITE,
                          FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                          CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file_ == INVALID_HANDLE_VALUE) {
      file_ = nullptr;
      return false;
    }
    if (FAILED(::CoCreateInstance(CLSID_AACMFTEncoder, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&encoder_)))) {
      return false;
    }
    const UINT32 rate = MeetingRecorder::kSampleRate;
    ComPtr<IMFMediaType> pcm;
    ComPtr<IMFMediaType> aac;
    if (FAILED(::MFCreateMediaType(&pcm)) ||
        FAILED(::MFCreateMediaType(&aac))) {
      return false;
    }
    pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
    pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
    pcm->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    pcm->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
    pcm->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
    pcm->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 2);
    pcm->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate * 2);
    aac->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
    aac->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
    aac->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    aac->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
    aac->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
    aac->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 12000);
    // Raw frames: each gets its ADTS header here.
    aac->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0);
    aac->SetUINT32(MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, 0x29);
    bool typed = SUCCEEDED(encoder_->SetInputType(0, pcm.Get(), 0)) &&
                 SUCCEEDED(encoder_->SetOutputType(0, aac.Get(), 0));
    if (!typed) {
      typed = SUCCEEDED(encoder_->SetOutputType(0, aac.Get(), 0)) &&
              SUCCEEDED(encoder_->SetInputType(0, pcm.Get(), 0));
    }
    if (!typed) return false;
    MFT_OUTPUT_STREAM_INFO info{};
    if (SUCCEEDED(encoder_->GetOutputStreamInfo(0, &info))) {
      output_size_ = std::max<DWORD>(info.cbSize, 2048);
    }
    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
    return true;
  }

  bool Feed(const int16_t* samples, size_t count) {
    if (!encoder_ || failed_) return false;
    const DWORD bytes = static_cast<DWORD>(count * sizeof(int16_t));
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFSample> sample;
    BYTE* data = nullptr;
    if (FAILED(::MFCreateMemoryBuffer(bytes, &buffer)) ||
        FAILED(buffer->Lock(&data, nullptr, nullptr))) {
      return Failed();
    }
    memcpy(data, samples, bytes);
    buffer->Unlock();
    buffer->SetCurrentLength(bytes);
    if (FAILED(::MFCreateSample(&sample)) ||
        FAILED(sample->AddBuffer(buffer.Get()))) {
      return Failed();
    }
    const int64_t rate = MeetingRecorder::kSampleRate;
    sample->SetSampleTime(frames_written_ * kHundredNs / rate);
    sample->SetSampleDuration(static_cast<int64_t>(count) * kHundredNs / rate);
    HRESULT hr = encoder_->ProcessInput(0, sample.Get(), 0);
    if (hr == MF_E_NOTACCEPTING) {
      if (!Pull()) return false;
      hr = encoder_->ProcessInput(0, sample.Get(), 0);
    }
    if (FAILED(hr)) return Failed();
    frames_written_ += static_cast<int64_t>(count);
    return Pull();
  }

  // Takes every frame the encoder has ready and writes it.
  bool Pull() {
    for (;;) {
      ComPtr<IMFSample> sample;
      ComPtr<IMFMediaBuffer> buffer;
      if (FAILED(::MFCreateSample(&sample)) ||
          FAILED(::MFCreateMemoryBuffer(output_size_, &buffer)) ||
          FAILED(sample->AddBuffer(buffer.Get()))) {
        return Failed();
      }
      MFT_OUTPUT_DATA_BUFFER out{};
      out.dwStreamID = 0;
      out.pSample = sample.Get();
      DWORD status = 0;
      const HRESULT hr = encoder_->ProcessOutput(0, 1, &out, &status);
      if (out.pEvents) out.pEvents->Release();
      if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
      if (FAILED(hr)) return Failed();
      BYTE* data = nullptr;
      DWORD length = 0;
      if (FAILED(buffer->Lock(&data, nullptr, &length))) return Failed();
      const bool written = length == 0 || WriteFrame(data, length);
      buffer->Unlock();
      if (!written) return false;
    }
  }

  bool WriteFrame(const BYTE* payload, DWORD size) {
    const DWORD length = size + 7;
    if (length >= (1u << 13)) return true;
    // AAC-LC, 48 kHz (index 3), one channel.
    BYTE frame[7 + 8192];
    frame[0] = 0xFF;
    frame[1] = 0xF1;
    frame[2] = (1 << 6) | (3 << 2);
    frame[3] = static_cast<BYTE>((1 << 6) | (length >> 11));
    frame[4] = static_cast<BYTE>((length >> 3) & 0xFF);
    frame[5] = static_cast<BYTE>(((length & 7) << 5) | 0x1F);
    frame[6] = 0xFC;
    memcpy(frame + 7, payload, size);
    DWORD written = 0;
    if (!::WriteFile(file_, frame, length, &written, nullptr) ||
        written != length) {
      return Failed();
    }
    return true;
  }

  bool Failed() {
    failed_ = true;
    return false;
  }

  std::wstring path_;
  HANDLE file_ = nullptr;
  ComPtr<IMFTransform> encoder_;
  DWORD output_size_ = 2048;
  int64_t frames_written_ = 0;
  bool failed_ = false;
};

// Process loopback is activated asynchronously; this waits for it.
class ActivationDone
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          Microsoft::WRL::FtmBase, IActivateAudioInterfaceCompletionHandler> {
 public:
  ActivationDone() { done = ::CreateEventW(nullptr, TRUE, FALSE, nullptr); }
  ~ActivationDone() override { ::CloseHandle(done); }

  STDMETHOD(ActivateCompleted)
  (IActivateAudioInterfaceAsyncOperation* operation) override {
    HRESULT activated = E_FAIL;
    ComPtr<IUnknown> unknown;
    if (SUCCEEDED(operation->GetActivateResult(&activated, &unknown)) &&
        SUCCEEDED(activated) && unknown) {
      unknown.As(&client);
    }
    result = activated;
    ::SetEvent(done);
    return S_OK;
  }

  HANDLE done = nullptr;
  HRESULT result = E_FAIL;
  ComPtr<IAudioClient> client;
};

using Take = std::function<void(const int16_t* samples, size_t count,
                                uint64_t at, bool silent)>;

// One capture through WASAPI, event-driven, in shared mode, converted by
// Windows to 48 kHz 16-bit PCM and here to mono.
class Capture {
 public:
  // The default microphone. On failure |error| is microphoneRefused,
  // noMicrophone or microphoneStart.
  static std::unique_ptr<Capture> Microphone(std::string* error) {
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                  CLSCTX_ALL, IID_PPV_ARGS(&devices)))) {
      *error = "microphoneStart";
      return nullptr;
    }
    const HRESULT found =
        devices->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
    if (FAILED(found) || !device) {
      *error = "noMicrophone";
      return nullptr;
    }
    HRESULT hr = E_FAIL;
    for (int channels : {1, 2}) {
      ComPtr<IAudioClient> client;
      hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                            reinterpret_cast<void**>(client.GetAddressOf()));
      if (FAILED(hr)) break;
      std::unique_ptr<Capture> capture(new Capture());
      hr = capture->Begin(client.Get(),
                          AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                              AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                          channels);
      if (SUCCEEDED(hr)) return capture;
      if (hr == E_ACCESSDENIED) break;
    }
    *error = hr == E_ACCESSDENIED ? "microphoneRefused" : "microphoneStart";
    return nullptr;
  }

  // Everything every process plays but |excluded_tree|'s. Null where this
  // Windows has no process loopback or it fails.
  static std::unique_ptr<Capture> Loopback(DWORD excluded_tree) {
    AUDIOCLIENT_ACTIVATION_PARAMS params{};
    params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    params.ProcessLoopbackParams.TargetProcessId = excluded_tree;
    params.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT activation{};
    activation.vt = VT_BLOB;
    activation.blob.cbSize = sizeof(params);
    activation.blob.pBlobData = reinterpret_cast<BYTE*>(&params);
    auto done = Microsoft::WRL::Make<ActivationDone>();
    ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
    if (!done ||
        FAILED(::ActivateAudioInterfaceAsync(
            VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient),
            &activation, done.Get(), &operation))) {
      return nullptr;
    }
    if (::WaitForSingleObject(done->done, 5000) != WAIT_OBJECT_0 ||
        FAILED(done->result) || !done->client) {
      return nullptr;
    }
    std::unique_ptr<Capture> capture(new Capture());
    if (FAILED(capture->Begin(
            done->client.Get(),
            AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM,
            2))) {
      return nullptr;
    }
    return capture;
  }

  ~Capture() {
    {
      wchar_t path[MAX_PATH];
      ::GetTempPathW(MAX_PATH, path);
      wcscat_s(path, L"kapy-meeting-debug.txt");
      FILE* f = nullptr;
      if (_wfopen_s(&f, path, L"a") == 0 && f) {
        fprintf(f, "capture %d ch: packets %llu silent %llu zero %llu low %llu gaps %llu\n",
                channels_, debug_packets_, debug_silent_, debug_zero_, debug_low_, debug_gaps_);
        fclose(f);
      }
    }
    Stop();
    if (event_) ::CloseHandle(event_);
  }

  HANDLE event() const { return event_; }

  // Hands every waiting packet to |take|, mono, with the time its first
  // sample was captured. False once the device has gone.
  bool Drain(const Take& take) {
    if (!capture_) return false;
    for (;;) {
      UINT32 next = 0;
      if (FAILED(capture_->GetNextPacketSize(&next))) return false;
      if (next == 0) return true;
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      UINT64 position = 0;
      UINT64 qpc = 0;
      const HRESULT hr =
          capture_->GetBuffer(&data, &frames, &flags, &position, &qpc);
      if (hr == AUDCLNT_S_BUFFER_EMPTY) return true;
      if (FAILED(hr)) return false;
      const uint64_t length = static_cast<uint64_t>(frames) * kHundredNs /
                              MeetingRecorder::kSampleRate;
      const uint64_t at = qpc != 0 ? qpc : Now100ns() - length;
      const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
      mono_.assign(frames, 0);
      if (!silent && data) {
        const int16_t* in = reinterpret_cast<const int16_t*>(data);
        for (UINT32 i = 0; i < frames; ++i) {
          int sum = 0;
          for (int c = 0; c < channels_; ++c) sum += in[i * channels_ + c];
          mono_[i] = static_cast<int16_t>(sum / channels_);
        }
      }
      capture_->ReleaseBuffer(frames);
      // DEBUG (win-check only)
      ++debug_packets_;
      if (silent) ++debug_silent_;
      if (flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) ++debug_gaps_;
      {
        int peak = 0;
        for (UINT32 i = 0; i < frames; ++i) peak = std::max(peak, std::abs((int)mono_[i]));
        if (!silent && peak < 400) ++debug_low_;
        if (peak == 0) ++debug_zero_;
      }
      if (frames > 0) take(mono_.data(), frames, at, silent);
    }
  }

  void Stop() {
    if (client_ && started_) client_->Stop();
    started_ = false;
  }

 private:
  Capture() { event_ = ::CreateEventW(nullptr, FALSE, FALSE, nullptr); }

  HRESULT Begin(IAudioClient* client, DWORD flags, int channels) {
    WAVEFORMATEX format{};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = static_cast<WORD>(channels);
    format.nSamplesPerSec = MeetingRecorder::kSampleRate;
    format.wBitsPerSample = 16;
    format.nBlockAlign = static_cast<WORD>(2 * channels);
    format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
    HRESULT hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                    flags | AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                    kCaptureBuffer, 0, &format, nullptr);
    if (FAILED(hr)) return hr;
    if (FAILED(hr = client->SetEventHandle(event_))) return hr;
    if (FAILED(hr = client->GetService(IID_PPV_ARGS(&capture_)))) return hr;
    if (FAILED(hr = client->Start())) return hr;
    client_ = client;
    channels_ = channels;
    started_ = true;
    return S_OK;
  }

  ComPtr<IAudioClient> client_;
  ComPtr<IAudioCaptureClient> capture_;
  HANDLE event_ = nullptr;
  int channels_ = 1;
  bool started_ = false;
  std::vector<int16_t> mono_;
  unsigned long long debug_packets_ = 0, debug_silent_ = 0, debug_zero_ = 0,
                     debug_low_ = 0, debug_gaps_ = 0;
};

// What one capture gave: a copy, mono, and when its first sample was
// captured.
struct Packet {
  std::vector<int16_t> samples;
  uint64_t at = 0;
  bool silent = false;
};

// Reads a capture on a thread of its own and keeps what it reads for the
// recorder's thread, so a recorder held up by a slow disk or a busy PC only
// writes late: WASAPI's buffer, which process loopback keeps short, never
// overflows while it waits.
class CaptureWorker {
 public:
  CaptureWorker(std::unique_ptr<Capture> capture, HANDLE ready)
      : capture_(std::move(capture)), ready_(ready) {
    thread_ = std::thread([this] { Loop(); });
  }

  ~CaptureWorker() { Finish(); }

  // What was read since the last call.
  std::deque<Packet> Take() {
    std::lock_guard<std::mutex> lock(mutex_);
    std::deque<Packet> taken;
    taken.swap(packets_);
    return taken;
  }

  // The device went away.
  bool failed() const { return failed_; }

  // Stops reading after taking what the capture still holds, and stops the
  // capture.
  void Finish() {
    if (!thread_.joinable()) return;
    stop_ = true;
    thread_.join();
    if (!failed_)
      capture_->Drain([this](const int16_t* s, size_t n, uint64_t at,
                             bool silent) { Keep(s, n, at, silent); });
    capture_->Stop();
  }

 private:
  void Loop() {
    ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    while (!stop_) {
      ::WaitForSingleObject(capture_->event(), 100);
      if (stop_) break;
      const bool read =
          capture_->Drain([this](const int16_t* s, size_t n, uint64_t at,
                                 bool silent) { Keep(s, n, at, silent); });
      if (!read) {
        failed_ = true;
        ::SetEvent(ready_);
        break;
      }
    }
    ::CoUninitialize();
  }

  void Keep(const int16_t* samples, size_t count, uint64_t at, bool silent) {
    Packet packet;
    packet.samples.assign(samples, samples + count);
    packet.at = at;
    packet.silent = silent;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      packets_.push_back(std::move(packet));
    }
    ::SetEvent(ready_);
  }

  std::unique_ptr<Capture> capture_;
  HANDLE ready_;
  std::thread thread_;
  std::atomic<bool> stop_{false};
  std::atomic<bool> failed_{false};
  std::mutex mutex_;
  std::deque<Packet> packets_;
};

// Headphones in or out, a new default microphone or speakers.
class DeviceWatch : public IMMNotificationClient {
 public:
  explicit DeviceWatch(std::function<void()> changed)
      : changed_(std::move(changed)) {}

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --references_;
    if (left == 0) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IMMNotificationClient)) {
      *out = static_cast<IMMNotificationClient*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow, ERole role,
                                                   LPCWSTR) override {
    if (role == eConsole) changed_();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override {
    changed_();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR,
                                                   const PROPERTYKEY) override {
    return S_OK;
  }

 private:
  virtual ~DeviceWatch() = default;
  std::function<void()> changed_;
  std::atomic<ULONG> references_{1};
};

bool DeniedAt(HKEY root, const wchar_t* key) {
  wchar_t value[16] = {};
  DWORD size = sizeof(value);
  if (::RegGetValueW(root, key, L"Value", RRF_RT_REG_SZ, nullptr, value,
                     &size) != ERROR_SUCCESS) {
    return false;
  }
  return _wcsicmp(value, L"Deny") == 0;
}

}  // namespace

int64_t FreeBytesAt(const std::wstring& path) {
  ULARGE_INTEGER available{};
  if (!::GetDiskFreeSpaceExW(path.c_str(), &available, nullptr, nullptr)) {
    return INT64_MAX;
  }
  return static_cast<int64_t>(available.QuadPart);
}

bool MicrophoneRefusedByWindows() {
  constexpr wchar_t kStore[] =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager"
      L"\\ConsentStore\\microphone";
  constexpr wchar_t kDesktop[] =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager"
      L"\\ConsentStore\\microphone\\NonPackaged";
  if (DeniedAt(HKEY_LOCAL_MACHINE, kStore) ||
      DeniedAt(HKEY_CURRENT_USER, kStore)) {
    return true;
  }
  // The Microsoft Store build has a switch of its own, under its package
  // family name; the installer's build is a desktop app.
  wchar_t family[PACKAGE_FAMILY_NAME_MAX_LENGTH + 1] = {};
  UINT32 length = PACKAGE_FAMILY_NAME_MAX_LENGTH + 1;
  if (::GetCurrentPackageFamilyName(&length, family) == ERROR_SUCCESS) {
    const std::wstring own = std::wstring(kStore) + L"\\" + family;
    return DeniedAt(HKEY_CURRENT_USER, own.c_str());
  }
  return DeniedAt(HKEY_CURRENT_USER, kDesktop);
}

bool MeetingRecorder::HearsCalls() { return WindowsBuild() >= 20348; }

// Everything the recorder's thread owns.
class MeetingRecorder::State {
 public:
  State(MeetingRecorder* owner, EventHandler on_event, DWORD excluded,
        HANDLE ready)
      : on_event_(std::move(on_event)), excluded_(excluded), ready_(ready) {
    if (SUCCEEDED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                     CLSCTX_ALL, IID_PPV_ARGS(&devices_)))) {
      watch_ = new DeviceWatch([owner] {
        owner->Post([owner] { owner->state_->DevicesChanged(); });
      });
      devices_->RegisterEndpointNotificationCallback(watch_);
    }
  }

  ~State() {
    End(std::nullopt);
    if (devices_ && watch_)
      devices_->UnregisterEndpointNotificationCallback(watch_);
    if (watch_) watch_->Release();
  }

  void Start(const std::wstring& folder, const StartDone& done) {
    if (!folder_.empty()) return done("busy");
    if (FreeBytesAt(folder) < kReserveBytes) return done("noSpace");
    if (MicrophoneRefusedByWindows()) return done("microphoneRefused");
    folder_ = folder;
    started_at_ = Now100ns();
    index_ = 0;
    paused_ = false;
    asleep_ = false;
    call_wanted_ = HearsCalls();
    call_heard_ = false;
    call_rebuilt_ = false;
    silent_for_ = 0;
    silent_reported_ = false;
    pending_end_.reset();
    const std::string error = OpenPiece();
    if (!error.empty()) {
      ClosePiece();
      folder_.clear();
      return done(error);
    }
    next_health_ = Now100ns() + kHundredNs;
    done("");
  }

  void Pause() {
    if (folder_.empty() || paused_) return;
    if (!asleep_) ClosePiece();
    paused_ = true;
  }

  void Resume() {
    if (folder_.empty() || !paused_) return;
    paused_ = false;
    if (!asleep_) Reopen();
  }

  void FallAsleep() {
    if (folder_.empty() || asleep_) return;
    if (!paused_) ClosePiece();
    asleep_ = true;
  }

  void WakeUp() {
    if (folder_.empty() || !asleep_) return;
    asleep_ = false;
    if (!paused_) Reopen();
  }

  // Stopped by the person: what was waiting to end it (a full disk, a write
  // that failed) is still said.
  void Stop() {
    std::optional<MeetingEvent> event = pending_end_;
    pending_end_.reset();
    End(event);
  }

  // Ends the recording, closing every piece, and reports |event| if any.
  void End(std::optional<MeetingEvent> event) {
    if (folder_.empty()) return;
    ClosePiece();
    folder_.clear();
    if (event) on_event_(*event);
  }

  // A device change: a new piece rebuilds both captures once the system has
  // settled.
  void DevicesChanged() {
    if (folder_.empty() || paused_ || asleep_) return;
    roll_at_ = Now100ns() + kHundredNs / 2;
  }

  DWORD Timeout() const { return folder_.empty() ? INFINITE : 100; }

  // Writes what both captures read and runs whatever is due.
  void Pump() {
    if (folder_.empty()) return;
    WriteTaken();
    if (room_ && room_->failed()) {
      if (roll_at_ == 0) roll_at_ = Now100ns() + kHundredNs / 2;
    }
    if (call_ && call_->failed()) {
      // Rebuilt once in a new piece, then given up.
      if (call_rebuilt_) {
        LoseCall();
      } else if (roll_at_ == 0) {
        call_rebuilt_ = true;
        call_rebuilt_at_ = Now100ns();
        roll_at_ = call_rebuilt_at_ + kHundredNs / 2;
      }
    } else if (call_rebuilt_ && call_ &&
               Now100ns() - call_rebuilt_at_ > kCallHealedAfter) {
      // A rebuild that held: a failure hours later gets its own.
      call_rebuilt_ = false;
    }
    if (pending_end_) {
      MeetingEvent event = *pending_end_;
      pending_end_.reset();
      return End(event);
    }
    const uint64_t now = Now100ns();
    if (roll_at_ != 0 && now >= roll_at_) {
      roll_at_ = 0;
      if (!paused_ && !asleep_) Reopen();
      if (folder_.empty()) return;
    }
    if (now >= next_health_) {
      next_health_ = now + kHundredNs;
      CheckHealth();
    }
  }

 private:
  void WriteTaken() {
    if (room_) {
      for (const Packet& p : room_->Take()) {
        Write(false, p.samples.data(), p.samples.size(), p.at, p.silent);
      }
    }
    if (call_) {
      for (const Packet& p : call_->Take()) {
        Write(true, p.samples.data(), p.samples.size(), p.at, p.silent);
      }
    }
  }

  std::wstring PiecePath(const wchar_t* track) const {
    wchar_t name[32];
    swprintf(name, 32, L"\\%s-%03d.aac", track, index_);
    return folder_ + name;
  }

  std::string OpenPiece() {
    ++index_;
    piece_started_ = Now100ns();
    room_writer_ = AacTrackWriter::Create(PiecePath(L"room"));
    if (!room_writer_) return "createFile";
    std::string error;
    auto microphone = Capture::Microphone(&error);
    if (!microphone) return error;
    room_ = std::make_unique<CaptureWorker>(std::move(microphone), ready_);
    if (call_wanted_) StartCall();
    MeetingEvent segment{MeetingEvent::Type::kSegment};
    segment.index = index_;
    segment.at = static_cast<double>(Now100ns() - started_at_) / kHundredNs;
    on_event_(segment);
    return "";
  }

  void StartCall() {
    call_writer_ = AacTrackWriter::Create(PiecePath(L"call"));
    if (!call_writer_) return LoseCall();
    auto loopback = Capture::Loopback(excluded_);
    if (!loopback) return LoseCall();
    call_ = std::make_unique<CaptureWorker>(std::move(loopback), ready_);
  }

  void LoseCall() {
    call_.reset();
    if (call_writer_) {
      call_writer_->Close();
      call_writer_->RemoveIfEmpty();
      call_writer_.reset();
    }
    if (!call_wanted_) return;
    call_wanted_ = false;
    on_event_(MeetingEvent{MeetingEvent::Type::kCallSoundLost});
  }

  // Stops both captures, after taking what they already hold, and closes
  // both pieces, the shorter track filled out with silence to the longer.
  void ClosePiece() {
    roll_at_ = 0;
    if (room_) room_->Finish();
    if (call_) call_->Finish();
    WriteTaken();
    room_.reset();
    call_.reset();
    if (room_writer_ && call_writer_) {
      const int64_t length = std::max(room_writer_->frames_written(),
                                      call_writer_->frames_written());
      room_writer_->WriteSilence(length - room_writer_->frames_written());
      call_writer_->WriteSilence(length - call_writer_->frames_written());
    }
    if (room_writer_) room_writer_->Close();
    room_writer_.reset();
    if (call_writer_) call_writer_->Close();
    call_writer_.reset();
  }

  void Reopen() {
    ClosePiece();
    const std::string error = OpenPiece();
    if (!error.empty()) {
      MeetingEvent failed{MeetingEvent::Type::kFailed};
      failed.code = "reopen";
      End(failed);
    }
  }

  void Write(bool call, const int16_t* samples, size_t count, uint64_t at,
             bool silent) {
    AacTrackWriter* writer = call ? call_writer_.get() : room_writer_.get();
    if (!writer || folder_.empty() || pending_end_) return;
    if (call && !call_heard_ && !silent && HasSound(samples, count)) {
      call_heard_ = true;
      silent_for_ = 0;
      if (silent_reported_) {
        silent_reported_ = false;
        MeetingEvent heard{MeetingEvent::Type::kCallSilent};
        heard.silent = false;
        on_event_(heard);
      }
    }
    const int64_t due = at > piece_started_
                            ? static_cast<int64_t>((at - piece_started_) *
                                                   kSampleRate / kHundredNs)
                            : 0;
    bool ok = true;
    if (due - writer->frames_written() > kLagLimit) {
      ok = writer->WriteSilence(due - writer->frames_written());
    }
    ok = ok && writer->Write(samples, count);
    if (!ok) {
      // Ended once the captures are done being read.
      MeetingEvent end{FreeBytesAt(folder_) < kReserveBytes
                           ? MeetingEvent::Type::kDiskFull
                           : MeetingEvent::Type::kFailed};
      end.code = "writeFailed";
      pending_end_ = end;
      return;
    }
    NoteLevel(samples, count);
  }

  void NoteLevel(const int16_t* samples, size_t count) {
    loudest_ = std::max(loudest_, Rms(samples, count));
    const uint64_t now = Now100ns();
    if (now - level_sent_ < kHundredNs * 12 / 100) return;
    level_sent_ = now;
    MeetingEvent level{MeetingEvent::Type::kLevel};
    level.level = loudest_;
    on_event_(level);
    loudest_ = 0;
  }

  void CheckHealth() {
    if (FreeBytesAt(folder_) < kReserveBytes) {
      return End(MeetingEvent{MeetingEvent::Type::kDiskFull});
    }
    CheckCall();
  }

  void CheckCall() {
    if (!call_wanted_ || !call_writer_ || paused_ || asleep_ || call_heard_ ||
        silent_reported_) {
      return;
    }
    if (!OtherAppsPlaying(excluded_)) {
      silent_for_ = 0;
      return;
    }
    if (++silent_for_ >= kCallSilenceLimit) {
      silent_reported_ = true;
      MeetingEvent silence{MeetingEvent::Type::kCallSilent};
      silence.silent = true;
      on_event_(silence);
    }
  }

  EventHandler on_event_;
  DWORD excluded_;
  ComPtr<IMMDeviceEnumerator> devices_;
  DeviceWatch* watch_ = nullptr;

  std::wstring folder_;
  uint64_t started_at_ = 0;
  uint64_t piece_started_ = 0;
  int index_ = 0;
  bool paused_ = false;
  bool asleep_ = false;
  HANDLE ready_;
  std::unique_ptr<CaptureWorker> room_;
  std::unique_ptr<CaptureWorker> call_;
  std::unique_ptr<AacTrackWriter> room_writer_;
  std::unique_ptr<AacTrackWriter> call_writer_;
  bool call_wanted_ = false;
  bool call_heard_ = false;
  bool call_rebuilt_ = false;
  uint64_t call_rebuilt_at_ = 0;
  int silent_for_ = 0;
  bool silent_reported_ = false;
  uint64_t roll_at_ = 0;
  uint64_t next_health_ = 0;
  std::optional<MeetingEvent> pending_end_;
  double loudest_ = 0;
  uint64_t level_sent_ = 0;
};

namespace {

ULONG CALLBACK OnPower(PVOID context, ULONG type, PVOID) {
  auto* recorder = static_cast<MeetingRecorder*>(context);
  if (type == PBT_APMSUSPEND) {
    // Synchronously, so the pieces are closed before the PC sleeps.
    recorder->Sleep();
  } else if (type == PBT_APMRESUMEAUTOMATIC || type == PBT_APMRESUMESUSPEND) {
    recorder->Wake();
  }
  return 0;
}

}  // namespace

MeetingRecorder::MeetingRecorder(EventHandler on_event, DWORD excluded_tree) {
  wake_ = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  std::mutex started;
  std::condition_variable ready;
  bool up = false;
  thread_ = std::thread([&, on_event = std::move(on_event)]() mutable {
    ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ::MFStartup(MF_VERSION, MFSTARTUP_LITE);
    thread_id_ = ::GetCurrentThreadId();
    state_ = std::make_unique<State>(this, std::move(on_event), excluded_tree,
                                     wake_);
    {
      std::lock_guard<std::mutex> lock(started);
      up = true;
      ready.notify_one();
    }
    Loop();
    state_.reset();
    ::MFShutdown();
    ::CoUninitialize();
  });
  std::unique_lock<std::mutex> lock(started);
  ready.wait(lock, [&] { return up; });
  DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS power{OnPower, this};
  HPOWERNOTIFY handle = nullptr;
  if (::PowerRegisterSuspendResumeNotification(DEVICE_NOTIFY_CALLBACK, &power,
                                               &handle) == ERROR_SUCCESS) {
    power_ = handle;
  }
}

MeetingRecorder::~MeetingRecorder() {
  if (power_) {
    ::PowerUnregisterSuspendResumeNotification(
        static_cast<HPOWERNOTIFY>(power_));
  }
  RunSync([this] { state_->End(std::nullopt); });
  {
    std::lock_guard<std::mutex> lock(mutex_);
    quitting_ = true;
  }
  ::SetEvent(wake_);
  thread_.join();
  ::CloseHandle(wake_);
}

void MeetingRecorder::Start(const std::wstring& folder, StartDone done) {
  Post([this, folder, done = std::move(done)] { state_->Start(folder, done); });
}

void MeetingRecorder::Pause(std::function<void()> done) {
  Post([this, done = std::move(done)] {
    state_->Pause();
    done();
  });
}

void MeetingRecorder::Resume(std::function<void()> done) {
  Post([this, done = std::move(done)] {
    state_->Resume();
    done();
  });
}

void MeetingRecorder::Stop(std::function<void()> done) {
  Post([this, done = std::move(done)] {
    state_->Stop();
    done();
  });
}

void MeetingRecorder::Sleep() {
  RunSync([this] { state_->FallAsleep(); });
}

void MeetingRecorder::Wake() {
  Post([this] { state_->WakeUp(); });
}

void MeetingRecorder::Hold(DWORD ms) {
  Post([ms] { ::Sleep(ms); });
}

void MeetingRecorder::RunSync(std::function<void()> task) {
  if (::GetCurrentThreadId() == thread_id_) return task();
  HANDLE done = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  Post([&task, done] {
    task();
    ::SetEvent(done);
  });
  ::WaitForSingleObject(done, INFINITE);
  ::CloseHandle(done);
}

void MeetingRecorder::Post(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    tasks_.push_back(std::move(task));
  }
  ::SetEvent(wake_);
}

void MeetingRecorder::Loop() {
  for (;;) {
    std::deque<std::function<void()>> tasks;
    bool quit;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      tasks.swap(tasks_);
      quit = quitting_;
    }
    for (auto& task : tasks) task();
    if (quit) return;
    ::WaitForSingleObject(wake_, state_->Timeout());
    state_->Pump();
  }
}
