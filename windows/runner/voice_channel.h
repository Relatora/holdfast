#ifndef RUNNER_VOICE_CHANNEL_H_
#define RUNNER_VOICE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <sapi.h>
#include <winrt/base.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// The `holdfast/voice` method channel: spoken directions, with the voice
// that comes with Windows, and short sounds in their place. It needs no
// connection.
//
// Methods:
//   say (text) -> bool: starts speaking, cutting off the sentence before;
//                 false when this PC has no voice or nothing to play it on.
//   sayNext (text) -> bool: the same, after the sentence before
//   play (WAV file) -> bool: starts a sound, cutting off the one before
//   stop       -> null
class VoiceChannel {
 public:
  explicit VoiceChannel(flutter::BinaryMessenger* messenger);
  ~VoiceChannel();

 private:
  bool Say(const std::string& text, bool after);
  bool Play(std::vector<uint8_t> sound);
  void Silence();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // Made with the first sentence.
  winrt::com_ptr<ISpVoice> voice_;

  // What is playing now: it is read from here while it does.
  std::vector<uint8_t> sound_;
};

#endif  // RUNNER_VOICE_CHANNEL_H_
