#include "ctinyasr_shim.h"

#include <dispatch/dispatch.h>
#include <sys/sysctl.h>
#include <time.h>

static void purr_gcd_parallel_for(void *user, size_t count, tinyasr_task task, void *ctx) {
    (void)user;
    if (count == 0 || task == NULL) {
        return;
    }
    dispatch_apply_f(count, DISPATCH_APPLY_AUTO, ctx, task);
}

static uint32_t purr_apple_perf_threads(void) {
    int perf_cores = 0;
    size_t size = sizeof(perf_cores);
    if (sysctlbyname("hw.perflevel0.physicalcpu", &perf_cores, &size, NULL, 0) != 0 || perf_cores <= 0) {
        perf_cores = 4;
    }
    return (uint32_t)(perf_cores > 4 ? 4 : perf_cores);
}

uint32_t ctinyasr_configure_apple_parallel(tinyasr_models *models) {
    if (models == NULL) {
        return 0;
    }
    uint32_t threads = purr_apple_perf_threads();
    tinyasr_set_parallel_for(models, purr_gcd_parallel_for, NULL, threads);
    return threads;
}

uint32_t ctinyasr_configure_lid_parallel(TinylidModel *model) {
    if (model == NULL) {
        return 0;
    }
    uint32_t threads = purr_apple_perf_threads();
    tinylid_set_parallel_for(model, purr_gcd_parallel_for, NULL, threads);
    return threads;
}

double ctinyasr_monotonic_clock(void) {
    struct timespec ts;
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}
