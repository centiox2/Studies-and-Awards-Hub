#include "unlock.h"

#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <userconsentverifierinterop.h>
#include <windows.foundation.h>
#include <windows.security.credentials.ui.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>
#include <wrl/wrappers/corewrappers.h>

#include <utility>

namespace {

namespace foundation = ABI::Windows::Foundation;
namespace hello = ABI::Windows::Security::Credentials::UI;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Implements;
using Microsoft::WRL::RuntimeClassFlags;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr char kNo[] = "no";
constexpr char kYes[] = "yes";
constexpr char kCannot[] = "cannot";

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = ::MultiByteToWideChar(
      CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        out.data(), n);
  return out;
}

const char* Said(hello::UserConsentVerifierAvailability a) {
  switch (a) {
    case hello::UserConsentVerifierAvailability_Available:
    case hello::UserConsentVerifierAvailability_DeviceBusy:
      return kYes;
    default:
      return kNo;
  }
}

const char* Said(hello::UserConsentVerificationResult r) {
  switch (r) {
    case hello::UserConsentVerificationResult_Verified:
      return kYes;
    case hello::UserConsentVerificationResult_DeviceBusy:
    case hello::UserConsentVerificationResult_RetriesExhausted:
    case hello::UserConsentVerificationResult_Canceled:
      return kNo;
    default:
      return kCannot;
  }
}

// Keeps what |operation| ends with in |answers| and tells |window|. The
// channel itself isn't used here: it may have gone by then.
template <typename T>
bool TellWhenDone(foundation::IAsyncOperation<T>* operation, HWND window,
                  WPARAM request,
                  std::shared_ptr<UnlockChannel::Answers> answers) {
  using Handler = foundation::IAsyncOperationCompletedHandler<T>;
  const auto done =
      Callback<Implements<RuntimeClassFlags<ClassicCom>, Handler, FtmBase>>(
          [window, request, answers](foundation::IAsyncOperation<T>* op,
                            foundation::AsyncStatus status) -> HRESULT {
            T value{};
            const char* answer = kCannot;
            if (status == foundation::AsyncStatus::Completed &&
                SUCCEEDED(op->GetResults(&value))) {
              answer = Said(value);
            }
            {
              const std::lock_guard<std::mutex> hold(answers->lock);
              answers->said[request] = answer;
            }
            ::PostMessageW(window, UnlockChannel::kAnswered, request, 0);
            return S_OK;
          });
  return done && SUCCEEDED(operation->put_Completed(done.Get()));
}

template <typename T>
bool Factory(ComPtr<T>* factory) {
  return SUCCEEDED(::RoGetActivationFactory(
      HStringReference(
          RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier)
          .Get(),
      IID_PPV_ARGS(factory->ReleaseAndGetAddressOf())));
}

}  // namespace

UnlockChannel::UnlockChannel(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "sahub/unlock", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<Result> result) {
        const WPARAM request = ++last_request_;
        const bool ask = call.method_name() == "ask";
        if (!ask && call.method_name() != "available") {
          result->NotImplemented();
          return;
        }
        std::wstring title;
        if (ask) {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            const auto found = args->find(flutter::EncodableValue("title"));
            if (found != args->end()) {
              const auto* text = std::get_if<std::string>(&found->second);
              if (text != nullptr) title = Widen(*text);
            }
          }
        }
        if (ask ? StartAsk(request, title) : StartAvailable(request)) {
          waiting_[request] = std::move(result);
        } else {
          result->Success(flutter::EncodableValue(ask ? "cannot" : "no"));
        }
      });
}

UnlockChannel::~UnlockChannel() { channel_->SetMethodCallHandler(nullptr); }

bool UnlockChannel::StartAvailable(WPARAM request) {
  ComPtr<hello::IUserConsentVerifierStatics> verifier;
  ComPtr<foundation::IAsyncOperation<hello::UserConsentVerifierAvailability>>
      operation;
  return Factory(&verifier) &&
         SUCCEEDED(verifier->CheckAvailabilityAsync(&operation)) &&
         TellWhenDone(operation.Get(), window_, request, answers_);
}

bool UnlockChannel::StartAsk(WPARAM request, const std::wstring& title) {
  using Operation =
      foundation::IAsyncOperation<hello::UserConsentVerificationResult>;
  ComPtr<IUserConsentVerifierInterop> verifier;
  ComPtr<Operation> operation;
  return Factory(&verifier) &&
         SUCCEEDED(verifier->RequestVerificationForWindowAsync(
             window_,
             HStringReference(title.c_str(),
                              static_cast<unsigned int>(title.size()))
                 .Get(),
             IID_PPV_ARGS(&operation))) &&
         TellWhenDone(operation.Get(), window_, request, answers_);
}

void UnlockChannel::Answered(WPARAM request) {
  const char* answer = nullptr;
  {
    const std::lock_guard<std::mutex> hold(answers_->lock);
    const auto said = answers_->said.find(request);
    if (said == answers_->said.end()) return;
    answer = said->second;
    answers_->said.erase(said);
  }
  const auto found = waiting_.find(request);
  if (found == waiting_.end()) return;
  const auto result = std::move(found->second);
  waiting_.erase(found);
  result->Success(flutter::EncodableValue(answer));
}
