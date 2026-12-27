// Shared by the Windows meeting check's tools (KAP-1009): sound devices by
// name, the default device, a tone, decoding a piece and finding a tone in it.
#pragma once

#include <windows.h>

#include <audioclient.h>
#include <audiopolicy.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmdeviceapi.h>
#include <psapi.h>
#include <wrl/client.h>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;

inline void Say(const std::string& line) {
  std::printf("%s\n", line.c_str());
  std::fflush(stdout);
}

inline std::string Narrow(const std::wstring& text) {
  if (text.empty()) return {};
  int size = WideCharToMultiByte(CP_UTF8, 0, text.data(), (int)text.size(),
                                 nullptr, 0, nullptr, nullptr);
  std::string out(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), (int)text.size(), out.data(),
                      size, nullptr, nullptr);
  return out;
}

inline std::wstring WideOf(const std::string& text) {
  if (text.empty()) return {};
  int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), (int)text.size(),
                                 nullptr, 0);
  std::wstring out(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), (int)text.size(), out.data(),
                      size);
  return out;
}

// PKEY_Device_FriendlyName, without linking what defines it.
inline const PROPERTYKEY kFriendlyName = {
    {0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}},
    14};

struct Endpoint {
  std::wstring id;
  std::wstring name;
  bool capture;
};

inline std::vector<Endpoint> Endpoints() {
  std::vector<Endpoint> all;
  ComPtr<IMMDeviceEnumerator> devices;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&devices)))) {
    return all;
  }
  for (EDataFlow flow : {eRender, eCapture}) {
    ComPtr<IMMDeviceCollection> collection;
    if (FAILED(devices->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE,
                                           &collection))) {
      continue;
    }
    UINT count = 0;
    collection->GetCount(&count);
    for (UINT i = 0; i < count; ++i) {
      ComPtr<IMMDevice> device;
      ComPtr<IPropertyStore> store;
      LPWSTR id = nullptr;
      if (FAILED(collection->Item(i, &device)) || FAILED(device->GetId(&id))) {
        continue;
      }
      Endpoint endpoint{id, L"", flow == eCapture};
      CoTaskMemFree(id);
      if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store))) {
        PROPVARIANT name;
        PropVariantInit(&name);
        if (SUCCEEDED(store->GetValue(kFriendlyName, &name)) &&
            name.vt == VT_LPWSTR) {
          endpoint.name = name.pwszVal;
        }
        PropVariantClear(&name);
      }
      all.push_back(endpoint);
    }
  }
  return all;
}

// Whether |part| names this endpoint: its id (as sound.ps1 passes, since
// Device Manager's names aren't the sound system's), or a part of its name
// exactly as written (so "CABLE Input" isn't "CABLE-A Input").
inline bool Names(const Endpoint& endpoint, const std::wstring& part) {
  return _wcsicmp(endpoint.id.c_str(), part.c_str()) == 0 ||
         endpoint.name.find(part) != std::wstring::npos;
}

// The active endpoint |part| names, of the given direction.
inline ComPtr<IMMDevice> DeviceNamed(const std::wstring& part, bool capture) {
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> device;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&devices)))) {
    return device;
  }
  if (part.empty() || part == L"default") {
    devices->GetDefaultAudioEndpoint(capture ? eCapture : eRender, eConsole,
                                     &device);
    return device;
  }
  for (const Endpoint& endpoint : Endpoints()) {
    if (endpoint.capture == capture && Names(endpoint, part)) {
      devices->GetDevice(endpoint.id.c_str(), &device);
      return device;
    }
  }
  return device;
}

// Windows' own way to set the default device, as Sound settings does: not in
// the SDK, but unchanged since Windows 7.
MIDL_INTERFACE("f8679f50-850a-41cf-9c72-430f290290c8")
IPolicyConfig : public IUnknown {
 public:
  virtual HRESULT STDMETHODCALLTYPE GetMixFormat(PCWSTR, WAVEFORMATEX**) = 0;
  virtual HRESULT STDMETHODCALLTYPE GetDeviceFormat(PCWSTR, INT,
                                                    WAVEFORMATEX**) = 0;
  virtual HRESULT STDMETHODCALLTYPE ResetDeviceFormat(PCWSTR) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetDeviceFormat(PCWSTR, WAVEFORMATEX*,
                                                    WAVEFORMATEX*) = 0;
  virtual HRESULT STDMETHODCALLTYPE GetProcessingPeriod(PCWSTR, INT, PINT64,
                                                        PINT64) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetProcessingPeriod(PCWSTR, PINT64) = 0;
  virtual HRESULT STDMETHODCALLTYPE GetShareMode(PCWSTR, void*) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetShareMode(PCWSTR, void*) = 0;
  virtual HRESULT STDMETHODCALLTYPE GetPropertyValue(PCWSTR, const PROPERTYKEY&,
                                                     PROPVARIANT*) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetPropertyValue(PCWSTR, const PROPERTYKEY&,
                                                     PROPVARIANT*) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetDefaultEndpoint(PCWSTR, ERole) = 0;
  virtual HRESULT STDMETHODCALLTYPE SetEndpointVisibility(PCWSTR, INT) = 0;
};

