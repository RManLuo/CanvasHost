/**
 * @file src/platform/macos/display_wake.cpp
 * @brief Wake the display before the host probes encoders for a new stream.
 */
#include "display_wake.h"

#include <chrono>
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <thread>

namespace platf::macos {
  bool wake_display_for_stream() {
    using namespace std::chrono_literals;
    const auto ready = [] {
      const auto display = CGMainDisplayID();
      return CGDisplayIsActive(display) && !CGDisplayIsAsleep(display);
    };
    if (ready()) {
      return true;
    }

    // Remote user activity need not light the screen. Request local display wake
    // without synthesizing a key or changing the login window's lock state.
    IOPMAssertionID assertion {kIOPMNullAssertionID};
    if (IOPMAssertionDeclareUserActivity(CFSTR("Virtual display stream requested"), kIOPMUserActiveLocal, &assertion) != kIOReturnSuccess) {
      return false;
    }

    const auto deadline = std::chrono::steady_clock::now() + 3s;
    while (!ready() && std::chrono::steady_clock::now() < deadline) {
      std::this_thread::sleep_for(100ms);
    }
    const bool drawable = ready();
    IOPMAssertionRelease(assertion);
    return drawable;
  }
}  // namespace platf::macos
