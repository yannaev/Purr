#ifndef CTINYASR_SHIM_H
#define CTINYASR_SHIM_H

#include "tinyasr.h"
#include "tinylid.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Configures `tinyasr_models` to dispatch parallel matrix/attention steps across
/// Apple Silicon performance cores via `dispatch_apply_f`. Returns the thread count configured.
uint32_t ctinyasr_configure_apple_parallel(tinyasr_models *models);

/// Configures `TinylidModel` to use the same Apple Silicon GCD parallel pool.
uint32_t ctinyasr_configure_lid_parallel(TinylidModel *model);

/// Monotonic wall-clock callback (seconds) suitable for passing to `tinyasr_session_new`.
double ctinyasr_monotonic_clock(void);

#ifdef __cplusplus
}
#endif

#endif
