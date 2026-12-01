#pragma once

#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

/**
 * @brief Load the virtual monitor identity or atomically replace an absent or invalid one.
 * @param directory Private per-user state directory, independent of the app bundle and display mode.
 * @return Persisted nonzero serial, or zero if no identity can be safely established.
 */
static uint32_t virtualDisplaySerial(NSString *directory) {
  NSFileManager *fm = NSFileManager.defaultManager;
  if (![fm fileExistsAtPath:directory] && ![fm createDirectoryAtPath:directory withIntermediateDirectories:YES
                      attributes:@{NSFilePosixPermissions: @0700} error:nil]) return 0;
  int dir = open(directory.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (dir < 0) return 0;
  uint32_t value = 0;
  if (flock(dir, LOCK_EX) == 0) {
    char text[11] = {0};
    int fd = openat(dir, "serial", O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      ssize_t n = read(fd, text, sizeof(text) - 1);
      close(fd);
      if (n == 9 && text[8] == '\n' && strspn(text, "0123456789abcdefABCDEF") == 8) {
        value = (uint32_t)strtoul(text, NULL, 16);
      }
    }
    if (!value) {
      value = 1 + arc4random_uniform(UINT32_MAX);
      char *tmp = strdup([directory stringByAppendingPathComponent:@".serial.XXXXXX"].fileSystemRepresentation);
      int out = tmp ? mkstemp(tmp) : -1;
      snprintf(text, sizeof(text), "%08x\n", value);
      if (out < 0) {
        value = 0;
      } else {
        bool saved = write(out, text, 9) == 9 && fsync(out) == 0;
        if (close(out) != 0 || !saved || renameat(AT_FDCWD, tmp, dir, "serial") != 0) {
          unlink(tmp);
          value = 0;
        }
      }
      free(tmp);
    }
  }
  close(dir);
  return value;
}
