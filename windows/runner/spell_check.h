#ifndef RUNNER_SPELL_CHECK_H_
#define RUNNER_SPELL_CHECK_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// Windows' own spell checker (the one Word and Edge use) for the app's text
// fields, over the "sahub/spell" channel (lib/services/spell_check.dart):
// "check" takes {text, language} and answers each misspelled word's
// [start, end) in UTF-16 units with up to five suggestions; "available"
// says whether a checker for the language is installed.
class SpellCheckChannel {
 public:
  explicit SpellCheckChannel(flutter::BinaryMessenger* messenger);
  ~SpellCheckChannel();

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SPELL_CHECK_H_
