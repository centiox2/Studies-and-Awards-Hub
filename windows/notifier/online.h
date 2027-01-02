#ifndef NOTIFIER_ONLINE_H_
#define NOTIFIER_ONLINE_H_

#include <windows.h>

#include <winhttp.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "store.h"

namespace online {

struct Toast {
  std::wstring tag;
  std::wstring title;
  std::wstring body;
  std::wstring link;
};

struct News {
  // False: the key is no longer good (signed out, or switched off).
  bool ok = false;
  uint64_t latest = 0;
  std::wstring todos_at;
  std::vector<Toast> show;
  std::optional<uint32_t> next_todo;  // seconds
};

// Asks public.agent_news. Null: no connection, or the server couldn't
// answer: try again later.
std::optional<News> Ask(const store::Account& account,
                        std::optional<uint64_t> after,
                        const std::wstring& todos_at);

// The live connection: "something is new" (public.inbox_ping), never what.
class Bell {
 public:
  Bell();
  ~Bell();
  Bell(const Bell&) = delete;
  Bell& operator=(const Bell&) = delete;

  // Connects on a thread of its own. |changed| is set when it is connected
  // and when the connection ends: see [up].
  void Open(const store::Account& account);
  void Close();

  bool up() const { return up_; }
  bool open() const { return running_; }
  HANDLE rang() const { return rang_; }
  HANDLE changed() const { return changed_; }

  // The connection has to be kept alive: every [kBeat]. False: it's gone.
  bool Beat();
  static constexpr DWORD kBeat = 30 * 1000;

 private:
  void Run(store::Account account);
  bool Say(const std::string& text);

  std::thread thread_;
  std::mutex sending_;
  HINTERNET socket_ = nullptr;   // guarded by sending_
  HINTERNET request_ = nullptr;  // guarded by sending_: while connecting
  bool closing_ = false;         // guarded by sending_
  std::atomic<bool> up_{false};
  std::atomic<bool> running_{false};
  std::atomic<ULONGLONG> heard_{0};
  uint32_t ref_ = 1;
  HANDLE rang_;
  HANDLE changed_;
};

}  // namespace online

#endif  // NOTIFIER_ONLINE_H_
