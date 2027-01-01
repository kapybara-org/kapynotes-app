#include "talk_device.h"

#include <audioclient.h>
#include <dmo.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <uuids.h>
#include <wmcodecdsp.h>
#include <wrl/implements.h>

#include <atomic>

using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;

namespace {

class Changes final
    : public RuntimeClass<RuntimeClassFlags<ClassicCom>, IMMNotificationClient> {
 public:
  std::atomic<bool> changed{false};
  HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow, ERole role,
                                                    LPCWSTR) override {
    if (role == eCommunications) changed = true;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override {
    changed = true;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR,
                                                   const PROPERTYKEY) override {
    return S_OK;
  }
};

class Samples final
    : public RuntimeClass<RuntimeClassFlags<ClassicCom>, IMediaBuffer> {
 public:
  BYTE data[8192]{};
  DWORD length = 0;
  HRESULT STDMETHODCALLTYPE SetLength(DWORD size) override {
    if (size > sizeof(data)) return E_INVALIDARG;
    length = size;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetMaxLength(DWORD* size) override {
    *size = sizeof(data);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetBufferAndLength(BYTE** buffer,
                                               DWORD* size) override {
    if (buffer) *buffer = data;
    if (size) *size = length;
    return S_OK;
  }
};

WAVEFORMATEX Mono(DWORD rate) {
  return {WAVE_FORMAT_PCM, 1, rate, rate * 2, 2, 16, 0};
}

int DeviceIndex(IMMDeviceEnumerator* devices, EDataFlow flow,
                IMMDevice* endpoint) {
  ComPtr<IMMDeviceCollection> active;
  UINT count = 0;
  LPWSTR target = nullptr;
  if (FAILED(devices->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &active)) ||
      FAILED(active->GetCount(&count)) || FAILED(endpoint->GetId(&target))) {
    return -1;
  }
  int index = -1;
  for (UINT i = 0; i < count; ++i) {
    ComPtr<IMMDevice> device;
    LPWSTR id = nullptr;
    if (SUCCEEDED(active->Item(i, &device)) && SUCCEEDED(device->GetId(&id))) {
      if (::wcscmp(id, target) == 0) index = static_cast<int>(i);
      ::CoTaskMemFree(id);
      if (index >= 0) break;
    }
  }
  ::CoTaskMemFree(target);
  return index;
}

HRESULT StartClient(IMMDevice* device, DWORD rate, IAudioClient** client) {
  HRESULT hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                reinterpret_cast<void**>(client));
  if (FAILED(hr)) return hr;
  ComPtr<IAudioClient2> properties;
  if (SUCCEEDED((*client)->QueryInterface(IID_PPV_ARGS(&properties)))) {
    AudioClientProperties call{};
    call.cbSize = sizeof(call);
    call.eCategory = AudioCategory_Communications;
    properties->SetClientProperties(&call);
  }
  auto format = Mono(rate);
  return (*client)->Initialize(AUDCLNT_SHAREMODE_SHARED,
                               AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                   AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                               400000, 0, &format, nullptr);
}

HRESULT StartEchoCapture(int input, int output, IMediaObject** capture) {
  if (input < 0 || output < 0) return E_FAIL;
  ComPtr<IMediaObject> dsp;
  ComPtr<IPropertyStore> props;
  HRESULT hr = ::CoCreateInstance(CLSID_CWMAudioAEC, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dsp));
  if (FAILED(hr) || FAILED(hr = dsp.As(&props))) return hr;
  PROPVARIANT value{};
  value.vt = VT_I4;
  value.lVal = SINGLE_CHANNEL_AEC;
  if (FAILED(hr = props->SetValue(MFPKEY_WMAAECMA_SYSTEM_MODE, value))) {
    return hr;
  }
  value.lVal = MAKELONG(input, output);
  if (FAILED(hr = props->SetValue(MFPKEY_WMAAECMA_DEVICE_INDEXES, value))) {
    return hr;
  }
  auto format = Mono(TalkPcm::kInputRate);
  DMO_MEDIA_TYPE type{};
  type.majortype = MEDIATYPE_Audio;
  type.subtype = MEDIASUBTYPE_PCM;
  type.bFixedSizeSamples = TRUE;
  type.lSampleSize = format.nBlockAlign;
  type.formattype = FORMAT_WaveFormatEx;
  type.cbFormat = sizeof(format);
  type.pbFormat = reinterpret_cast<BYTE*>(&format);
  if (FAILED(hr = dsp->SetOutputType(0, &type, 0)) ||
      FAILED(hr = dsp->AllocateStreamingResources())) {
    return hr;
  }
  *capture = dsp.Detach();
  return S_OK;
}

}  // namespace

class TalkDevice::Route {
 public:
  ~Route() {
    if (devices_) devices_->UnregisterEndpointNotificationCallback(watch_.Get());
    StopInput();
    if (output_) output_->Stop();
  }

