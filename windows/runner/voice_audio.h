#pragma once

#include <windows.h>
#include <mmsystem.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <array>
#include <vector>

// Poll completed Wave API buffers from the platform channel. Drivers own the
// prepared memory until reset/unprepare, so keep every block at a stable address.
class VoiceAudio {
  using Value = flutter::EncodableValue;
  using Bytes = std::vector<uint8_t>;
  struct Block {
    WAVEHDR header{};
    std::array<char, 960> data{};  // 20 ms, mono PCM16 at 24 kHz
    void Init() {
      header = {};
      header.lpData = data.data();
      header.dwBufferLength = static_cast<DWORD>(data.size());
    }
  };

 public:
  ~VoiceAudio() { Close(); }

  void Register(flutter::BinaryMessenger* messenger) {
    flutter::MethodChannel<Value> channel(messenger, "qingxu/voice",
                                         &flutter::StandardMethodCodec::GetInstance());
    channel.SetMethodCallHandler([this](const auto& call, auto result) {
      const auto& method = call.method_name();
      if (method == "permission") {
        result->Success(Value(true));  // Windows checks access in waveInOpen.
        return;
      }
      if (method == "stop") {
        Close();
        result->Success();
        return;
      }
      if (method == "start" && Start()) {
        result->Success();
        return;
      }
      if (mic_ && speaker_) {
        if (method == "read") {
          Bytes data;
          if (Read(data)) {
            result->Success(Value(data));
            return;
          }
        } else if (method == "write" && call.arguments()) {
          if (auto data = std::get_if<Bytes>(call.arguments())) {
            int count = Write(*data);
            if (count >= 0) {
              result->Success(Value(count));
              return;
            }
          }
        } else if (method == "flush" && !waveOutReset(speaker_)) {
          result->Success();
          return;
        }
      }
      Close();
      result->Error("audio", "Audio device unavailable");
    });
  }

  void Close() {
    if (mic_) {
      waveInReset(mic_);
      for (auto& block : input_) {
        waveInUnprepareHeader(mic_, &block.header, sizeof(WAVEHDR));
      }
      waveInClose(mic_);
      mic_ = nullptr;
    }
    if (speaker_) {
      waveOutReset(speaker_);
      for (auto& block : output_) {
        waveOutUnprepareHeader(speaker_, &block.header, sizeof(WAVEHDR));
      }
      waveOutClose(speaker_);
      speaker_ = nullptr;
    }
  }

 private:
  bool Start() {
    Close();
    cursor_ = 0;
    WAVEFORMATEX pcm{WAVE_FORMAT_PCM, 1, 24000, 48000, 2, 16, 0};
    if (waveInOpen(&mic_, WAVE_MAPPER, &pcm, 0, 0, CALLBACK_NULL) ||
        waveOutOpen(&speaker_, WAVE_MAPPER, &pcm, 0, 0, CALLBACK_NULL)) {
      return false;
    }
    for (auto& block : input_) {
      block.Init();
      if (waveInPrepareHeader(mic_, &block.header, sizeof(WAVEHDR)) ||
          waveInAddBuffer(mic_, &block.header, sizeof(WAVEHDR))) return false;
    }
    for (auto& block : output_) {
      block.Init();
      if (waveOutPrepareHeader(speaker_, &block.header, sizeof(WAVEHDR))) return false;
    }
    return waveInStart(mic_) == MMSYSERR_NOERROR;
  }

  bool Read(Bytes& data) {
    for (size_t i = 0; i < input_.size(); ++i) {
      auto& header = input_[cursor_].header;
      if (!(header.dwFlags & WHDR_DONE)) break;
      data.insert(data.end(), header.lpData, header.lpData + header.dwBytesRecorded);
      if (waveInAddBuffer(mic_, &header, sizeof(WAVEHDR))) return false;
      cursor_ = (cursor_ + 1) % input_.size();
    }
    return true;
  }

  int Write(const Bytes& data) {
    size_t offset = 0;
    for (auto& block : output_) {
      if (offset == data.size()) break;
      auto& header = block.header;
      if (header.dwFlags & WHDR_INQUEUE) continue;
      const auto count = std::min(data.size() - offset, block.data.size());
      memcpy(header.lpData, data.data() + offset, count);
      header.dwBufferLength = static_cast<DWORD>(count);
      if (waveOutWrite(speaker_, &header, sizeof(WAVEHDR))) return -1;
      offset += count;
    }
    return static_cast<int>(offset);
  }

  HWAVEIN mic_ = nullptr;
  HWAVEOUT speaker_ = nullptr;
  std::array<Block, 12> input_{};
  std::array<Block, 5> output_{};
  size_t cursor_ = 0;
};
