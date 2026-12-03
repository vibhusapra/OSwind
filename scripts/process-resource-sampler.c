// Own-PID/explicit-PID developer telemetry. No enumeration, task ports, signals,
// process names, files, environment inspection or elevated access.
#include <errno.h>
#include <inttypes.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>

static bool number(const char *s, uint64_t *value) {
    if (!*s) return false;
    uint64_t n = 0;
    for (; *s; ++s) {
        if (*s < '0' || *s > '9') return false;
        unsigned digit = (unsigned)(*s - '0');
        if (n > (UINT64_MAX - digit) / 10) return false;
        n = n * 10 + digit;
    }
    *value = n;
    return true;
}

static void failure(uint64_t index, int pid, const char *reason, int code) {
    printf("{\"version\":1,\"type\":\"error\",\"index\":%" PRIu64 ",\"pid\":%d,\"reason\":\"%s\",\"errno\":%d}\n", index, pid, reason, code);
    fflush(stdout);
}

int main(int argc, char **argv) {
    uint64_t pid = 0, samples = 1, interval = 1000, max_flavor = 6;
    bool saw_pid = false, saw_samples = false, saw_interval = false, saw_flavor = false;
    for (int i = 1; i < argc; i += 2) {
        uint64_t n;
        if (i + 1 >= argc || !number(argv[i + 1], &n)) goto usage;
        if (!strcmp(argv[i], "--pid") && !saw_pid) {pid = n; saw_pid = true;}
        else if (!strcmp(argv[i], "--samples") && !saw_samples) {samples = n; saw_samples = true;}
        else if (!strcmp(argv[i], "--interval-ms") && !saw_interval) {interval = n; saw_interval = true;}
        else if (!strcmp(argv[i], "--max-flavor") && !saw_flavor) {max_flavor = n; saw_flavor = true;}
        else goto usage;
    }
    if (!saw_pid || pid == 0 || pid > INT32_MAX || samples == 0 || samples > 86401 ||
        interval < 100 || interval > 10000 || (samples - 1) * interval > 86400000 ||
        (max_flavor != 4 && max_flavor != 6)) goto usage;

    mach_timebase_info_data_t tb = {0};
    if (mach_timebase_info(&tb) != KERN_SUCCESS || tb.numer == 0 || tb.denom == 0) {
        failure(0, (int)pid, "timebase_unavailable", 0); return 2;
    }
    struct rusage_info_v6 first = {0};
    uint64_t anchor = mach_continuous_time();
    uint64_t step = (uint64_t)(((__uint128_t)interval * 1000000ULL * tb.denom) / tb.numer);
    if (!step || samples - 1 > (UINT64_MAX - anchor) / step) {failure(0, (int)pid, "schedule_overflow", 0); return 2;}
    uint64_t due = anchor;
    for (uint64_t index = 0; index < samples; ++index) {
        uint64_t current = mach_continuous_time();
        while (current < due) {
            uint64_t ns = (uint64_t)(((__uint128_t)(due - current) * tb.numer) / tb.denom);
            struct timespec remaining = {.tv_sec = (time_t)(ns / 1000000000ULL), .tv_nsec = (long)(ns % 1000000000ULL)};
            if (nanosleep(&remaining, NULL) && errno != EINTR) return 8;
            current = mach_continuous_time();
        }
        // After sleep or scheduler delay, take one current observation and move
        // the next deadline forward. Clock deltas retain the entire gap; never
        // manufacture a burst of samples for the unobserved interval.
        if (current - due >= step) due = current;
        struct rusage_info_v6 value = {0};
        int flavor = (int)max_flavor;
        errno = 0;
        int rc = proc_pid_rusage((int)pid, flavor, (rusage_info_t *)&value);
        int saved_errno = rc == 0 ? 0 : errno;
        if (rc != 0 && flavor == 6 && (saved_errno == EINVAL || saved_errno == ENOTSUP)) {
            memset(&value, 0, sizeof(value)); flavor = 4; errno = 0;
            rc = proc_pid_rusage((int)pid, flavor, (rusage_info_t *)&value);
            saved_errno = rc == 0 ? 0 : errno;
        }
        if (rc != 0) {failure(index, (int)pid, "resource_read_failed", saved_errno); return 3;}
        if (!value.ri_proc_start_abstime || value.ri_proc_exit_abstime) {
            failure(index, (int)pid, "target_not_live", 0); return 4;
        }
        bool identified = false;
        for (unsigned j = 0; j < 16; ++j) identified |= value.ri_uuid[j] != 0;
        if (!identified) {failure(index, (int)pid, "target_identity_unavailable", 0); return 4;}
        if (index == 0) first = value;
        else if (first.ri_proc_start_abstime != value.ri_proc_start_abstime ||
                 memcmp(first.ri_uuid, value.ri_uuid, sizeof(value.ri_uuid))) {
            failure(index, (int)pid, "target_identity_changed", 0); return 5;
        }
        char uuid[33];
        static const char digits[] = "0123456789abcdef";
        for (unsigned j = 0; j < 16; ++j) {uuid[j * 2] = digits[value.ri_uuid[j] >> 4]; uuid[j * 2 + 1] = digits[value.ri_uuid[j] & 15];}
        uuid[32] = 0;
        struct timespec wall;
        if (clock_gettime(CLOCK_REALTIME, &wall)) {failure(index, (int)pid, "wall_clock_unavailable", errno); return 6;}
        uint64_t wall_ns = (uint64_t)wall.tv_sec * 1000000000ULL + (uint64_t)wall.tv_nsec;
        char energy[32] = "null", penergy[32] = "null";
        if (flavor == 6) {
            snprintf(energy, sizeof(energy), "\"%" PRIu64 "\"", value.ri_energy_nj);
            snprintf(penergy, sizeof(penergy), "\"%" PRIu64 "\"", value.ri_penergy_nj);
        }
        // Decimal strings retain uint64 precision in every JSON consumer. CPU
        // ticks require the recorded timebase; energy is an independent unit.
        printf("{\"version\":1,\"type\":\"snapshot\",\"index\":%" PRIu64 ",\"pid\":%d,\"flavor\":%d,"
               "\"timebaseNumerator\":%u,\"timebaseDenominator\":%u,\"imageUUID\":\"%s\","
               "\"wallNS\":\"%" PRIu64 "\",\"continuousTicks\":\"%" PRIu64 "\",\"uptimeTicks\":\"%" PRIu64 "\","
               "\"processStartTicks\":\"%" PRIu64 "\",\"userTicks\":\"%" PRIu64 "\",\"systemTicks\":\"%" PRIu64 "\","
               "\"energyNJ\":%s,\"performanceEnergyNJ\":%s,\"instructions\":\"%" PRIu64 "\",\"cycles\":\"%" PRIu64 "\","
               "\"interruptWakeups\":\"%" PRIu64 "\",\"idleWakeups\":\"%" PRIu64 "\","
               "\"physicalFootprintBytes\":\"%" PRIu64 "\",\"residentBytes\":\"%" PRIu64 "\","
               "\"bytesRead\":\"%" PRIu64 "\",\"bytesWritten\":\"%" PRIu64 "\"}\n",
               index, (int)pid, flavor, tb.numer, tb.denom, uuid, wall_ns, mach_continuous_time(), mach_absolute_time(),
               value.ri_proc_start_abstime, value.ri_user_time, value.ri_system_time, energy, penergy,
               value.ri_instructions, value.ri_cycles, value.ri_interrupt_wkups, value.ri_pkg_idle_wkups,
               value.ri_phys_footprint, value.ri_resident_size, value.ri_diskio_bytesread, value.ri_diskio_byteswritten);
        if (fflush(stdout)) return 7;
        if (index + 1 < samples) {
            if (due > UINT64_MAX - step) {failure(index, (int)pid, "schedule_overflow", 0); return 2;}
            due += step;
        }
    }
    return 0;
usage:
    fputs("Use --pid PID [--samples 1..86401] [--interval-ms 100..10000] [--max-flavor 4|6]; nominal duration <=24h\n", stderr);
    return 64;
}