inline bool SetDefault(const std::wstring& part, bool capture) {
  static const CLSID kPolicyConfigClient = {
      0x870af99c, 0x171d, 0x4f9e, {0xaf, 0x0d, 0xe6, 0x3d, 0xf4, 0x0c, 0x2b, 0xc9}};
  ComPtr<IPolicyConfig> policy;
  if (FAILED(CoCreateInstance(kPolicyConfigClient, nullptr, CLSCTX_ALL,
                              __uuidof(IPolicyConfig), &policy))) {
    return false;
  }
  for (const Endpoint& endpoint : Endpoints()) {
    if (endpoint.capture != capture || !Names(endpoint, part)) {
      continue;
    }
    bool ok = true;
    for (ERole role : {eConsole, eMultimedia, eCommunications}) {
      ok = SUCCEEDED(policy->SetDefaultEndpoint(endpoint.id.c_str(), role)) && ok;
    }
    return ok;
  }
  return false;
}

// Decodes a piece (ADTS AAC) to mono floats with Media Foundation.
struct Heard {
  std::vector<float> samples;
  double rate = 0;
};

inline Heard Decode(const std::wstring& path) {
  Heard heard;
  ComPtr<IMFSourceReader> reader;
  if (FAILED(MFCreateSourceReaderFromURL(path.c_str(), nullptr, &reader))) {
    return heard;
  }
  ComPtr<IMFMediaType> pcm;
  MFCreateMediaType(&pcm);
  pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
  pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_Float);
  if (FAILED(reader->SetCurrentMediaType(
          (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, nullptr, pcm.Get()))) {
    return heard;
  }
  ComPtr<IMFMediaType> actual;
  reader->GetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM,
                              &actual);
  UINT32 channels = 1, rate = 0;
  actual->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels);
  actual->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate);
  heard.rate = rate;
  for (;;) {
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0,
                                  nullptr, &flags, nullptr, &sample))) {
      break;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!sample) continue;
    ComPtr<IMFMediaBuffer> buffer;
    sample->ConvertToContiguousBuffer(&buffer);
    BYTE* data = nullptr;
    DWORD length = 0;
    buffer->Lock(&data, nullptr, &length);
    const float* f = reinterpret_cast<const float*>(data);
    const size_t frames = length / sizeof(float) / channels;
    for (size_t i = 0; i < frames; ++i) heard.samples.push_back(f[i * channels]);
    buffer->Unlock();
  }
  return heard;
}

inline double Goertzel(const float* samples, size_t count, double rate,
                       double hertz) {
  if (count == 0) return 0;
  const double k = 2 * std::cos(2 * 3.14159265358979 * hertz / rate);
  double a = 0, b = 0;
  for (size_t i = 0; i < count; ++i) {
    const double c = samples[i] + k * a - b;
    b = a;
    a = c;
  }
  return std::sqrt(std::max(0.0, a * a + b * b - k * a * b)) / count;
}

// How loud |hertz| is between |from| and |to| seconds in.
inline double Loudness(const Heard& heard, double hertz, double from, double to) {
  const size_t start = (size_t)std::max(0.0, from * heard.rate);
  const size_t end = std::min(heard.samples.size(), (size_t)(to * heard.rate));
  if (end <= start) return 0;
  return Goertzel(heard.samples.data() + start, end - start, heard.rate, hertz);
}

// How long a track is silent of |hertz| from its start, in seconds.
inline double Leading(const Heard& heard, double hertz) {
  const double length = heard.rate > 0 ? heard.samples.size() / heard.rate : 0;
  for (double at = 0; at + 0.05 <= length; at += 0.05) {
    if (Loudness(heard, hertz, at, at + 0.05) > 0.02) return at;
  }
  return length;
}

// The ADTS frames in a file, and whether the last one is whole.
inline std::pair<int, bool> Frames(const std::wstring& path) {
  FILE* file = _wfopen(path.c_str(), L"rb");
  if (!file) return {0, false};
  std::vector<uint8_t> bytes;
  uint8_t chunk[65536];
  size_t got;
  while ((got = fread(chunk, 1, sizeof(chunk), file)) > 0) {
    bytes.insert(bytes.end(), chunk, chunk + got);
  }
  fclose(file);
  size_t at = 0;
  int frames = 0;
  while (at + 7 <= bytes.size()) {
    if (bytes[at] != 0xFF || (bytes[at + 1] & 0xF0) != 0xF0) return {frames, false};
    const size_t length = ((bytes[at + 3] & 3) << 11) | (bytes[at + 4] << 3) |
                          (bytes[at + 5] >> 5);
    if (length < 7 || at + length > bytes.size()) return {frames, false};
    at += length;
    ++frames;
  }
  return {frames, at == bytes.size()};
}
