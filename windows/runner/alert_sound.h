#ifndef RUNNER_ALERT_SOUND_H_
#define RUNNER_ALERT_SOUND_H_

#include <cstdint>
#include <string>
#include <vector>

// Notifications' sound on Windows (lib/services/alert_sound.dart).

// What keeps a notification from being seen or heard on this computer:
// "off" (notifications are off in Windows), "app_off" (off for S&A Hub),
// "dnd" (Do not disturb), "busy" (a presentation or a full-screen app), or
// "" when nothing does.
std::string WhatHoldsNotifications();

// The person turned the sound of S&A Hub's notifications off in Windows.
bool SoundTurnedOffInWindows();

// Plays a WAV without waiting for it, at the volume of Windows' own
// notification sounds; an empty one: the sound chosen in Windows for
// notifications. One at a time: a new one takes the last one's place. False
// when there's nothing to play it on.
bool PlayAlertSound(std::vector<uint8_t> wav);

#endif  // RUNNER_ALERT_SOUND_H_
