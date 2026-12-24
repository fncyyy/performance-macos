# Performance: feature spec

Status, 24 December 2026: M1 to M5 are built. Still open: M2's 48-hour run, M3's scenarios on a real Mac (they pass as tests with made-up readings, apart from scenario 4), and a few smaller parts listed in section 9. Next is the beta (M6).

## 1. What we're building

A free, open source Mac menu bar app that shows **what's running in the background** and tells you **why your Mac was slow**.

Existing monitors show live numbers. By the time you open one, the spike has often passed and you are left comparing graphs yourself. This app records quietly in the background, notices when something goes wrong, and names the app responsible in one plain sentence.

> **Your Mac was short on memory from 14:02 to 14:09.**
> Main cause: Google Chrome, which grew from 3.1 GB to 7.8 GB.

### Who it's for

- **Curious people** who want to see what their Mac is doing in the background, in plain language.
- **People doing demanding work**, such as developers, designers and video editors, who can act on an answer like "it's Docker" but don't want to study graphs.

### What it must do

1. When my Mac slows down, tell me which app caused it.
2. When I notice a slowdown late, let me look back and see what happened.
3. When an app misbehaves in the background, tell me before I lose an hour of battery or work.
4. When I'm just curious, show me everything that's running and what it is.

### Why this and not another Stats

Stats already covers live readouts for free, and iStat Menus covers customization for $11.99. The closest competitor is **MacPulse** (from $17.99), which advertises 30-day history and plain-English summaries. We have not tested it. It is paid, and we found no public source code for it, so a free, open source version is worth building either way.

## 2. First-version scope

### In

| # | Feature | Done when |
|---|---|---|
| F1 | **Menu bar item** | Shows the readouts the user picks: CPU, GPU, RAM, total system power, CPU and GPU temperature, network, battery. CPU and GPU temperature sit below the use of the same part to save space, which can be turned off. Marks an incident in progress and an unseen one. |
| F2 | **Now panel and Overview** | Clicking the readouts opens CPU, GPU, RAM and power, each with a graph, details and temperatures, plus the top 5 apps by CPU and by RAM, network and disk. RAM shows as a percentage or as x.x/y.y GB. The window's Overview shows all of it at once. |
| F3 | **Background view** | Lists everything running, grouped by app, with CPU and memory now and average CPU over the past hour. Common system processes get a plain description. For anything else, it shows the name, the file location and when it started. Can be searched and sorted. |
| F4 | **Background recorder** | Records from login without the panel being open, survives sleep, restart and crashes, and stays within the limits in section 6. |
| F5 | **Incident detection** | Detects the four incident types in section 3, with a start time, an end time and a severity. |
| F6 | **Explanation** | Every incident names a main cause or states plainly that there wasn't a single one. The evidence is one click away. |
| F7 | **History window** | A 30-day timeline with incidents marked. Selecting any moment or range shows the top apps for that period. |
| F8 | **Notifications** | One notification per incident, with a switch for each type, a 30-minute cooldown per app and type, and "Ignore this app". |
| F9 | **Act on it** | Quit the app, Force Quit after a confirmation, open Activity Monitor, or copy the incident as text. Quit is offered only for the user's own apps, never for system processes. |
| F10 | **Settings and first run** | Launch at login, alert switches, ignored apps, how long to keep history, delete all history. First run takes one screen and needs no admin password. |

### Out, and why

