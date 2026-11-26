/**
 * @file src/platform/macos/display_wake.h
 * @brief Display wake request used before probing a virtual-display stream.
 */
#pragma once

namespace platf::macos {
  /**
   * @brief Wake the main display for capture without posting input or unlocking the session.
   * @return True if the main display is drawable, false if the request failed or timed out.
   */
  [[nodiscard]] bool wake_display_for_stream();
}  // namespace platf::macos
