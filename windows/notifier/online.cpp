#include "online.h"

#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>

namespace online {

namespace {

using winrt::Windows::Data::Json::JsonObject;
using winrt::Windows::Data::Json::JsonValue;
using winrt::Windows::Data::Json::JsonValueType;

struct Closer {
  void operator()(void* h) const { ::WinHttpCloseHandle(h); }
};
using Handle = std::unique_ptr<void, Closer>;

#ifndef FLUTTER_VERSION
#define FLUTTER_VERSION "0.0.0"
#endif

struct Address {
  std::wstring host;
  INTERNET_PORT port = 0;
  bool secure = true;
};

// Only https (or this computer itself, which the checks use).
std::optional<Address> Parse(const std::wstring& url) {
  URL_COMPONENTS parts = {};
  parts.dwStructSize = sizeof(parts);
  parts.dwHostNameLength = static_cast<DWORD>(-1);
  parts.dwUrlPathLength = static_cast<DWORD>(-1);
  if (!::WinHttpCrackUrl(url.c_str(), 0, 0, &parts)) {
    return std::nullopt;
  }
  Address a;
  a.host.assign(parts.lpszHostName, parts.dwHostNameLength);
  a.port = parts.nPort;
  a.secure = parts.nScheme == INTERNET_SCHEME_HTTPS;
  if (!a.secure && a.host != L"127.0.0.1") {
    return std::nullopt;
  }
  return a;
}

Handle Session() {
  Handle s(::WinHttpOpen(L"SAHubNotifier",
                         WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                         WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0));
  if (s) {
    ::WinHttpSetTimeouts(s.get(), 10000, 15000, 15000, 30000);
  }
  return s;
}

std::string Utf8(const std::wstring& text) {
  return winrt::to_string(text);
}

// Parts of the public key could only be letters, digits and . _ -; anything
// else would not belong in a header or an address.
bool Plain(const std::wstring& text) {
  for (const wchar_t c : text) {
    if (!((c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z') ||
          (c >= L'0' && c <= L'9') || c == L'.' || c == L'_' || c == L'-')) {
      return false;
    }
  }
  return !text.empty();
}

constexpr size_t kMaxAnswer = 256 * 1024;

}  // namespace

std::optional<News> Ask(const store::Account& account,
                        std::optional<uint64_t> after,
                        const std::wstring& todos_at) {
  const auto address = Parse(account.url);
  if (!address || !Plain(account.apikey)) {
    return std::nullopt;
  }
  JsonObject question;
  question.Insert(L"p_key", JsonValue::CreateStringValue(account.key));
  if (after) {
    question.Insert(L"p_after", JsonValue::CreateNumberValue(
                                    static_cast<double>(*after)));
  }
  if (!todos_at.empty()) {
    question.Insert(L"p_todos_after", JsonValue::CreateStringValue(todos_at));
  }
  question.Insert(L"p_version", JsonValue::CreateStringValue(
                                    winrt::to_hstring(FLUTTER_VERSION)));
  const std::string body = winrt::to_string(question.Stringify());

  const Handle session = Session();
  if (!session) {
    return std::nullopt;
  }
  const Handle connection(::WinHttpConnect(
      session.get(), address->host.c_str(), address->port, 0));
  if (!connection) {
    return std::nullopt;
  }
  const Handle request(::WinHttpOpenRequest(
      connection.get(), L"POST", L"/rest/v1/rpc/agent_news", nullptr,
      WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
      address->secure ? WINHTTP_FLAG_SECURE : 0));
  if (!request) {
    return std::nullopt;
  }
  // Never sent on to another address.
  DWORD never = WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
  ::WinHttpSetOption(request.get(), WINHTTP_OPTION_REDIRECT_POLICY, &never,
                     sizeof(never));
  const std::wstring headers =
      L"Content-Type: application/json\r\napikey: " + account.apikey;
  if (!::WinHttpSendRequest(
          request.get(), headers.c_str(), static_cast<DWORD>(headers.size()),
          const_cast<char*>(body.data()), static_cast<DWORD>(body.size()),
          static_cast<DWORD>(body.size()), 0) ||
      !::WinHttpReceiveResponse(request.get(), nullptr)) {
    return std::nullopt;
  }
  DWORD status = 0;
  DWORD size = sizeof(status);
  if (!::WinHttpQueryHeaders(
          request.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
          WINHTTP_HEADER_NAME_BY_INDEX, &status, &size,
          WINHTTP_NO_HEADER_INDEX) ||
      status != 200) {
    return std::nullopt;
  }
  std::string answer;
  char piece[4096];
  DWORD read = 0;
  while (::WinHttpReadData(request.get(), piece, sizeof(piece), &read)) {
    if (read == 0) {
      break;
    }
    answer.append(piece, read);
    if (answer.size() > kMaxAnswer) {
      return std::nullopt;
    }
  }
  try {
    const auto json = JsonObject::Parse(winrt::to_hstring(answer));
    News news;
    news.ok = json.GetNamedBoolean(L"ok");
    if (!news.ok) {
      return news;
    }
    news.latest = static_cast<uint64_t>(json.GetNamedNumber(L"latest"));
    news.todos_at = json.GetNamedString(L"todos_at");
    for (const auto& item : json.GetNamedArray(L"show")) {
      const auto o = item.GetObject();
      Toast t{o.GetNamedString(L"tag").c_str(),
              o.GetNamedString(L"title").c_str(),
              o.GetNamedString(L"body").c_str(),
              o.GetNamedString(L"link").c_str()};
      // To-do reminders are switched off on this computer.
      if (!account.todos && t.link == L"sahub://page/todo") {
        continue;
      }
      // A click opens the app, never anything else.
      if (t.link.rfind(L"sahub://", 0) == 0 && news.show.size() < 5) {
        news.show.push_back(std::move(t));
      }
    }
    const auto next = json.GetNamedValue(L"next_todo");
    if (next.ValueType() == JsonValueType::Number && next.GetNumber() >= 0) {
      news.next_todo = static_cast<uint32_t>(next.GetNumber());
    }
    return news;
  } catch (const winrt::hresult_error&) {
    return std::nullopt;
  }
}

Bell::Bell()
    : rang_(::CreateEventW(nullptr, FALSE, FALSE, nullptr)),
      changed_(::CreateEventW(nullptr, FALSE, FALSE, nullptr)) {}

Bell::~Bell() {
  Close();
  ::CloseHandle(rang_);
  ::CloseHandle(changed_);
}

void Bell::Open(const store::Account& account) {
  Close();
  closing_ = false;
  running_ = true;
  heard_ = ::GetTickCount64();
  thread_ = std::thread([this, account] {
    try {
      Run(account);
    } catch (...) {
      // Counts as a lost connection.
    }
    up_ = false;
    running_ = false;
    ::SetEvent(changed_);
  });
}

void Bell::Close() {
  {
    const std::lock_guard<std::mutex> lock(sending_);
    closing_ = true;
    // (Ends what the thread is waiting for.)
    if (request_ != nullptr) {
      ::WinHttpCloseHandle(request_);
      request_ = nullptr;
    }
    if (socket_ != nullptr) {
      ::WinHttpCloseHandle(socket_);
      socket_ = nullptr;
    }
  }
  if (thread_.joinable()) {
    thread_.join();
  }
  ::ResetEvent(rang_);
  ::ResetEvent(changed_);
}

bool Bell::Say(const std::string& text) {
  const std::lock_guard<std::mutex> lock(sending_);
  return socket_ != nullptr &&
         ::WinHttpWebSocketSend(
             socket_, WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE,
             const_cast<char*>(text.data()),
             static_cast<DWORD>(text.size())) == NO_ERROR;
}

bool Bell::Beat() {
  // Nothing heard for two beats: a connection Windows thinks is there, but
  // isn't (after sleep, say).
  if (!running_ || ::GetTickCount64() - heard_ > 2 * kBeat + 15 * 1000) {
    return false;
  }
  return !up_ ||
         Say("{\"topic\":\"phoenix\",\"event\":\"heartbeat\",\"payload\":{},"
             "\"ref\":\"" +
             std::to_string(++ref_) + "\"}");
}

void Bell::Run(store::Account account) {
  const auto address = Parse(account.url);
  if (!address || !Plain(account.apikey)) {
    return;
  }
  const Handle session = Session();
  if (!session) {
    return;
  }
  const Handle connection(::WinHttpConnect(
      session.get(), address->host.c_str(), address->port, 0));
  if (!connection) {
    return;
  }
  const std::wstring path = L"/realtime/v1/websocket?vsn=1.0.0&apikey=" +
                            account.apikey;
  HINTERNET request = ::WinHttpOpenRequest(
      connection.get(), L"GET", path.c_str(), nullptr, WINHTTP_NO_REFERER,
      WINHTTP_DEFAULT_ACCEPT_TYPES,
      address->secure ? WINHTTP_FLAG_SECURE : 0);
  if (request == nullptr) {
    return;
  }
  {
    const std::lock_guard<std::mutex> lock(sending_);
    if (closing_) {
      ::WinHttpCloseHandle(request);
      return;
    }
    request_ = request;
  }
  const bool agreed =
      ::WinHttpSetOption(request, WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET,
                         nullptr, 0) &&
      ::WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, nullptr,
                           0, 0, 0) &&
      ::WinHttpReceiveResponse(request, nullptr);
  HINTERNET socket = nullptr;
  {
    const std::lock_guard<std::mutex> lock(sending_);
    if (request_ == nullptr) {
      return;  // Closed meanwhile.
    }
    socket = agreed ? ::WinHttpWebSocketCompleteUpgrade(request, 0) : nullptr;
    ::WinHttpCloseHandle(request);
    request_ = nullptr;
    socket_ = socket;
  }
  if (socket == nullptr) {
    return;
  }
  // Waits as long as it takes; [Beat] finds out when it's gone.
  DWORD forever = 0;
  ::WinHttpSetOption(socket, WINHTTP_OPTION_RECEIVE_TIMEOUT, &forever,
                     sizeof(forever));
  Say("{\"topic\":\"realtime:sahub-notifier\",\"event\":\"phx_join\","
      "\"payload\":{\"config\":{\"broadcast\":{\"self\":false},\"presence\":"
      "{\"key\":\"\"},\"postgres_changes\":[{\"event\":\"UPDATE\","
      "\"schema\":\"public\",\"table\":\"inbox_ping\"}]}},\"ref\":\"1\"}");