| Not in the first version | Reason | When |
|---|---|---|
| Fan control | Needs an admin helper, and macOS can take control back. Stats, TG Pro and Macs Fan Control already offer it. | Not planned |
| Command line tool, Shortcuts, alert actions | A real gap in the market, but it depends on incidents being trustworthy first. | 1.1 |
| Battery drain incidents | Energy data per app is available and will be recorded from day one, but good thresholds need real usage data. | 1.1 |
| Disk and network incidents | Normal levels vary too much between drives and connections. Both appear as evidence and in the Now panel. | 1.2 |
| Per-app network and GPU use | We have not found a supported, low-cost source. | Reconsider after 1.0 |
| Desktop widgets, themes, many menu bar styles | Stats and iStat Menus do this well, and it isn't why someone would pick this app. | Not planned |
| Weather, clocks, cleanup, uninstaller | Unrelated to the core job. | Not planned |
| Remote monitoring, accounts, sync | Would break the local-only privacy promise. | Not planned |
| AI-written explanations | Fixed rules are testable, instant and work offline. | Reconsider after 1.0 |

## 3. Incident types

These thresholds are starting points, to be tuned during the beta.

| Type | Starts when | Ends when |
|---|---|---|
| **CPU overloaded** | Total CPU is at or above 85% for 30 s | Below 70% for 30 s |
| **Runaway background app** | An app that isn't in front uses at least 90% of one core for 5 min | Below 50% for 1 min, or it quits |
| **Short on memory** | macOS reports memory pressure "warning" for 30 s or "critical" for 5 s | "Normal" for 60 s |
| **Slowed by heat** | macOS reports thermal state "serious" or "critical" for 30 s | "Fair" or better for 60 s |

- An app counts as in front if it is the frontmost app, or a command running inside it. Screen drawing and the kernel are never reported as runaway apps, because they work on behalf of others.
- If the frontmost app is the main cause, the incident is recorded without a notification. Someone exporting a video knows why the Mac is busy.
- Two incidents of the same type less than 2 minutes apart are merged.
- If a runaway app also overloads the CPU, the user sees one incident, not two.
- Nothing is detected during the first 2 minutes after login or 1 minute after waking.

## 4. Explanations

### Finding the cause

For each app, compare its use during the incident with its use in the 10 minutes before. An app's share is its part of the total increase. Use absolute use instead of the increase when there is less than 1 minute to compare with, for heat (which builds up slowly), and for memory that crept up by less than 10% of the Mac's total.

An app that was already busy still counts. If one app has at least half of the total use but another has the largest increase, both are named.

| Result | Wording |
|---|---|
| One app has at least 50% of the increase | "Main cause: **Xcode**" |
| No app reaches 50%, but two or three have at least 20% | "Mostly **Docker** and **Chrome**" |
| Only one app has at least 20%, but under 50% | "Partly **Docker**. The rest was spread over many apps." |
| Nobody reaches 20%, or four or more do | "No single cause. Many apps were busy at once." |
| Over 40% can't be matched to an app | "Mostly macOS itself. We can't see further detail." |

The last row is checked first. **The app never guesses.** Saying "no single cause" is a correct result, not a failure.

### Grouping processes into apps

- Helpers count towards the app that contains them, so 40 Chrome helpers appear as "Google Chrome".
- Command line work is shown by command and terminal, for example "swift build (in Terminal)".
- Well-known system processes get plain names and a short note:

| Process | Shown as |
|---|---|
| `mds`, `mds_stores` | Spotlight: indexing your files, usually temporary |
| `backupd` | Time Machine: backing up |
| `WindowServer` | Screen drawing: often raised by many windows or displays |

## 5. Where the data comes from

Tested on an Apple M4 running macOS 27.4, as a normal user with no admin rights.

| Data | Source | Test result |
|---|---|---|
| CPU, memory, energy, disk per process | `proc_pid_rusage` | Works for 607 of 925 processes, essentially the user's own. 0.9 ms of CPU time per full pass |
| CPU and memory for the other processes | `/bin/ps` | Includes WindowServer, Spotlight and Time Machine. About 24 ms elapsed per call |
| Short-lived processes, such as compilers | Child CPU time in `proc_pid_rusage` | Works: finished children's time is credited to the parent |
| Memory pressure | `kern.memorystatus_vm_pressure_level` | Works |
| Swap | `vm.swapusage` | Works |
| Thermal state | `ProcessInfo.thermalState` | Readable. Not yet seen under real heat |
| GPU use | IOKit, `IOAccelerator` statistics | Works, but the field names are undocumented |
| Total CPU, disk and network totals | Mach, IOKit and `getifaddrs` | Standard calls, not tested here |
| Total system power, temperatures, fans | The SMC, `AppleSMC` | Works without admin rights, but the keys are undocumented and temperature keys differ per chip. Checked on an M4: power matches the battery's own telemetry. M1, M2, M3 and M5 use published key lists, untested. No fans here to test |
| Battery | IOKit, `AppleSmartBattery`, and `system_profiler` once a day for its health | Works |

