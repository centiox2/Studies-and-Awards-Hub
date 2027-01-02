# Notifications while the app is closed: a small program of its own, beside
# the app (docs/windows-agent.md). Everything it needs is in it or in Windows.
cmake_minimum_required(VERSION 3.14)
project(notifier LANGUAGES CXX)

# Built by itself, to check it (windows-notifier-check.yml).
if(NOT FLUTTER_VERSION)
  set(FLUTTER_VERSION "0.0.0")
  set(FLUTTER_VERSION_MAJOR 0)
  set(FLUTTER_VERSION_MINOR 0)
  set(FLUTTER_VERSION_PATCH 0)
  set(FLUTTER_VERSION_BUILD 0)
endif()

add_executable(sahub_notifier WIN32
  "main.cpp"
  "online.cpp"
  "store.cpp"
  "toast.cpp"
  "../runner/alert_sound.cpp"
  "notifier.rc"
  "../runner/runner.exe.manifest"
)

target_compile_features(sahub_notifier PUBLIC cxx_std_20)
target_compile_options(sahub_notifier PRIVATE /W4 /WX /wd4100 /EHsc /permissive-)
target_compile_definitions(sahub_notifier PRIVATE
  NOMINMAX WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0A00
  "FLUTTER_VERSION=\"${FLUTTER_VERSION}\""
  "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}"
  "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}"
  "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}"
  "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
set_property(TARGET sahub_notifier PROPERTY
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
target_link_libraries(sahub_notifier PRIVATE
  "windowsapp.lib" "winhttp.lib" "advapi32.lib" "shell32.lib" "shlwapi.lib"
  "winmm.lib" "iphlpapi.lib" "powrprof.lib" "user32.lib")
