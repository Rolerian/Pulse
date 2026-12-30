# Pulse

Pulse is a small native macOS menu bar monitor. It shows network throughput, CPU load, CPU and system board temperatures, and the top processes by network and CPU usage.

![Pulse dashboard rendered with demo data](docs/images/dashboard-demo.png)

Dashboard rendered with fictional demo values and process names.

![Pulse menu bar showing download and upload rates, CPU load, temperatures and a VPN badge](docs/images/menu-bar.png)

Menu bar (Russian localization): network rates, CPU load, CPU and board temperatures, and the VPN indicator.

[Русская версия](README.ru.md)

## Pulse 1.6 (8)

[Source release](https://github.com/Rolerian/Pulse/releases/tag/v1.6) · [Changes](CHANGELOG.md)

Pulse 1.6 is a source-only release. Follow the build instructions below using the source code from tag `v1.6`.

## Settings · 1.7 in development

Build the current branch and choose Settings… from the Pulse menu. The v1.6 tag contains the previous interface.

- Choose compact mode or individual metrics. The preview uses example values. Hidden metrics remain in the dashboard. When nothing is visible, a Pulse icon keeps the menu accessible.
- Toggle the VPN and PROXY badges independently. They appear only when Pulse detects the corresponding route or proxy settings.
- Edit thresholds next to each metric. Zero disables highlighting. Temperature controls are hidden on unsupported models. Existing thresholds are preserved.
- To launch at login, move Pulse to Applications, open it there and enable Launch at login. If prompted, allow it in System Settings under Login Items.
- Apply saves your changes. Cancel discards them. Resetting the display and thresholds leaves launch at login unchanged.

![Pulse settings](docs/images/settings-en.png)

## Features

- Download and upload rate for the interface that carries the traffic, updated about once per second.
- Overall CPU load.
- CPU temperature and system board reading from AppleSMC; on Mac17,3 and Mac17,4 the board sensor (TCHP) is labelled "Power zone".
- Top three processes by download, upload and CPU while the dashboard is open.
- VPN and system proxy indicators based on local routing and proxy settings.
- Per-metric highlight thresholds, stored locally. CPU is highlighted after staying at or above its threshold for five seconds; a threshold of 0 disables highlighting for that metric.

## Requirements

- macOS 13 or later. This is the deployment target; launch on macOS 13 has not been tested yet.
- For source builds only, Xcode Command Line Tools with Swift 6 (`xcrun swiftc`).
- Apple Silicon Mac (`arm64`). Intel Macs are not supported; `build.sh` exits on them and produces an `arm64`-only binary.

There are no third-party dependencies.

## Build

From the project root:

```bash
./build.sh
```

The script requires Apple Silicon, builds `build/Пульс.app` as an `arm64` binary, signs it ad hoc and verifies the signature of the installed bundle. An optional argument sets the output directory:

```bash
./build.sh /path/to/output
```

Repeated builds replace the whole app bundle, so resources removed from `Resources/` do not linger. Other files in the output directory are kept.

Run the app with `open build/Пульс.app`. It lives in the menu bar and has no Dock icon.

## Tests

Headless checks need no graphical session:

```bash
./Tests/check-unit.sh
```

They cover nettop CSV parsing (both trailing-comma forms, commas in names, midnight, empty and corrupted output, and zero activity), process ranking, proxy flags, CPU warning timing, byte and CPU counters, interface changes, sleep pauses, threshold persistence and localization key coverage.

The graphical menu test requires a logged-in graphical session:

```bash
./Tests/check-menu.sh
```

It creates temporary status items, opens and closes the dashboard twice, checks that the menu window appears on screen, and verifies the badge widths and hidden temperature columns on unsupported models.

GitHub Actions runs the headless tests, the arm64 build, signature and architecture checks, and the repeated-build scenario on pushes and pull requests (`.github/workflows/ci.yml`). The graphical test is not run there because it needs a logged-in display session.

## Metrics

| Reading | How it is measured | Notes |
| --- | --- | --- |
| Download / Upload | Byte counters of the selected interface, read once a second | Decimal units: 1 KB/s = 1000 B/s. The first sample after launch or a network change is shown as "—". Only one uplink is measured, so traffic crossing both an uplink and a VPN interface is not counted twice. |
| CPU load | Tick deltas from `host_statistics` | Whole-machine load, not per core. A pause longer than five seconds (for example, system sleep) skips that interval. |
| CPU temperature | AppleSMC sensors | The maximum of the available CPU sensors is shown. On unsupported Apple Silicon models sensor initialization is skipped, the menu bar omits the temperature columns and the dashboard explains that temperatures are not supported. A temporary SMC failure shows "—" and is retried every three seconds. |
| System board | AppleSMC `TCHP` on Mac17,3/Mac17,4 | On Mac17,3 and Mac17,4 this zone is labelled "Power zone". |
| Top processes | `proc_pid_rusage` for CPU, `nettop` for network | Sampled only while the dashboard is open. 100% means one fully used logical CPU core. A process named openvpn is marked as a VPN tunnel; tunnel traffic may also appear under the apps using it. |

Temperatures are read about every three seconds. Threshold defaults: CPU 90%, CPU temperature 90 °C, system board 70 °C, download and upload disabled. Traffic thresholds are in MB/s (1 MB/s = 1,000,000 B/s). Thresholds can be changed in "Settings…" in the menu and are stored in `UserDefaults`.

## Compatibility

Verified on 2026-12-28:

| Mac / system | Result |
| --- | --- |
| Mac17,4, macOS 27.2.1, Swift 6.4.4 | Clean arm64 build, ad hoc signing, unit tests, menu test, CPU and power-zone temperatures, process rankings passed |
| Mac17,3 | Sensor profile exists in the code; no physical check |
| Other Apple Silicon | No sensor profile: SMC is not initialized and temperature fields are hidden; launch not tested |
| Intel | Not supported; `build.sh` requires Apple Silicon |
| macOS 13 | Minimum deployment target; not tested |

## Privacy

Pulse does not send data anywhere. There is no analytics, telemetry, account, crash reporting or auto-update. The app reads local counters, interface names, routes, system proxy flags, SMC sensors and the process list; the only helper it runs is `/usr/bin/nettop`, and only while the dashboard is open. Pulse stores thresholds and menu bar preferences in `UserDefaults` under `local.pulse.menubar`. macOS manages launch at login.

Screenshots in issues should use demo data: a real dashboard can show the names of your running processes and network interfaces.

## VPN and proxy indicators

- **VPN** is shown when a non-loopback route through a tunnel-like interface (`utun`, `ppp`, `ipsec`, `tun`, `tap`) is present.
- **Proxy** is shown when one or more system proxy flags are enabled: HTTP, HTTPS, SOCKS, PAC or WPAD.

These are indicators only. Pulse does not check whether a proxy is reachable or whether all traffic goes through a VPN, so the badges are not a security or privacy guarantee.

## Known limitations

- Temperatures are available only on Mac17,3 and Mac17,4. On other Apple Silicon models the app skips SMC initialization and hides the temperature fields; launch on those models and on macOS 13 is untested.
- VPN/proxy badges describe routing and system flags, not connectivity or traffic coverage.
- In a preliminary 10-minute test with the standard menu on Mac17,4, Pulse and nettop averaged 2.56% of one CPU core. Rankings can be unavailable if nettop returns incomplete data.
- Known issues are tracked in the [issue tracker](https://github.com/Rolerian/Pulse/issues).

## Issues and contributing

Bug reports and feature requests: <https://github.com/Rolerian/Pulse/issues>.

Please include the app version, macOS version, Mac model identifier and steps to reproduce. Do not include serial numbers, IP addresses or full process lists. The bug report template asks for the same details. Pull requests are welcome; keep the existing code style and run the tests above.

## License

[MIT](LICENSE) © 2026 Rolerian

[Contributing](CONTRIBUTING.md) · [Report a vulnerability](SECURITY.md)