**Known limits**
- `kernel_task` isn't visible to either process source. Its share is reported as "macOS itself".
- Energy and disk use are unavailable for system processes. `ps` gives only CPU and memory.
- Child CPU time can be counted twice, once live and once when the child exits. Milestone 1 must handle this.
- CPU times are in hardware ticks, not nanoseconds, on Apple Silicon and must be converted.

### Sampling and storage

How often the app looks depends on what is on screen. This is built:

| On screen | System totals and the user's processes | Other processes, through `ps` |
|---|---|---|
| Panel | 2 s | 10 s |
| Window | 3 s | 10 s |
| Nothing | 5 s | 30 s |

`ps` understates memory (85 MB for WindowServer against 502 MB in `top`), so while something is on screen the app also runs `top` once a minute. That costs about 325 ms of CPU time, too much to do all the time.

When the processor is overloaded, `ps` runs every 5 s, so that a macOS process behind it is found before the slowdown is reported. `top` also runs every 30 minutes with nothing on screen, so that memory during a slowdown is compared with like figures.

What gets saved:

| Data | Every | Kept |
|---|---|---|
| Full detail | 5 s or faster | Last 10 min, in memory |
| System averages, plus the top 10 apps by processor and by memory | 1 min | 30 days |
| Incidents with their cause and evidence | On each incident | 30 days |

Storage is a local SQLite file. A simulated 30 days came to 14.6 MB, with about 32 MB of disk writes a day. The hard cap is 100 MB, with the oldest data deleted first.

## 6. Performance limits

A performance monitor that slows the Mac down has failed, so these limits block a release.

| Measure | Limit |
|---|---|
| Average CPU, nothing open, icon only | Under 0.5% of one core, over 1 hour, including `ps` |
| Average CPU, nothing open, numbers in the menu bar | Under 1% of one core |
| Average CPU, panel open | Under 3% of one core |
| Memory, panel closed | Under 80 MB |
| Disk writes | Under 50 MB a day |
| History file | Under 100 MB |

Measured on 25 December 2026, on an M4 with about 980 processes, over 8 to 45 seconds each, including `ps` and `top`:

| | CPU, share of one core |
|---|---|
| Nothing open, three readouts in the menu bar | 0.9% |
| Panel open | About 2% |
| Overview open | About 3%, right at the limit |

These still need their one-hour run, and memory needs measuring again since the redesign.

In Low Power Mode, everything slows to every 5 s.

## 7. Privacy

- Everything stays on the Mac. No account, analytics or crash uploads.
- The only network request is the update check, which can be turned off.
- Records app and command names, but **not** command arguments, window titles, file names or websites. Arguments can contain passwords.
- "Delete all history" removes the file immediately.

## 8. Technical approach

- **Platform:** macOS 14 or later, Apple Silicon only. This keeps testing manageable, and Apple has stopped adding Intel support in new macOS versions.
- **Stack:** Swift and SwiftUI, with Swift Charts and SQLite. No Electron, because of the limits in section 6.
- **License and home:** MIT, on GitHub.
- **Distribution:** download from GitHub Releases, or build from source with one command. Launching `ps` and reading other processes isn't expected to work in the Mac App Store sandbox.

