# Measure explicit Mac processes without root

The developer sampler reads public `proc_pid_rusage` counters for one explicitly
supplied PID. It does not enumerate processes, read their contents or environment,
request task ports, alter settings, or become an app dependency. The streaming
Python observer saves new private files and owns only its sampler child. This
adds instrumentation; **F013 sustained capture/battery budgets remain TODO**.

[Measured inputs and outcomes](../benchmarks/process-resource-observation-v1.json)
and the [small raw evidence archive](../benchmarks/process-resource-observation-raw-v1.zip)
retain successful checks and the failed attempts separately. The normal
`0629963` development app and production Swift sources are unchanged.

## What the counters mean

Apple's [Recount documentation](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/recount.md)
describes CPU accounting, including modeled energy in nanojoules at context
switches. The [XNU rusage bridge](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/bsd_kern.c)
and installed SDK headers identify the fields and units. The receipt pins the
downloaded document and SDK header hashes. These current source references do
not prove the running kernel was built from that particular source revision.

`ri_user_time` and `ri_system_time` use Mach ticks. On this M5 Max, the timebase is
**125/3 nanoseconds per tick**; treating the raw integer as nanoseconds would
undercount CPU time by about 41.7 times. Subtract integer counters first, then
apply the recorded timebase. CPU utilization uses one core as 100%, allowing
legitimate values over 100%. JSON counters remain lossless decimal strings.

`ri_energy_nj` is a kernel CPU estimate. It excludes the process's GPU/ANE work,
whole-device consumption, the battery, and separately running model services.
Neither a positive counter nor CPU agreement calibrates its joule accuracy.
Flavor6 is attempted first; unsupported flavor errors can fall back to flavor4,
which reports **null energy**, never invented zero. A zero energy delta by itself
does not establish support. Other cumulative counters and instantaneous memory
gauges are retained without inferring that every hardware channel is supported.

## Run a finite observation

Use a trusted checkout, an existing private directory and a PID you deliberately
choose. Compiling this small helper requires the macOS SDK, not a model download.

```sh
clang -std=c11 -Wall -Wextra -Werror -O2 \
  scripts/process-resource-sampler.c -o /absolute/private-directory/sampler
shasum -a 256 /absolute/private-directory/sampler
python3 scripts/process_resources.py \
  --sampler /absolute/private-directory/sampler \
  --sha256 COMPILED_EXECUTABLE_SHA256 --pid EXPLICIT_PID \
  --samples 61 --interval-ms 1000 \
  --output /absolute/private-directory/new-observation.json
```

The executable digest is required and checked before and after execution. Do not
trust an arbitrary executable just because it accepts these flags. The observer
checks process start time, executable UUID, flavor, clock identity, monotonic
counters, bounds, lines, counts, child exit and stream completion. A changed
executable image or reused PID refuses admission. This is not a task-port handle
or a promise to detect an exec of the same image between observations.

Limits:1–86,401 rows,100–10,000ms intervals, nominal duration at most24h,
16KiB per line,128MiB total stream,16MiB helper executable, and a nominal wall/
awake deadline plus15seconds. Raw rows are processed and hashed incrementally.
A long suspension can exceed the deadline and fail; this is a finite developer
probe, not an always-running system monitor. Failure metadata and any partial
trace remain separate from the success summary. Existing outputs are refused.

Continuous, uptime, wall and arrival clocks remain in the trace. After a delayed
slot the helper takes one current observation and schedules the next interval;
it does not fabricate catch-up rows. Sample gaps and sleep/clock divergence are
reported. Completed row counts do not establish uninterrupted coverage.
Disk/parse/cancellation failures reap the owned sampler without signaling the
observed target. No system sleep assertion is used by the observer itself.

## Executed checks on M5 Max / macOS26.6.2 / SDK26.5

**16 portable contracts pass**, covering precision, multicore CPU, clock/sleep
gaps, resets, null/zero energy, whitelisting, executable/output admission,
malformed/incomplete streams, byte limits, post-run executable mutation,
background-thread cleanup, disk-full diagnostics and an actual target that stays
alive after an observer failure.

**Four native contract groups pass**: a deliberately stopped owned sampler
resumes with a360.5ms gap and a108.7ms next interval; real flavor4 energy stays
null; four malformed argument sets refuse; and a reaped owned PID refuses.
The target is never stopped. The first native test lacked a Python readiness
handshake and correctly hit the executable-image identity guard; its failure
is retained, then the fixture is corrected.

One complete four-thread CPU calibration observes **11.996468166 CPU seconds**
against independent `getrusage` **11.996438 seconds**:30.2 microseconds absolute
difference. The window is4.010seconds, with peak utilization400.90% of one core.
The helper consumes0.003846 CPU seconds and peaks at1,490,944 bytes RSS for that
invocation; this is not steady-state overhead or OSwind resource consumption.
The CPU energy counter advances24.260887501 modeled joules; its physical
accuracy is unqualified. An earlier completed idle observation is retained, with
a346ms sleep gap. No complete four-case calibration or repeated distribution
is claimed.

Six frozen calibration attempts remain in the evidence. Initial100ms scheduling
refuses a missed slot; a later1Hz run exposes342ms of sleep. Later attempts hit
the finite deadline, including after a successful four-thread case. Two attempts
own and reap temporary `caffeinate` idle/system-sleep assertions; those attempts
still do not establish continuous wakefulness. The revised helper's explicit
gap handling is separately exercised by the native stopped-sampler control.

The current doctor check reports a locked Mac with screen/AX permission. A new
capture run is not started and the old failed24h manual soak is not restarted or
reclassified. Real active/meeting/idle/low-power sessions, automatic scheduling,
local-model service accounting, GPU/ANE and battery measurements, disk growth,
fault recovery and matched competitor workloads remain open.

```sh
python3 scripts/test-process-resources.py
python3 scripts/test-process-resource-native.py --sampler ABSOLUTE_BINARY \
  --sha256 COMPILED_SHA256 --output NEW_DIRECTORY
python3 scripts/calibrate-process-resources.py --output NEW_DIRECTORY
```

Calibration freezes its protocol/source hashes before building and measuring;
each workload publishes independent `getrusage` before releasing the owned
process. Optional `--prevent-idle-sleep` creates a temporary owned `caffeinate -is`
child, reaped on completion/failure. It does not unlock the Mac or qualify
natural-idle power. Portable and native contracts are selected in CI; a newly
selected hosted check is not a completed hosted result.
