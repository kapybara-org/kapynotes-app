#ifndef RUNNER_TALK_DEVICE_H_
#define RUNNER_TALK_DEVICE_H_

#include <windows.h>

#include <memory>

#include "talk_pcm.h"

class TalkDevice {
 public:
  TalkDevice();
  ~TalkDevice();
  HRESULT Open();
  bool CancellingEcho() const;
  void Pump(const TalkPcm::Heard& heard);
  void Flush();
  void Finish(const TalkPcm::Bytes& tone);
  TalkPcm pcm;

 private:
  class Route;
  std::unique_ptr<Route> route_;
  uint64_t retry_at_ = 0;
};

#endif
