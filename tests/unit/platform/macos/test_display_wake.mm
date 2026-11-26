/**
 * @file tests/unit/platform/macos/test_display_wake.mm
 * @brief Opt-in hardware test for waking a sleeping Mac display without user input.
 */
#include "src/platform/macos/display_wake.h"

#include <CoreGraphics/CoreGraphics.h>
#include <cstdlib>
#include <gtest/gtest.h>
#include <string_view>

/**
 * @brief Run over SSH on an awake host whose main display is asleep.
 */
TEST(MacosDisplayWake, WakesSleepingDisplayForStream) {
  const auto *opt_in = std::getenv("SUNSHINE_TEST_DISPLAY_WAKE");
  if (!opt_in || std::string_view {opt_in} != "1") {
    GTEST_SKIP() << "Set SUNSHINE_TEST_DISPLAY_WAKE=1 to allow waking the display";
  }
  ASSERT_TRUE(CGDisplayIsAsleep(CGMainDisplayID()));
  ASSERT_TRUE(platf::macos::wake_display_for_stream());
  EXPECT_TRUE(CGDisplayIsActive(CGMainDisplayID()));
  EXPECT_FALSE(CGDisplayIsAsleep(CGMainDisplayID()));
}
