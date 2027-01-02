#include "device_facts.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <cstdint>
#include <string>

#include "utils.h"

namespace {

std::string Words(const wchar_t* key, const wchar_t* name) {
  wchar_t value[256] = {};
  DWORD size = sizeof(value);
  if (::RegGetValueW(HKEY_LOCAL_MACHINE, key, name, RRF_RT_REG_SZ, nullptr,
                     value, &size) != ERROR_SUCCESS) {
    return "";
  }
  return Utf8FromUtf16(value);
}

int64_t MemoryMb() {
  ULONGLONG kilobytes = 0;
  if (::GetPhysicallyInstalledSystemMemory(&kilobytes)) {
    return static_cast<int64_t>(kilobytes / 1024);
  }
  // (Not known on some virtual computers: what Windows has of it.)
  MEMORYSTATUSEX memory = {};
  memory.dwLength = sizeof(memory);
  if (::GlobalMemoryStatusEx(&memory)) {
    return static_cast<int64_t>(memory.ullTotalPhys / (1024 * 1024));
  }
  return 0;
}

}  // namespace

DeviceFactsChannel::DeviceFactsChannel(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "sahub/device", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() != "facts") {
          result->NotImplemented();
          return;
        }
        const wchar_t* bios = L"HARDWARE\\DESCRIPTION\\System\\BIOS";
        flutter::EncodableMap facts;
        facts[flutter::EncodableValue("memory_mb")] =
            flutter::EncodableValue(MemoryMb());
        facts[flutter::EncodableValue("processor")] = flutter::EncodableValue(
            Words(L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                  L"ProcessorNameString"));
        facts[flutter::EncodableValue("maker")] =
            flutter::EncodableValue(Words(bios, L"SystemManufacturer"));
        facts[flutter::EncodableValue("model")] =
            flutter::EncodableValue(Words(bios, L"SystemProductName"));
        result->Success(flutter::EncodableValue(facts));
      });
}
