# RFID Relay Attack — FPGA Signal-Domain Relay with Adjustable Delay

An FPGA-based platform that relays **ISO/IEC 14443** (13.56 MHz) contactless
communication between a reader and a target, while inserting a **precisely
adjustable delay**. The goal is to reproduce a relay attack in the *signal
domain* (without demodulating the carrier) and to use the controllable delay
to evaluate timing-based countermeasures (Frame Delay Time / distance
bounding).

Developed at **IETR — Université de Rennes** (in collaboration with **ANSSI**).
This repository continues the graduation internship of **Maya Zaaroura**
("Development of Relay Attacks on RFID Devices").

> ⚠️ **Research / educational use only.** This project is a security-evaluation
> tool built in a supervised academic context. Do not use it against systems
> you do not own or are not authorized to test.

---

## Table of contents

1. [Overview](#overview)
2. [Hardware](#hardware)
3. [How it works](#how-it-works)
4. [Repository structure](#repository-structure)
5. [FPGA register map](#fpga-register-map)
6. [Build the bitstream](#build-the-bitstream)
7. [Load the bitstream on the board](#load-the-bitstream-on-the-board) ← *the tricky part*
8. [Control the relay and the delay](#control-the-relay-and-the-delay)
9. [Test procedure](#test-procedure)
10. [Current results](#current-results)
11. [Troubleshooting](#troubleshooting)

---

## Overview

A relay attack forwards a contactless transaction between a legitimate reader
and a legitimate card that are physically far apart, defeating the proximity
assumption of ISO 14443. The only reliable signature of a relay is the **extra
delay** it introduces — which is exactly what timing-based countermeasures try
to measure.

This platform keeps the whole relay in the **signal domain**: the 13.56 MHz
carrier is digitized (ADC), passed through the FPGA, and re-emitted (DAC)
**without demodulation**. A programmable number of clock cycles of delay is
inserted in the digital path, configurable at run time, which makes it possible
to sweep the delay and find the threshold at which a reader rejects the
transaction.

---

## Hardware

| Element | Description |
|---|---|
| **Processing unit** | Red Pitaya **STEMlab 125-14** (Xilinx **Zynq-7010**, `xc7z010clg400-1`), board profile `z10_125` |
| **Reader side** | Proxmark3 (Iceman firmware) — generates the field and runs the ISO 14443 protocol |
| **Target** | NFC device under test (e.g. a phone) |
| **RF front-end** | 4 PCB loop antennas tuned to 13.56 MHz (2 RX/TX pairs), connected by SMA |
| **ADC/DAC** | 2 × 14-bit inputs + 2 × 14-bit outputs, 125 MS/s |

**Toolchain:** Xilinx **Vivado 2025.2**, Red Pitaya OS **2.0x**.

---

## How it works

```
   Reader (PCD)                 Red Pitaya (Zynq-7010)                 Target (PICC)
  ┌───────────┐     IN1    ┌──────────────────────────────┐   OUT1  ┌───────────┐
  │ Proxmark3 │ ─────────► │  ADC ─► [delay FIFO] ─► DAC   │ ──────► │   phone   │
  │           │ ◄───────── │  DAC ◄─ [delay FIFO] ◄─ ADC   │ ◄────── │   / card  │
  └───────────┘    OUT2    └──────────────────────────────┘   IN2   └───────────┘
                         (signal-domain passthrough, no demodulation)
```

- Channel **A**: `IN1 → OUT1` (reader → target)
- Channel **B**: `IN2 → OUT2` (target → reader)
- Each direction has its **own delay line** (a circular buffer in Block RAM),
  so the delay of each direction can be set independently.
- The delay is created purely in the digital domain by holding each sample for
  a configurable number of 8 ns clock cycles before re-emitting it.

---

## Repository structure

```
.
├── rtl/rtl/classic/
│   ├── red_pitaya_hk.v            # House Keeping — adds the delay control registers
│   └── red_pitaya_delay_fifo.v    # Adjustable-delay line (BRAM circular buffer)   [new module]
├── prj/relay_project/
│   └── rtl/red_pitaya_top.sv      # Top level — instantiates the two delay lines + DAC mux
└── README.md
```

> The two edited files (`red_pitaya_hk.v`, `red_pitaya_top.sv`) are forked from
> the official Red Pitaya FPGA sources (release 2025.2 / `v0.94`); the delay
> module and its registers are the additions of this project.

---

## FPGA register map

Memory-mapped in the House Keeping block (base `0x40000000`), read/written over
SSH with the Red Pitaya `monitor` utility.

| Address | Name | Width | Role |
|---|---|---|---|
| `0x4000000C` | `digital_loop` | 2 bits | bit[1]=1 → native ADC→DAC passthrough (`IN1→OUT1` **and** `IN2→OUT2`) |
| `0x40000038` | `relay_delay_a` | 12 bits | delay of channel **A** (reader→target), in clock cycles |
| `0x4000003C` | `relay_delay_b` | 12 bits | delay of channel **B** (target→reader), in clock cycles |
| `0x40000040` | `relay_delay_en` | 1 bit | bit[0]=1 → enable the adjustable-delay path (takes priority over `digital_loop`) |

**Delay resolution:** 1 cycle = **8 ns** (125 MHz clock).
**Max delay:** set by the FIFO depth `DEPTH` (power of 2) in `red_pitaya_top.sv`.
With `DEPTH = 1024` → up to **1023 cycles ≈ 8.19 µs per channel**. Increase
`DEPTH` (and the register width beyond 4095 cycles) to reach larger delays —
bounded by the Zynq-7010 Block RAM (~2.1 Mbit, i.e. a few hundred µs at most).

---

## Build the bitstream

1. Open the Vivado project `prj/relay_project` (Vivado 2025.2).
2. **Run Synthesis → Run Implementation → Generate Bitstream.**
   Produces `.../relay_project/build/redpitaya.runs/impl_1/red_pitaya_top.bit`.

> A timing failure on the ASG module (250 MHz AXI path) is pre-existing in this
> fork and does not affect the relay datapath (125 MHz); the bitstream still
> generates and runs.

3. Convert the `.bit` to the byte-swapped `.bit.bin` the FPGA manager expects,
   with **bootgen** (the raw `.bit` is rejected: *"could not find a sync word"*):

   ```bat
   set PATH=%PATH%;C:\AMDDesignTools\2025.2\Vivado\bin
   cd ...\relay_project\build\redpitaya.runs\impl_1

   :: red_pitaya_top.bif
   ::   all:
   ::   {
   ::       red_pitaya_top.bit
   ::   }
   bootgen -image red_pitaya_top.bif -arch zynq -process_bitstream bin -o red_pitaya_top.bit.bin -w on
   ```

4. Copy `red_pitaya_top.bit.bin` to the board: `scp red_pitaya_top.bit.bin root@<board-ip>:/root/`

---

## Load the bitstream on the board

> **Do NOT load with `fpgautil -b <file>` alone.** On Red Pitaya OS 2.x this
> reconfigures the PL underneath the running drivers and **reboots the board**.
> Use the official `overlay.sh` mechanism, which first removes the active
> device-tree overlay and then loads the bitstream *with* its overlay.

Because this design adds no new AXI peripheral (only registers inside the
existing House Keeping block), the **v0.94 device-tree overlay is compatible**
with our bitstream. Create a dedicated FPGA config and load it:

```bash
# /opt/redpitaya is a read-only vfat partition — remount it writable
mount -o remount,rw /opt/redpitaya

# Create a "relay" config from the official v0.94 one (board profile: z10_125)
mkdir -p /opt/redpitaya/fpga/z10_125/relay
cp /opt/redpitaya/fpga/z10_125/v0.94/fpga.dtbo     /opt/redpitaya/fpga/z10_125/relay/
cp /opt/redpitaya/fpga/z10_125/v0.94/git_info.txt  /opt/redpitaya/fpga/z10_125/relay/
cp /root/red_pitaya_top.bit.bin                    /opt/redpitaya/fpga/z10_125/relay/fpga.bit.bin

# Load it through the official script (handles overlay removal + reload)
/opt/redpitaya/sbin/overlay.sh relay
```

Verify our bitstream is really active:

```bash
uptime                       # must stay high — no reboot
monitor 0x40000040 0x1
monitor 0x40000040           # must read 0x00000001  → our build is loaded
```

> **After every reboot**, just re-run `/opt/redpitaya/sbin/overlay.sh relay`.
> **Do not open the Red Pitaya web apps** (Oscilloscope, Generator…) during a
> session — they reload the default FPGA and overwrite this bitstream.

---

## Control the relay and the delay

All commands run over SSH on the board.

```bash
# --- Basic relay via the adjustable-delay path (delay = 0 → transparent) ---
monitor 0x4000000C 0x0        # disable native digital_loop
monitor 0x40000038 0x0        # channel A delay = 0
monitor 0x4000003C 0x0        # channel B delay = 0
monitor 0x40000040 0x1        # enable the delay path

# --- Sweep the delay on channel A (reader → target). 1 cycle = 8 ns ---
monitor 0x40000038 0x32       # 50   cycles = 0.4 µs
monitor 0x40000038 0x64       # 100  cycles = 0.8 µs
monitor 0x40000038 0x1F4      # 500  cycles = 4   µs
monitor 0x40000038 0x3E8      # 1000 cycles = 8   µs
monitor 0x40000038            # read back the current value

# --- Back to transparent relay ---
monitor 0x40000040 0x0
```

Hex ↔ delay cheat-sheet: `0x1`=8 ns, `0xA`=80 ns, `0x32`=0.4 µs, `0x64`=0.8 µs,
`0xC8`=1.6 µs, `0x1F4`=4 µs, `0x3E8`=8 µs.

---

## Test procedure

1. Load the bitstream (`overlay.sh relay`) and confirm `0x40000040` reads `0x1`.
2. Place the reader and target against their antennas.
3. **Sanity check** — set both delays to 0, enable the path, and confirm the
   target is still detected by the reader (`hf search` on the Proxmark3). At
   delay 0 the relay must behave like a direct relay.
4. **Sweep** — increase `relay_delay_a` step by step, testing detection after
   each value. Record *pass / fail* for every delay.
5. The value at which the reader stops detecting the target is the **rejection
   threshold** (the FDT tolerance of that reader) — the core measurement.

---

## Current results

- ✅ Signal-domain relay working end-to-end; ISO 14443 communication relayed and
  validated with a phone.
- ✅ Adjustable-delay module running on hardware; delay applied in real time and
  verified by register read-back.
- ✅ Bitstream loading made reliable via `overlay.sh` (previously, loading rebooted
  the board).
- ℹ️ With a **phone** target, communication survives the tested delays (≥ 16 µs
  round-trip): a phone negotiates a large Frame Waiting Time (ISO 14443-4), so no
  rejection threshold is reached in the delay range of the current build. Finding
  a strict threshold requires a target with tight ISO 14443-3 timing and/or a
  deeper delay buffer.

---

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Invalid bitstream, could not find a sync word` | Raw `.bit` loaded — convert with `bootgen -process_bitstream bin` and load the `.bit.bin`. |
| SSH drops + board reboots on load | `fpgautil -b` used alone → reconfigures PL under live drivers. Use `overlay.sh relay`. |
| `Failed to apply Overlay` | An overlay is already active; `overlay.sh` removes it first — use the script rather than `fpgautil -o` by hand. |
| `0x40000040` reads `0x0` after it read `0x1` | A web app (or a reboot) reloaded the default FPGA. Re-run `overlay.sh relay`; don't open the web apps. |
| `Read-only file system` under `/opt/redpitaya` | `mount -o remount,rw /opt/redpitaya` first (it is vfat). |

Useful inspection:

```bash
cat /tmp/update_fpga.txt                   # last overlay.sh load log
cat /tmp/loaded_fpga.inf                   # name of the loaded FPGA config
ls  /configfs/device-tree/overlays/        # active overlays ("Full" = FPGA, "Led" = system)
dmesg | tail -20
```