| Module | Job | Depends on |
|---|---|---|
| `Sampler` | Reads the system and returns plain values | macOS only |
| `Store` | Saves, thins out and queries history | SQLite |
| `Detector` | Turns samples into incidents | Nothing. Pure logic |
| `Explainer` | Turns an incident into a cause and wording | Nothing. Pure logic |
| `App` | Menu bar, panel, history, settings, notifications | All of the above |

`Detector` and `Explainer` never touch the system, so recorded samples can be replayed through them in tests. Heat incidents especially need this, because they are hard to trigger on demand.

**Tools:** Xcode is not required. With only Apple's command line tools, a test menu bar app using SwiftUI and Swift Charts built, signed locally, ran and passed a unit test on this Mac. It was 72 KB on disk and used 16 MB of memory. The project uses Swift Package Manager and a small script that assembles the app, with `iconutil` for the icon. One limit: since the macOS 27 SDK, SwiftUI's `@State` needs a compiler plugin that only ships with Xcode, so views keep their state in the observable `AppModel` instead.

**Signing:** without a paid Apple Developer Program membership ($99 a year), the app can't be notarized, so macOS warns people who download it and they must approve it in System Settings. Building from source avoids this. Start without the membership and add it if people use the app.

## 9. Milestones

Each one ends in something you can check.

| | Build | Done when |
|---|---|---|
| **M1** | `Sampler`, plus a small tool that prints samples | App totals match Activity Monitor within 10% over 1 minute, and the CPU limit holds |
| **M2** | `Store` and the background recorder | Runs 48 hours through sleep and a forced crash, losing at most 1 minute of data |
| **M3** | `Detector` and `Explainer` | All the scenarios below pass. This is the riskiest step |
| **M4** | Menu bar item, Now panel, Background view, notifications | Usable every day by us |
| **M5** | History window, actions, settings, first run | All features F1 to F10 are done |
| **M6** | Beta, tuning, README with screenshots, GitHub release, updates | The release checklist passes |

Left out of what's built so far: choosing how long to keep history, memory pressure as menu bar text, a severity for incidents, and a button that opens Activity Monitor. None of them is needed for the beta.

### Scenarios for M3

1. A script keeps all cores busy for 60 s: one CPU incident, naming the script.
2. A background app uses one core for 6 min: one runaway incident, naming the app.
3. An app allocates memory until pressure rises: one memory incident, naming the app.
4. A large build with many short compiler runs: names the build, not "macOS itself".
5. Spotlight reindexing: named as Spotlight, with no Quit button.
6. Eight apps each moderately busy: "No single cause".
7. A replayed heat recording: one heat incident.
8. An hour of normal browsing and video: no incidents.

### Release checklist

- All M3 scenarios pass, and every limit in section 6 is met.
- In a 2-week beta with at least 10 people, the median is no more than 2 notifications a day.
- Beta users mark at least 80% of explanations as correct, using a "Was this right?" control that stores answers locally and which they choose to send.
- No crashes in the final week of the beta.

## 10. Risks

| Risk | Response |
|---|---|
| MacPulse already does this well | Compete on being free, open source and local-only |
| The macOS warning on unsigned downloads puts people off | Explain it in the README, offer build from source, and buy the membership if there is demand |
| Explanations are wrong and users stop trusting them | Never guess, always show the evidence, and block release on the 80% target |
| Too many notifications | Cooldowns, per-app ignore, and the beta limit |
| Apple restricts `ps` or process data | Keep all system access in `Sampler`. Without `ps`, more falls under "macOS itself" |
| High CPU isn't always a problem, for example during an export | An app in front never triggers a runaway incident, and "Ignore this app" is one click |

## 11. Decisions

| Decision | Status |
|---|---|
| **Focus** | Decided: what's running in the background, and why the Mac was slow |
| **Price** | Decided: free and open source on GitHub |
| **License** | Decided: MIT, the same as Stats |
| **Name** | Decided: Performance, in the repository `performance-macos` |
| **Intel Macs** | Left out. Add only if there is clear demand |
