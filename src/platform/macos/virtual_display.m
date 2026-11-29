/**
 * @file src/platform/macos/virtual_display.m
 * @brief CGVirtualDisplay-based virtual display management for macOS 14+.
 *
 * Spawns a helper subprocess (vd_helper) to create and hold the virtual display.
 * This avoids process-level state in Sunshine (TCC, frameworks, etc.) that prevents
 * CGVirtualDisplay from registering with WindowServer when created in-process.
 *
 * This file is compiled with ARC (-fobjc-arc). See macos.cmake.
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include "virtual_display.h"

extern char **environ;

// State protected by mutex
static pthread_mutex_t vd_mutex = PTHREAD_MUTEX_INITIALIZER;
static pid_t vd_helper_pid = 0;
static uint32_t vd_display_id = 0;

/**
 * @brief Return the owned display while its helper is alive. Caller holds vd_mutex.
 */
static uint32_t current_display_locked(void) {
  if (vd_helper_pid > 0) {
    pid_t result;
    do {
      result = waitpid(vd_helper_pid, NULL, WNOHANG);
    } while (result < 0 && errno == EINTR);
    if (result == 0) return vd_display_id;
    vd_helper_pid = 0;
    vd_display_id = 0;
    [[NSFileManager defaultManager] removeItemAtPath:@"/tmp/sunshine_vd_id" error:nil];
  }
  return 0;
}

// Get the path to the vd_helper binary (same directory as sunshine)
static NSString *helperPath(void) {
  NSString *mainExe = [[NSBundle mainBundle] executablePath];
  if (!mainExe) {
    // Fallback: use /proc/self or _NSGetExecutablePath
    char buf[4096];
    uint32_t size = sizeof(buf);
    if (_NSGetExecutablePath(buf, &size) == 0) {
      mainExe = [[NSString stringWithUTF8String:buf] stringByResolvingSymlinksInPath];
    }
  }
  if (!mainExe) return nil;
  NSString *dir = [mainExe stringByDeletingLastPathComponent];
  return [dir stringByAppendingPathComponent:@"vd_helper"];
}

