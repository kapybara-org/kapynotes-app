#ifndef RUNNER_TALK_PCM_H_
#define RUNNER_TALK_PCM_H_

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <vector>

class TalkPcm {
 public:
  using Bytes = std::vector<uint8_t>;
  using Heard = std::function<void(Bytes)>;
  static constexpr int kTone = 0x7fffffff;
  static constexpr int kInputRate = 16000;
  static constexpr int kOutputRate = 24000;

  void Play(int turn, const Bytes& pcm) {
    if (turn == stopped_) return;
    for (size_t i = 0; i + 1 < pcm.size(); i += 2) {
      pending_.push_back({turn, Sample(pcm, i)});
    }
    while (pending_.size() > kOutputRate / 2) pending_.pop_front();
  }

  void Ring(Bytes pcm) {
    ring_ = std::move(pcm);
    ring_at_ = 0;
  }

  void Render(int16_t* out, size_t count, uint64_t now) {
    for (size_t i = 0; i < count; ++i) {
      Frame frame{-1, 0};
      if (!pending_.empty()) {
        frame = pending_.front();
        pending_.pop_front();
        quiet_after_ = now + 500;
      }
      int mixed = frame.sample;
      if (ring_.size() >= 2) {
        mixed += Sample(ring_, ring_at_);
        ring_at_ = (ring_at_ + 2) % (ring_.size() & ~size_t{1});
        ring_after_ = now + 300;
      }
      out[i] = static_cast<int16_t>(std::clamp(mixed, -32768, 32767));
      submitted_.push_back(frame);
    }
  }

  void Played(size_t padding) {
    while (submitted_.size() > padding) {
      const int turn = submitted_.front().turn;
      if (turn >= 0) ++played_[turn];
      submitted_.pop_front();
    }
  }

  void Rewind() {
    while (!submitted_.empty()) {
      const auto frame = submitted_.back();
      if (frame.turn >= 0) pending_.push_front(frame);
      submitted_.pop_back();
    }
  }

  int Stop(int turn) {
    stopped_ = turn;
    pending_.erase(std::remove_if(pending_.begin(), pending_.end(),
                                  [turn](Frame f) { return f.turn == turn; }),
                   pending_.end());
    const int ms = played_[turn] / (kOutputRate / 1000);
    played_.erase(turn);
    return ms;
  }

  bool Drained() const {
    return pending_.empty() &&
           std::none_of(submitted_.begin(), submitted_.end(),
                        [](Frame f) { return f.turn >= 0; });
  }

  void ResetInput(uint64_t now) {
    input_.clear();
    ring_after_ = now + 300;
  }

  void Capture(const uint8_t* bytes, size_t size, bool aec, uint64_t now,
               const Heard& heard) {
    const bool block = !bytes || now < ring_after_ ||
                       (!aec && (now < quiet_after_ || !Drained()));
    constexpr size_t frame = kInputRate / 50 * 2;
    while (size > 0) {
      const size_t take = std::min(size, frame - input_.size());
      if (block) {
        input_.insert(input_.end(), take, 0);
      } else {
        input_.insert(input_.end(), bytes, bytes + take);
        bytes += take;
      }
      size -= take;
      if (input_.size() == frame) {
        heard(std::move(input_));
        input_.clear();
      }
    }
  }

 private:
  struct Frame {
    int turn;
    int16_t sample;
  };
  static int16_t Sample(const Bytes& bytes, size_t index) {
    int16_t value;
    std::memcpy(&value, bytes.data() + index, sizeof(value));
    return value;
  }
  std::deque<Frame> pending_;
  std::deque<Frame> submitted_;
  std::map<int, int> played_;
  int stopped_ = -1;
  Bytes ring_;
  size_t ring_at_ = 0;
  uint64_t ring_after_ = 0;
  uint64_t quiet_after_ = 0;
  Bytes input_;
};

#endif
