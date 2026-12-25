#include "voice_channel.h"

#include <flutter/standard_method_codec.h>
#include <mmsystem.h>

#include <string>
#include <utility>

VoiceChannel::VoiceChannel(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "holdfast/voice",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const std::string& method = call.method_name();
    if (method == "say" || method == "sayNext") {
      const auto* text = std::get_if<std::string>(call.arguments());
      result->Success(flutter::EncodableValue(
          text != nullptr && Say(*text, method == "sayNext")));
    } else if (method == "play") {
      const auto* sound = std::get_if<std::vector<uint8_t>>(call.arguments());
      result->Success(
          flutter::EncodableValue(sound != nullptr && Play(*sound)));
    } else if (method == "stop") {
      if (voice_) {
        voice_->Speak(nullptr, SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
      }
      Silence();
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

VoiceChannel::~VoiceChannel() { Silence(); }

bool VoiceChannel::Say(const std::string& text, bool after) {
  if (!voice_ && FAILED(::CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL,
                                           IID_PPV_ARGS(voice_.put())))) {
    return false;
  }
  // Street names are read as they are, never as markup.
  const DWORD how =
      SPF_ASYNC | SPF_IS_NOT_XML | (after ? 0 : SPF_PURGEBEFORESPEAK);
  return SUCCEEDED(
      voice_->Speak(winrt::to_hstring(text).c_str(), how, nullptr));
}

bool VoiceChannel::Play(std::vector<uint8_t> sound) {
  // Windows reads the one before from our memory until it is told to stop.
  Silence();
  sound_ = std::move(sound);
  return ::PlaySoundW(reinterpret_cast<LPCWSTR>(sound_.data()), nullptr,
                      SND_MEMORY | SND_ASYNC | SND_NODEFAULT) != FALSE;
}

void VoiceChannel::Silence() { ::PlaySoundW(nullptr, nullptr, 0); }
