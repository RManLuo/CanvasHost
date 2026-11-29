/**
 * @file src/platform/macos/virtual_display.h
 * @brief Declarations for CGVirtualDisplay-based virtual display management on macOS.
 */
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

#include <stdbool.h>
#include <stdint.h>

/**
 * @brief Reuse the application's virtual display, or create one with the requested mode.
 * @param width Display width in pixels.
 * @param height Display height in pixels.
 * @param fps Refresh rate in Hz.
 * @param retina Request two backing pixels per logical point on each axis.
 * @return The CGDirectDisplayID of the created display, or 0 on failure.
 */
uint32_t virtual_display_create(int width, int height, int fps, bool retina);

/**
 * @brief Measure a virtual screen's current mode in a fresh AppKit process.
 * @param display_id CoreGraphics ID to look up, never an index in the screen list.
 * @return Measured potential headroom, or zero if the probe failed.
 */
double virtual_display_measure_edr(uint32_t display_id);

/** @brief Signal the helper only if it still owns this exact display. */
bool virtual_display_request_range(uint32_t display_id, bool hdr);

/**
 * @brief Destroy the currently active virtual display.
 */
void virtual_display_destroy(void);

/**
 * @brief Get the display ID of the currently active virtual display.
 * @return The CGDirectDisplayID, or 0 if no virtual display is active.
 */
uint32_t virtual_display_get_id(void);

#ifdef __cplusplus
}
#endif