uint32_t virtual_display_create(int width, int height, int fps, bool retina) {
  pthread_mutex_lock(&vd_mutex);

  uint32_t current = current_display_locked();
  if (current) {
    pthread_mutex_unlock(&vd_mutex);
    return current;
  }

  NSString *helper = helperPath();
  if (!helper) {
    NSLog(@"[Sunshine] Could not determine vd_helper path");
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  if (![[NSFileManager defaultManager] isExecutableFileAtPath:helper]) {
    NSLog(@"[Sunshine] vd_helper not found at: %@", helper);
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  NSLog(@"[Sunshine] Spawning vd_helper: %@ %d %d %d", helper, width, height, fps);

  // Set up pipe for reading displayID from child's stdout
  int pipefd[2];
  if (pipe(pipefd) != 0) {
    NSLog(@"[Sunshine] pipe() failed: %s", strerror(errno));
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  // Build argv
  char widthStr[16], heightStr[16], fpsStr[16];
  snprintf(widthStr, sizeof(widthStr), "%d", width);
  snprintf(heightStr, sizeof(heightStr), "%d", height);
  snprintf(fpsStr, sizeof(fpsStr), "%d", fps);

  const char *argv[] = {
    [helper fileSystemRepresentation],
    widthStr,
    heightStr,
    fpsStr,
    retina ? "2x" : "1x",
    NULL
  };

  // Pass only the display-ID pipe and logging stream, never the host's listeners.
  pid_t pid;
  posix_spawnattr_t attr;
  int err = posix_spawnattr_init(&attr);
  if (err == 0) {
    err = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_t actions;
    if (err == 0 && (err = posix_spawn_file_actions_init(&actions)) == 0) {
      err = posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
      if (err == 0 && pipefd[0] != STDERR_FILENO && pipefd[1] != STDERR_FILENO) {
        err = posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO);
      }
      if (err == 0) {
        err = posix_spawn(&pid, argv[0], &actions, &attr, (char *const *)argv, environ);
      }
      posix_spawn_file_actions_destroy(&actions);
    }
    posix_spawnattr_destroy(&attr);
  }

  // Close write end in parent
  close(pipefd[1]);

  if (err != 0) {
    NSLog(@"[Sunshine] posix_spawn failed: %s", strerror(err));
    close(pipefd[0]);
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  NSLog(@"[Sunshine] vd_helper spawned (pid=%d)", pid);

  // Read displayID from child's stdout (with timeout)
  char buf[64] = {0};
  ssize_t n = 0;
  fd_set readfds;
  struct timeval tv;
  tv.tv_sec = 10;
  tv.tv_usec = 0;
  FD_ZERO(&readfds);
  FD_SET(pipefd[0], &readfds);

  int sel = select(pipefd[0] + 1, &readfds, NULL, NULL, &tv);
  if (sel > 0) {
    n = read(pipefd[0], buf, sizeof(buf) - 1);
  }
  close(pipefd[0]);

  if (n <= 0) {
    NSLog(@"[Sunshine] vd_helper produced no output, killing");
    kill(pid, SIGTERM);
    waitpid(pid, NULL, 0);
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  uint32_t displayID = (uint32_t)strtoul(buf, NULL, 10);
  if (displayID == 0) {
    NSLog(@"[Sunshine] vd_helper returned displayID=0, killing");
    kill(pid, SIGTERM);
    waitpid(pid, NULL, 0);
    pthread_mutex_unlock(&vd_mutex);
    return 0;
  }

  vd_helper_pid = pid;
  vd_display_id = displayID;

  NSLog(@"[Sunshine] Virtual display %u created via vd_helper (pid=%d)", displayID, pid);

  // Write display ID to file so launch scripts can find the virtual display
  [@(displayID).stringValue writeToFile:@"/tmp/sunshine_vd_id" atomically:YES encoding:NSUTF8StringEncoding error:nil];

  // Verify from parent process too
  CGDirectDisplayID activeDisplays[32];
  uint32_t displayCount = 0;
  if (CGGetActiveDisplayList(32, activeDisplays, &displayCount) == kCGErrorSuccess) {
    BOOL found = NO;
    for (uint32_t i = 0; i < displayCount; i++) {
      if (activeDisplays[i] == displayID) { found = YES; break; }
    }
    NSLog(@"[Sunshine] Parent sees display %u: %@ in CGGetActiveDisplayList (%u total)",
          displayID, found ? @"FOUND" : @"NOT found", displayCount);
  }

  pthread_mutex_unlock(&vd_mutex);
  return displayID;
}

double virtual_display_measure_edr(uint32_t display_id) {
  @autoreleasepool {
    NSString *path = helperPath();
    if (!display_id || !path) return 0;
    // Potential headroom is fixed when an NSScreen object is created. Sample in
    // a fresh process rather than reusing the host's pre-switch AppKit snapshot.
    NSTask *probe = [[NSTask alloc] init];
    probe.executableURL = [NSURL fileURLWithPath:path];
    probe.arguments = @[@"--edr", @(display_id).stringValue];
    NSPipe *result = [NSPipe pipe];
    probe.standardOutput = result;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    probe.terminationHandler = ^(NSTask *task) { dispatch_semaphore_signal(done); };
    if (![probe launchAndReturnError:NULL]) return 0;
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))) {
      if (probe.running) [probe terminate];
      return 0;
    }
    if (probe.terminationStatus != 0) return 0;
    NSData *data = [result.fileHandleForReading readDataToEndOfFile];
    double value = [[[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding] doubleValue];
    return isfinite(value) && value >= 1.0 ? value : 0;
  }
}

bool virtual_display_request_range(uint32_t display_id, bool hdr) {
  pthread_mutex_lock(&vd_mutex);
  bool sent = display_id && current_display_locked() == display_id && kill(vd_helper_pid, hdr ? SIGUSR1 : SIGUSR2) == 0;
  pthread_mutex_unlock(&vd_mutex);
  return sent;
}

void virtual_display_destroy(void) {
  pthread_mutex_lock(&vd_mutex);

  if (current_display_locked()) {
    uint32_t old_id = vd_display_id;
    pid_t old_pid = vd_helper_pid;
    NSLog(@"[Sunshine] Destroying virtual display %u (killing vd_helper pid=%d)", old_id, old_pid);
    kill(old_pid, SIGTERM);
    // Non-blocking wait — child might take a moment
    int status;
    for (int i = 0; i < 10; i++) {
      if (waitpid(old_pid, &status, WNOHANG) != 0) break;
      usleep(100000); // 100ms
    }
    vd_helper_pid = 0;
    vd_display_id = 0;
    NSLog(@"[Sunshine] Destroyed virtual display %u", old_id);
    [[NSFileManager defaultManager] removeItemAtPath:@"/tmp/sunshine_vd_id" error:nil];
  }

  pthread_mutex_unlock(&vd_mutex);
}

uint32_t virtual_display_get_id(void) {
  pthread_mutex_lock(&vd_mutex);
  uint32_t result = current_display_locked();
  pthread_mutex_unlock(&vd_mutex);
  return result;
}
