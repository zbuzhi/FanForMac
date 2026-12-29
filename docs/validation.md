# Hardware validation

## Model matrix

The current model identifiers come from [Apple’s MacBook Pro list](https://support.apple.com/en-us/108052). A matching model is necessary but insufficient. Unexpected fan counts, unsupported target or mode types, invalid limits and missing required keys keep the boost disabled.

| Model identifiers | Layout | Evidence |
| --- | --- | --- |
| `Mac15,7` | Two fans, Ftst | 30-second hardware session on macOS 27.2.1 in 0.1. Version 0.2 checked read-only and in simulation. |
| `MacBookPro17,1`, `Mac14,7` | One fan, direct mode | Experimental |
| `MacBookPro18,1`, `MacBookPro18,2`, `MacBookPro18,3`, `MacBookPro18,4` | Two fans, direct mode | Experimental |
| `Mac14,5`, `Mac14,6`, `Mac14,9`, `Mac14,10` | Two fans, direct mode | Experimental |
| `Mac15,6`, `Mac15,8`, `Mac15,9`, `Mac15,10`, `Mac15,11` | Two fans, Ftst | Experimental |
| `Mac16,5`, `Mac16,6`, `Mac16,7`, `Mac16,8` | Two fans, Ftst | Experimental |
| Other Apple silicon Macs | Read-only | Best effort |
| Intel | No build | Unsupported |

Direct mode never writes `Ftst`. The managed profile requires a readable `Ftst` and checks that the flag and targets match. The privileged helper repeats the model and layout checks. This project tested the experimental control paths using simulated hardware only. Reports from [FanControl for M2 Pro](https://github.com/kinginu/FanControl), [M3 Pro compatibility notes](https://github.com/gmaxio/fancontrol/blob/main/docs/COMPATIBILITY.md) and [the M3/M4 firmware discussion](https://github.com/exelban/stats/issues/2928) inform these choices.

## Original Mac15,7 measurement

The following readings came from one 0.1 session. Both targets matched each fan’s firmware maximum. Version 0.2 changes the helper to support separate layouts. The earlier measurements are not a new hardware run.

| Phase | Fan 1 target / measured RPM | Fan 2 target / measured RPM | Mode |
| --- | ---: | ---: | --- |
| Boost | 5349 / 5340 | 5777 / 5785 | Manual |
| Boost, later sample | 5349 / 5337 | 5777 / 5784 | Manual |
| After release | 1350 / 4138 | 1458 / 4558 | Automatic |
| Settled at idle | 0 / 0 | 0 / 0 | Automatic |

Measured rpm can briefly exceed the target. Automatic mode is verified using the control flags, independently of rpm. The 1, 3 and 5 minute options, sleep, abrupt process loss and firmware failures were not tested on physical hardware. Synthetic tests cover normal completion, cancellation, controller rejection, partial writes, invalid readings, failed recovery and several other transitions.

## Reproducing checks

- Run `./build.sh test` for the offline tests. They use a simulated SMC for control, a fake clock, synthetic CPU, network and battery input, plus an unprivileged helper staging check.
- Run `./build.sh package` for a build, signature check, UI write-symbol check, digest verification and archive.
- Compare the panel with Activity Monitor over similar sampling intervals. CPU is a tick delta across cores. Estimated RAM includes nonpurgeable internal, wired and compressed memory. Swap is shown separately. The data volume uses total minus immediately available bytes, so Finder may report a different amount including purgeable space.
- Network speed is the delta of active `en*` interface counters divided by the elapsed time. Virtual interfaces and loopback are excluded. A new or reset interface needs another sample.
- CPU temperature uses `TCMb` when present, otherwise a sample of `Tp*` and `Te*` keys. GPU and battery use available `Tg*` and `TB*` readings. Missing and implausible readings are filtered. Sensor positions and interpretation vary by chip. See the [Stats sensor discussion](https://github.com/exelban/stats/issues/1703).
- Battery health prefers a reported maximum-capacity percentage. When necessary it estimates from nominal full charge and design capacity, including the [nested battery data on macOS 27](https://tendmac.app/guides/macos-27-battery-data-ioreg). A normalized charge scale of 100 is never used as evidence of 100% health.
- For new hardware collect read-only evidence first. Confirm the fan count, key types, model identifier, firmware maximums and recovery procedure before changing the model check. Do not publish full system dumps.

## Version 0.2 checks

- Confirm that opening CPU and Memory shows up to five rows, switching tabs changes the unit, and closing the view stops process sampling. CPU percentages use the delta of each process’s user and system Mach ticks over elapsed Mach ticks. A PID with a changed start time is treated as a new process.
- Pin up to three values, change the order and toggle two rows. Check that changing only the layout keeps the existing samples. Restore the previous pin list after the test.
- With no pins, no alerts and no boost, close the panel and inspect the app with Activity Monitor. CPU may round to zero over a short interval. Rendering, opening the panel and sampling processes all have a cost.
- The offline tests cover warning delays, recovery thresholds, missing samples, cooldowns, sleep gaps and separate polling schedules. No test needs permission to deliver user notifications. System banner delivery requires a separate opt-in test.
- The extended layouts use simulated devices. Never mark a machine as physically validated from model detection or a successful read alone.
