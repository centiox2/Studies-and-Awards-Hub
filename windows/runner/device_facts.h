#ifndef RUNNER_DEVICE_FACTS_H_
#define RUNNER_DEVICE_FACTS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// What this computer is: its memory, processor and model, for Insights and
// security › Devices. Dart asks once over "sahub/device"
// (lib/services/device_facts.dart).
class DeviceFactsChannel {
 public:
  explicit DeviceFactsChannel(flutter::BinaryMessenger* messenger);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_DEVICE_FACTS_H_
