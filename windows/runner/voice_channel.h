#ifndef RUNNER_VOICE_CHANNEL_H_
#define RUNNER_VOICE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <sapi.h>
#include <winrt/base.h>

#include <memory>

// The `holdfast/voice` method channel: spoken directions, with the voice
// that comes with Windows. It needs no connection.
//
// Methods:
//   say (text) -> bool: starts speaking, cutting off the sentence before;
//                 false when this PC has no voice or nothing to play it on.
//   stop       -> null
class VoiceChannel {
 public:
  explicit VoiceChannel(flutter::BinaryMessenger* messenger);

 private:
  bool Say(const std::string& text);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // Made with the first sentence.
  winrt::com_ptr<ISpVoice> voice_;
};

#endif  // RUNNER_VOICE_CHANNEL_H_
