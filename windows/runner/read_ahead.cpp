#include "read_ahead.h"

#include <windows.h>

#include <memory>
#include <string>

namespace {

void ReadThrough(const std::wstring& path) {
  const HANDLE file = ::CreateFileW(
      path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return;
  }
  constexpr DWORD kPiece = 1 << 20;
  const auto piece = std::make_unique<char[]>(kPiece);
  DWORD read = 0;
  while (::ReadFile(file, piece.get(), kPiece, &read, nullptr) && read > 0) {
  }
  ::CloseHandle(file);
}

DWORD WINAPI ReadFiles(void*) {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return 0;
  }
  std::wstring folder(path, length);
  folder.resize(folder.find_last_of(L'\\') + 1);
  // In the order they're needed.
  for (const wchar_t* name :
       {L"flutter_windows.dll", L"data\\app.so", L"data\\icudtl.dat",
        L"sqlite3mc.dll", L"pdfium.dll"}) {
    ReadThrough(folder + name);
  }
  return 0;
}

}  // namespace

void ReadAppAhead() {
  const HANDLE thread =
      ::CreateThread(nullptr, 0, ReadFiles, nullptr, 0, nullptr);
  if (thread != nullptr) {
    ::CloseHandle(thread);
  }
}