  std::string message;
  std::vector<char> piece(8192);
  for (;;) {
    DWORD got = 0;
    WINHTTP_WEB_SOCKET_BUFFER_TYPE type;
    if (::WinHttpWebSocketReceive(socket, piece.data(),
                                  static_cast<DWORD>(piece.size()), &got,
                                  &type) != NO_ERROR ||
        type == WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE) {
      break;
    }
    heard_ = ::GetTickCount64();
    message.append(piece.data(), got);
    if (message.size() > kMaxAnswer) {
      break;
    }
    if (type == WINHTTP_WEB_SOCKET_UTF8_FRAGMENT_BUFFER_TYPE ||
        type == WINHTTP_WEB_SOCKET_BINARY_FRAGMENT_BUFFER_TYPE) {
      continue;
    }
    bool ended = false;
    try {
      const auto json = JsonObject::Parse(winrt::to_hstring(message));
      const auto event = json.GetNamedString(L"event", L"");
      if (event == L"phx_reply" &&
          json.GetNamedValue(L"ref").ValueType() == JsonValueType::String &&
          json.GetNamedString(L"ref") == L"1") {
        if (json.GetNamedObject(L"payload").GetNamedString(L"status") ==
            L"ok") {
          up_ = true;
          ::SetEvent(changed_);
        } else {
          ended = true;
        }
      } else if (event == L"postgres_changes") {
        const auto record = json.GetNamedObject(L"payload")
                                .GetNamedObject(L"data")
                                .GetNamedObject(L"record");
        // (2: someone is writing, in some chat.)
        if (record.GetNamedNumber(L"id") == 1) {
          ::SetEvent(rang_);
        }
      } else if (event == L"phx_error" || event == L"phx_close") {
        ended = true;
      }
    } catch (const winrt::hresult_error&) {
      // Not one of those: passed over.
    }
    message.clear();
    if (ended) {
      break;
    }
  }
  const std::lock_guard<std::mutex> lock(sending_);
  if (socket_ != nullptr) {
    ::WinHttpCloseHandle(socket_);
    socket_ = nullptr;
  }
}

}  // namespace online