  HRESULT Start() {
    HRESULT hr = ::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                    CLSCTX_ALL, IID_PPV_ARGS(&devices_));
    ComPtr<IMMDevice> speaker;
    if (FAILED(hr) ||
        FAILED(hr = devices_->RegisterEndpointNotificationCallback(watch_.Get())) ||
        FAILED(hr = devices_->GetDefaultAudioEndpoint(eCapture, eCommunications, &mic_)) ||
        FAILED(hr = devices_->GetDefaultAudioEndpoint(eRender, eCommunications, &speaker)) ||
        FAILED(hr = StartClient(speaker.Get(), TalkPcm::kOutputRate, &output_)) ||
        FAILED(hr = output_->GetService(IID_PPV_ARGS(&render_))) ||
        FAILED(hr = output_->GetBufferSize(&capacity_)) ||
        FAILED(hr = output_->Start())) {
      return hr;
    }
    hr = StartEchoCapture(DeviceIndex(devices_.Get(), eCapture, mic_.Get()),
                          DeviceIndex(devices_.Get(), eRender, speaker.Get()),
                          &echo_);
    last_data_ = ::GetTickCount64();
    return SUCCEEDED(hr) || hr == E_ACCESSDENIED ? hr : HalfDuplex();
  }

  void StopInput() {
    if (echo_) echo_->FreeStreamingResources();
    echo_.Reset();
    if (input_) input_->Stop();
    capture_.Reset();
    input_.Reset();
  }

  bool CancellingEcho() const { return echo_ != nullptr; }

  bool Flush(TalkPcm& pcm) {
    UINT32 padding;
    if (FAILED(output_->Stop())) return false;
    if (SUCCEEDED(output_->GetCurrentPadding(&padding))) pcm.Played(padding);
    pcm.Rewind();
    return SUCCEEDED(output_->Reset()) && SUCCEEDED(output_->Start());
  }

  bool Render(TalkPcm& pcm) {
    UINT32 padding;
    if (watch_->changed || FAILED(output_->GetCurrentPadding(&padding))) {
      return false;
    }
    pcm.Played(padding);
    if (padding >= capacity_) return true;
    const UINT32 count = capacity_ - padding;
    BYTE* data = nullptr;
    if (FAILED(render_->GetBuffer(count, &data))) return false;
    pcm.Render(reinterpret_cast<int16_t*>(data), count, ::GetTickCount64());
    return SUCCEEDED(render_->ReleaseBuffer(count, 0));
  }

  bool Read(TalkPcm& pcm, const TalkPcm::Heard& heard) {
    const uint64_t now = ::GetTickCount64();
    while (echo_) {
      DMO_OUTPUT_DATA_BUFFER out{};
      out.pBuffer = samples_.Get();
      samples_->length = 0;
      DWORD status = 0;
      const HRESULT hr = echo_->ProcessOutput(0, 1, &out, &status);
      if (SUCCEEDED(hr) && samples_->length > 0) {
        last_data_ = now;
        pcm.Capture(samples_->data, samples_->length, true, now, heard);
        if (out.dwStatus & DMO_OUTPUT_DATA_BUFFERF_INCOMPLETE) continue;
        return true;
      }
      if (hr == E_ACCESSDENIED) return false;
      if (SUCCEEDED(hr) && now - last_data_ < 1500) return true;
      pcm.ResetInput(now);
      return SUCCEEDED(HalfDuplex());
    }
    for (;;) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      const HRESULT hr = capture_->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
      if (hr == AUDCLNT_S_BUFFER_EMPTY) return true;
      if (FAILED(hr)) return false;
      if (flags & AUDCLNT_BUFFERFLAGS_SILENT) data = nullptr;
      pcm.Capture(data, frames * 2, false, now, heard);
      if (FAILED(capture_->ReleaseBuffer(frames))) return false;
    }
  }

 private:
  HRESULT HalfDuplex() {
    StopInput();
    HRESULT hr = StartClient(mic_.Get(), TalkPcm::kInputRate, &input_);
    if (FAILED(hr) || FAILED(hr = input_->GetService(IID_PPV_ARGS(&capture_)))) {
      return hr;
    }
    return input_->Start();
  }

  ComPtr<Changes> watch_ = Make<Changes>();
  ComPtr<IMMDeviceEnumerator> devices_;
  ComPtr<IMMDevice> mic_;
  ComPtr<IAudioClient> output_;
  ComPtr<IAudioRenderClient> render_;
  UINT32 capacity_ = 0;
  ComPtr<IMediaObject> echo_;
  ComPtr<Samples> samples_ = Make<Samples>();
  uint64_t last_data_ = 0;
  ComPtr<IAudioClient> input_;
  ComPtr<IAudioCaptureClient> capture_;
};

TalkDevice::TalkDevice() = default;
TalkDevice::~TalkDevice() = default;

HRESULT TalkDevice::Open() {
  route_.reset();
  pcm.Rewind();
  auto next = std::make_unique<Route>();
  const HRESULT hr = next->Start();
  const auto now = ::GetTickCount64();
  if (SUCCEEDED(hr)) {
    route_ = std::move(next);
    opened_at_ = now;
  } else {
    retry_at_ = now + 500;
  }
  pcm.ResetInput(now);
  return hr;
}

bool TalkDevice::CancellingEcho() const {
  return route_ && route_->CancellingEcho();
}

void TalkDevice::DropRoute() {
  const auto now = ::GetTickCount64();
  retry_at_ = now - opened_at_ < 1000 ? now + 500 : now;
  route_.reset();
  pcm.Rewind();
}

void TalkDevice::Pump(const TalkPcm::Heard& heard) {
  if (!route_ && ::GetTickCount64() >= retry_at_) Open();
  if (route_ && (!route_->Render(pcm) || !route_->Read(pcm, heard))) {
    DropRoute();
  }
}

void TalkDevice::Flush() {
  if (route_ && !route_->Flush(pcm)) return DropRoute();
  pcm.Rewind();
}

void TalkDevice::Finish(const TalkPcm::Bytes& tone) {
  if (!route_ || tone.empty()) return;
  route_->StopInput();
  Flush();
  pcm = TalkPcm();
  pcm.Play(TalkPcm::kTone, tone);
  const auto deadline = ::GetTickCount64() + 1000;
  while (route_ && ::GetTickCount64() < deadline && route_->Render(pcm) &&
         !pcm.Drained()) {
    ::Sleep(5);
  }
}
