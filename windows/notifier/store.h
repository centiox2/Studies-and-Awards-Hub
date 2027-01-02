#ifndef NOTIFIER_STORE_H_
#define NOTIFIER_STORE_H_

#include <cstdint>
#include <optional>
#include <string>

// What the notifier keeps: its key in Windows Credential Manager, and where
// it has got to in the registry, so a restart repeats nothing and misses
// nothing.
namespace store {

struct Account {
  std::wstring url;     // https://PROJECT.supabase.co
  std::wstring apikey;  // the public key every copy of the app has
  std::wstring key;     // this computer's own
  std::wstring sound;   // system, off, or the name of one of the app's
  bool todos = true;    // to-do reminders on this computer
};

// Null: nobody is signed in here with this switched on (or it's damaged,
// which is the same: the app writes it again).
std::optional<Account> Read();
void Forget();

std::optional<uint64_t> Number(const wchar_t* name);
std::wstring Text(const wchar_t* name);
void Set(const wchar_t* name, uint64_t value);
void Set(const wchar_t* name, const std::wstring& value);

}  // namespace store

#endif  // NOTIFIER_STORE_H_
