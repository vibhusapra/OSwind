// Owned CPU-only calibration workload. Input gates keep the same process alive
// before and after its independently measured getrusage interval.
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

static double deadline;
static double now(void) {
    struct timespec value;
    if (clock_gettime(CLOCK_MONOTONIC, &value)) exit(2);
    return (double)value.tv_sec + value.tv_nsec / 1e9;
}
static void *work(void *unused) {
    (void)unused;
    volatile double value = 1.001;
    while (now() < deadline) {
        for (int i = 0; i < 10000; ++i) value = sqrt(value + 1.001);
    }
    return NULL;
}
static double cpu(const struct rusage *usage) {
    return usage->ru_utime.tv_sec + usage->ru_utime.tv_usec / 1e6 +
           usage->ru_stime.tv_sec + usage->ru_stime.tv_usec / 1e6;
}
int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "0") && strcmp(argv[1], "1") && strcmp(argv[1], "4"))) return 64;
    int count = atoi(argv[1]);
    puts("{\"state\":\"ready\"}"); fflush(stdout);
    if (getchar() != 'g') return 3;
    struct rusage before, after;
    if (getrusage(RUSAGE_SELF, &before)) return 4;
    double begin = now(); deadline = begin + 3.0;
    pthread_t threads[4];
    for (int i = 0; i < count; ++i) if (pthread_create(&threads[i], NULL, work, NULL)) return 5;
    if (!count) {struct timespec delay = {.tv_sec = 3}; nanosleep(&delay, NULL);}
    for (int i = 0; i < count; ++i) if (pthread_join(threads[i], NULL)) return 6;
    if (getrusage(RUSAGE_SELF, &after)) return 7;
    printf("{\"state\":\"finished\",\"threads\":%d,\"independentCPUSeconds\":%.9f,\"workWallSeconds\":%.9f}\n",
           count, cpu(&after) - cpu(&before), now() - begin); fflush(stdout);
    return getchar() == 'r' ? 0 : 8;
}
