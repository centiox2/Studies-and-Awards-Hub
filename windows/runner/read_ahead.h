#ifndef RUNNER_READ_AHEAD_H_
#define RUNNER_READ_AHEAD_H_

// After the computer was turned on, the program's own files still have to
// come from the disk, and Windows fetches them in small pieces as each is
// needed. Reads them from front to back instead, on a thread of its own,
// so they're there by the time the app asks. Nothing is kept: they go in
// Windows' file cache, which gives way to whatever needs the memory.
void ReadAppAhead();

#endif  // RUNNER_READ_AHEAD_H_
