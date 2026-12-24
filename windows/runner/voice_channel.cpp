#include "voice_channel.h"

#include <flutter/standard_method_codec.h>

#include <string>

VoiceChannel::VoiceChannel(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "holdfast/voice",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "say") {
      const auto* text = std::get_if<std::string>(call.arguments());
      result->Success(flutter::EncodableValue(text != nullptr && Say(*text)));
    } else if (call.method_name() == "stop") {
      if (voice_) {
        voice_->Speak(nullptr, SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

bool VoiceChannel::Say(const std::string& text) {
  if (!voice_ && FAILED(::CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL,
                                           IID_PPV_ARGS(voice_.put())))) {
    return false;
  }
  // Street names are read as they are, never as markup.
  return SUCCEEDED(voice_->Speak(winrt::to_hstring(text).c_str(),
                                 SPF_ASYNC | SPF_PURGEBEFORESPEAK | SPF_IS_NOT_XML,
                                 nullptr));
}
