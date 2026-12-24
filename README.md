<img src="assets/icon.svg" width="96" height="96" alt="">

# Performance

Find out why your Mac was slow, and what it's doing in the background, in plain
language.

Performance is a free, open source menu bar app. It notices when your Mac slows
down and names the app behind it, even if you only look hours later. It also turns
Activity Monitor's hundreds of processes, with names like `mds_stores`, into a
short list of apps and what the rest are for.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png">
  <img src="docs/images/history-light.png" width="800" alt="The History screen. A graph of the past 24 hours marks two slowdowns. The selected one says: Short on memory, today, 2:02 PM to 2:09 PM. Main cause: Safari. Safari grew from 3.1 GB to 7.8 GB.">
</picture>

## Why was my Mac slow?

Performance records quietly in the background and looks for four things:

| | Noticed when |
|---|---|
| **Processor overloaded** | The whole processor is at least 85% busy for 30 seconds |
| **Busy in the background** | An app you're not using keeps a processor core busy for 5 minutes |
| **Short on memory** | macOS reports that memory is running low |
| **Slowed by heat** | macOS slows your Mac to cool it down |

For each one it compares every app with the ten minutes before, and tells you who
made the difference. If no app stands out, it says so instead of guessing.

- **Look back 30 days.** Drag across the graph to see what was using your Mac at
  any time, slowdown or not.
- **One notification per slowdown**, and none when the cause is the app you're
  using. Each kind can be turned off, and apps that are meant to be busy ignored.
- **Do something about it.** Quit the app, or copy a short report to send to someone.

## What's running?

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
  <img src="docs/images/window-light.png" width="800" alt="The Running Now screen. A list of everything running shows swift-build at 42 percent, then Safari, Spotlight index and Screen drawing, each with a short description.">
</picture>

- **One sentence first.** Click the menu bar icon to read "All quiet", "Xcode is
  keeping your Mac busy" or "Memory is running low".
- **Everything running, grouped.** Forty browser helpers become one browser. A
  build includes the compilers it started.
- **Plain names for macOS processes.** `mds_stores` is "Spotlight index: Indexes
  your files for search. Usually temporary".
- **Now and over the past hour.** Spot the app that has been quietly busy, not
  just the one that's busy this second.
- **The rest of the Mac.** Graphics, memory, disk, network and heat.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
  <img src="docs/images/panel-light.png" width="340" alt="The menu bar panel, with a processor graph, memory, disk, network and heat, the latest slowdowns, and the five apps using the most.">
</picture>

## Light on your Mac

A performance monitor shouldn't be the thing slowing you down. Measured on an M4
Mac with about 980 processes running, including the system tools it calls:

| | Processor, share of one core | Memory |
|---|---|---|
| In the menu bar, recording | 0.45% | 15 MB |
| Panel open | 1.7% | 29 MB |
| Window open | 2.3% | 57–105 MB |

## Private

Performance makes no network requests. It needs no account, admin password or
special permissions. It reads app and process names but never command arguments,
window titles or file names.

History stays on your Mac, in `~/Library/Application Support/Performance`, and is
deleted after 30 days. **Delete All History** in the settings menu removes it
straight away.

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

- **Processor** is a share of your whole Mac, so everything adds up to 100%.
  Activity Monitor counts each core as 100%. Hover over a number to see its version.
- **A `~` before memory** means "at least this much". Exact figures for macOS
  processes arrive a moment after you open the app.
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
build/Performance.app/Contents/MacOS/Performance --demo  # run with made-up data
build/Performance.app/Contents/MacOS/Performance --render docs/images  # redraw the images above
```

## License

[MIT](LICENSE)
