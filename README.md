<img src="assets/icon.svg" width="96" height="96" alt="">

# Performance

CPU, GPU, RAM, power and temperatures in your menu bar, and an answer to "why was
my Mac slow?"

Performance is a free, open source menu bar monitor for Apple silicon Macs. It
shows the numbers you'd expect from one, keeps a record of slowdowns, and names the
app behind each of them, even if you only look hours later.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview-light.png" width="800" alt="The Overview screen. Cards show CPU at 58 percent, RAM at 71 percent, total system power at 20.1 watts, GPU, temperatures and network, each with a graph.">
</picture>

## In your menu bar

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-cpu-dark.png">
  <img src="docs/images/panel-cpu-light.png" width="270" alt="The panel with CPU selected: 58 percent, 67 degrees, a two-minute graph, every core and the five busiest apps.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-memory-dark.png">
  <img src="docs/images/panel-memory-light.png" width="270" alt="The panel with RAM selected: 71 percent, a switch between percent and GB, and what the memory is used for.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-power-dark.png">
  <img src="docs/images/panel-power-light.png" width="270" alt="The panel with Power selected: 20.1 watts for the whole Mac, the battery, and temperatures.">
</picture>

- **Pick your readouts:** CPU, GPU, RAM, total system power, CPU and GPU
  temperature, network and battery.
- **Use and temperature in one:** CPU and GPU show their temperature below their
  use, which saves menu bar space. Settings can split them up.
- **Click for details:** graphs, every core, what uses your RAM, all temperatures,
  battery health, and the apps using the most.
- **RAM your way:** `71%` or `11.4/16.0 GB`, everywhere at once.
- **Total system power** is what your whole Mac uses, including its display.

## Why was my Mac slow?

Performance records quietly in the background and looks for four things:

| | Noticed when |
|---|---|
| **CPU overloaded** | The whole CPU is at least 85% busy for 30 seconds |
| **Busy in the background** | An app you're not using keeps a CPU core busy for 5 minutes |
| **Short on memory** | macOS reports that memory is running low |
| **Slowed by heat** | macOS slows your Mac to cool it down |

For each one it compares every app with the ten minutes before, and tells you who
made the difference. If no app stands out, it says so instead of guessing.

- **Look back 30 days.** Drag across the graph to see what was using your Mac at
  any time, slowdown or not.
- **One notification per slowdown**, and none when the cause is the app you're
  using. Each kind can be turned off, and apps that are meant to be busy ignored.
- **Do something about it.** Quit the app, or copy a short report to send to someone.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png">
  <img src="docs/images/history-light.png" width="800" alt="The History screen. A graph of the past 24 hours marks two slowdowns. The selected one says: Short on memory, today, 2:02 PM to 2:09 PM. Main cause: Safari. Safari grew from 3.1 GB to 7.8 GB.">
</picture>

## What's running?

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/apps-dark.png">
  <img src="docs/images/apps-light.png" width="800" alt="The Apps screen. A list of everything running shows swift-build at 42 percent, then Safari, Spotlight index and Screen drawing, each with a short description.">
</picture>

- **One sentence first.** Open the app to read "All quiet", "Xcode is
  keeping your Mac busy" or "Memory is running low".
- **Everything running, grouped.** Forty browser helpers become one browser. A
  build includes the compilers it started.
- **Plain names for macOS processes.** `mds_stores` is "Spotlight index: Indexes
  your files for search. Usually temporary".
- **Now and over the past hour.** Spot the app that has been quietly busy, not
  just the one that's busy this second.

## Light on your Mac

A performance monitor shouldn't be the thing slowing you down. Measured on an M4
Mac with about 980 processes running, including the system tools it calls:

| | Share of one CPU core |
|---|---|
| Live numbers in the menu bar, recording | 0.9% |
| Panel open | about 2% |
| Overview open | about 3% |

## Private

Performance makes no network requests. It needs no account, admin password or
special permissions. It reads app and process names but never command arguments,
window titles or file names.

History stays on your Mac, in `~/Library/Application Support/Performance`, and is
deleted after 30 days. **Settings > History** removes it straight
away.

## Install

Performance is early, and there's no download yet. Building it takes about a
minute and doesn't need Xcode, only Apple's Command Line Tools
(`xcode-select --install`).

```sh
git clone https://github.com/fncyyy/performance-macos.git
cd performance-macos
INSTALL=1 scripts/build.sh
```

This puts Performance in your Applications folder and opens it. You need macOS 14
or later and an Apple silicon Mac.

If the icon doesn't appear on macOS 26 or later, turn Performance on in
**System Settings → Menu Bar**. To see the window without the icon, open the app
again.

## Reading the numbers

- **CPU** is a share of your whole Mac, so everything adds up to 100%.
  Activity Monitor counts each core as 100%. Hover over a number to see its version.
- **A `~` before memory** means "at least this much". Exact figures for macOS
  processes arrive a moment after you open the app.
- **CPU temperature** is the average of its cores, as in other monitors. Checked on an
  M4. Sensors differ between chips, so please report odd values on others.
- **GPU use per app** isn't shown, because macOS has no supported way to read it.
- **macOS kernel** is whatever no visible process accounts for. macOS doesn't say
  what the kernel itself is doing.

## What's next

Trying it on more Macs, tuning when it speaks up, and a ready-made download. If it
blames the wrong app or bothers you for no reason,
[open an issue](https://github.com/fncyyy/performance-macos/issues) with the text
from **Copy Report**. The [spec](docs/SPEC.md) has the plan.

## Contributing

Bug reports and ideas are welcome. An easy way to help is naming a macOS process in
[SystemCatalog.swift](Sources/PerformanceCore/SystemCatalog.swift). Only add ones
you're sure about.

```sh
scripts/test.sh                                          # tests
scripts/build.sh                                         # build/Performance.app
swift run -c release performance-probe 10                # print what the app sees
swift run -c release performance-probe --sensors         # print every sensor it reads
build/Performance.app/Contents/MacOS/Performance --demo  # run with made-up data
build/Performance.app/Contents/MacOS/Performance --render docs/images  # redraw the images above
```

## License

[MIT](LICENSE)
