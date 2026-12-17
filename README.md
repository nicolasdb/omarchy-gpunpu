# GPU and NPU

![The GPU and NPU popup on a Ryzen AI 7 350](preview.png)

A small Omarchy bar widget for AMD Ryzen AI laptops: a load sparkline for the
integrated GPU, and an NPU indicator that stays dim while the NPU sleeps and
lights up (with its load) when something uses it.

Click it for details:

- **GPU:** load, clock, temperature, power, video engine use, dedicated
  (BIOS-reserved) and shared (borrowed system RAM) memory
- **NPU:** asleep or awake, load, clock, power, memory bandwidth, firmware,
  and which of your programs have it open
- **Chip:** total package power and temperature

## How it reads the hardware

Everything comes from sysfs, with no extra tools or root:

- `gpu_metrics` (format v3.0, as on Strix and Krackan APUs), decoded in QML:
  GPU, video, NPU per-column activity, clocks, power and temperatures in one
  read per tick
- `gpu_busy_percent` as a fallback when there is no v3.0 table
- the NPU's `power/runtime_status` (from the `amdxdna` driver) for asleep/awake
- `mem_info_*` and the NPU's `fw_version`, only while the popup is open

The bar starts no processes. `discover.sh` runs once at start to find the
devices; `npu-clients.sh` runs every 2 s only while the popup is open.
Nothing touches the network.

## Requirements

- Omarchy with shell plugin support
- An AMD APU (`amdgpu` driver). The NPU part needs the `amdxdna` driver and
  hides itself when there is no NPU.

Tested on a Framework Laptop 13 (Ryzen AI 7 350, Radeon 860M, "NPU Krackan 1").

## Settings

```bash
omarchy bar set github.nicolasdb.gpunpu sampleInterval 2000   # ms between readings (500–10000)
omarchy bar set github.nicolasdb.gpunpu sampleCount 16        # sparkline length (6–32)
omarchy bar set github.nicolasdb.gpunpu showNpu false         # hide the NPU indicator
```

## Tests

```bash
node tests/model.test.js
```

## Install

```bash
omarchy plugin add https://github.com/nicolasdb/omarchy-gpunpu.git --enable
```

## Remove

```bash
omarchy plugin remove github.nicolasdb.gpunpu
```

This deletes the plugin folder and takes the widget off the bar. The plugin
writes no files of its own, so there is nothing else to clean up.

## Dependencies

None beyond Omarchy itself: `bash`, `find` and `awk` (used by the two helper
scripts) ship with every install, and the hardware data comes from the
`amdgpu` and `amdxdna` kernel drivers.
