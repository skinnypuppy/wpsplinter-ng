# wpsplinter-ng

**STATUS: WORK IN PROGRESS** — the pipeline works end-to-end on the firmwares
tested so far (2 of 3 fully automated, 1 correctly identified as needing a
manual port), but the set of verified router builds is tiny. Do not assume a
profile works on a router until the emulator signs off on it **and** you
verified it against hardware you own. This README is the running log of what
we know, what works, what doesn't, and what you need on your box to go from
"a firmware file" to "a tested exploit profile".

Automated per-firmware porting of the Broadcom WPS EAP-WSC fragment
reassembly buffer overflow (Quentin Kaiser's broadcom-wps research,
PoC base: ricardojoserf/WPSplinter).

```
firmware image (.chk/.img/.bin)
        │  binwalk3 (+ jefferson / sasquatch)
        ▼
extracted rootfs ──► wps_monitor / libwps.so
        │  profiler.py   (symbol-free static analysis: capstone)
        ▼
profile JSON  (buffer_addr, STA base, hijack site, frag2_preserve, …)
        │  emu_harness.py   (Unicorn: runs the REAL firmware code)
        ▼
[+] EXPLOIT CHAIN EXECUTED UNDER EMULATION
        │  WPSplinter.py -p profile.json --mode check|rce   (scapy, live)
        ▼
your own lab router
```

---

## Host tooling (what you need installed, and why)

| Tool | Stage | Why / notes |
|---|---|---|
| `binwalk3` (3.x) | extraction | unwraps `.chk` / `.img` (zip-wrapped) / raw `.bin` and carves the filesystems. The profiler calls it recursively until WPS binaries surface. |
| `jefferson` | extraction | binwalk's backend for **JFFS2** rootfs (most Broadcom DSL/router builds). Must be on `PATH` (`~/.local/bin` counts). |
| `sasquatch` | extraction | needed for **squashfs** rootfs (D-Link and many others). binwalk silently skips squashfs without it — if your extraction finds nothing, this is the usual suspect. |
| `capstone` (python) | static analysis | the profiler is 100% symbol-free instruction analysis; no Ghidra, no IDA, no r2 needed. |
| `unicorn` (python, 2.x) | verification | `emu_harness.py` maps the real PT_LOAD segments and executes the real reassembly code against the exploit fragments. |
| `scapy` (python) | live exploitation | frame injection/sniffing inside WPSplinter itself. |
| python 3.8+ | all | everything is stdlib + the above. |

On **Gentoo/Pentoo, emerge everything — do not pip install into the system**:

```bash
emerge app-misc/binwalk app-arch/sasquatch sys-fs/jefferson \
       dev-libs/capstone dev-util/unicorn dev-python/scapy
```

(`dev-libs/capstone` and `dev-util/unicorn` ship the python bindings; the
python modules are what `profiler.py`/`emu_harness.py` import.) If `sys-fs/jefferson`
gives you trouble on your box — as it did on ours — `uv tool install jefferson`
is a clean fallback that keeps it out of the system python and on `PATH`
(`~/.local/bin`).

Debian/Kali: `apt install binwalk python3-capstone python3-scapy python3-unicorn`
plus jefferson/sasquatch (jefferson/sasquatch via pip/uv or built from source).

Extraction quick-check that your toolchain works:

```bash
binwalk3 yourfw.img        # you want to see JFFS2 / SquashFS lines
which jefferson sasquatch  # both should resolve
```

---

## Usage

```bash
# 1. profile a firmware (any container format; recursion is built in)
python3 profiler.py /path/to/firmware.chk -o profiles/myfw.json

# 2. verify the exploit chain against the REAL firmware code in emulation
python3 emu_harness.py profiles/myfw.json

# 3. if the harness prints [+] EXPLOIT CHAIN EXECUTED UNDER EMULATION:
sudo python3 ../WPSplinter/WPSplinter.py -i wlan1mon -b <BSSID> \
     -p profiles/myfw.json --mode check        # non-destructive test
#    --mode rce                                 # exploitation
#    --mode oracle                              # crash-verify buffer addr
```

## airgeddon integration

The repo ships the airgeddon plugin (`airgeddon-plugin/wpsplinter.sh`) that
surfaces the exploit as a menu entry in airgeddon's WPA attacks menu
("WPSplinter - Broadcom WPS RCE (check/exploit)"). Install with:

```bash
./airgeddon-plugin/install.sh /usr/share/airgeddon/plugins   # or your clone's plugins dir
# deps: distro packages first (see tooling table above); PEP 668 distros:
# libraries via a venv (uv venv / python3 -m venv), CLI tools via uv/pipx
```

The plugin validates python3/scapy/tool paths, then launches WPSplinter with
the profile. Retarget via environment variables (no plugin edits needed):

- `WPWPSPLINTER_TOOL` — path to `WPSplinter.py`
- `WPWPSPLINTER_PROFILE` — profile JSON for the target's firmware build
- `WPWPSPLINTER_MODE` — `check` (default) / `rce` / `oracle`

Python dependencies for this repo are pinned in `requirements.txt`
(`capstone`, `unicorn`, `scapy`). Install order of preference: **distro
packages first** (Gentoo/Pentoo: emerge; Debian/Kali: apt — the same applies
to binwalk/jefferson/sasquatch). If your distro does not package one, note
that modern distros are PEP 668 externally-managed and plain `pip` will
refuse: put the libraries (`capstone`, `unicorn`, `scapy`) in a dedicated
venv (`uv venv` or `python3 -m venv`), and install CLI tools
(`jefferson`) with `uv tool install` / `pipx install`.

---

## Harness verdicts

Read the harness output like this:

| Harness result | Meaning | Next step |
|---|---|---|
| `[+] EXPLOIT CHAIN EXECUTED UNDER EMULATION` | profile addresses verified against this exact binary | live `--mode check` on your own AP |
| `layout_verified=False` / `status: layout-mismatch` | different implementation generation — the struct layout does not match the known offset table | needs a manual RE session (see findings below); profile is deliberately left unverified |
| `status: unverified` / `buffer_addr: null` | STA chain not statically derivable (runtime-allocated buffer) | live `--mode oracle` against the device, or extend the profiler |

---

## Findings so far (the running log)

Three Broadcom-SDK firmwares profiled to date:

| Firmware | Container | WPS impl. generation | Result |
|---|---|---|---|
| Netgear DGN2200v4 1.0.0.126 | `.chk` | gen-2 | ✅ fully automatic: buffer `0x4526B4`, STA `0x451EA0`, hijack `jalr 0x421218`; emu chain executes (shellcode → `open("/tmp/wpspwn")` syscall) |
| Netgear DGND3700v2 1.1.00.26 | `.img` (zip-wrapped bin) | gen-2, shifted ctx | ✅ fully automatic: buffer `0x452674`, STA `0x451E60`, ctx slot `0x2EB4`, hijack `jalr 0x421098`; emu chain executes |
| D-Link DSL-2740NRU 1.0.11 | raw CFE image + squashfs | **gen-1 (2012 BCM63xx)** | ⚠️ correctly refused: different implementation, manual port required (architecture mapped, see below) |

### Implementation generation 2 (matches the known offset table)

Found in both Netgear builds — identical struct layout, only base addresses
and one global-context offset differ. Everything is derived statically:

- session struct (STA) is **static BSS**: `STA = P + K` where `P` is the
  global wps context pointer (`*(gp-0x7fe0)`, initialized in `.data`)
- reassembly buffer: inline array at `STA+0x814` (2048 bytes)
- attacker-controlled `declared_len` at `STA+0x1014` — the bounds check
  compares only this attacker value, never the real buffer size
- control-flow hijack: function pointer at `STA+0x1048` (`rce_func`),
  called via `jalr` from the state machine after reassembly
- gen-2 ctx-slot differences that broke naive porting (now derived
  per-firmware): DGN2200v4 stores STA at `*(P+0x2EF4)` with `K=0x1EA0`;
  DGND3700v2 at `*(P+0x2EB4)` with `K=0x1E60`
- DGN2200v4-specific payload constraint (now profile data, `frag2_preserve`):
  the reassembler re-reads `*(P+0x2EF4)`, `declared_len` and `total_len`
  *after* the overflow copy — the payload must restore them or the daemon
  dies before the hijack

### Implementation generation 1 (D-Link DSL-2740NRU — mapped, not ported)

Same vulnerability class, genuinely different implementation. What we mapped
(in `profiles/DSL_2740NRU_v1.0.11.json` → `analysis_notes`):

- EAP-WSC header is **16 bytes** (`len - 0x10`), not 14
- reassembly is **delegated to `libwps.so`** (message-parse family at
  libwps `+0x92a0`); `wps_monitor 0x41A2A4` is the dispatcher
  (EtherType `0x888E` check at `0x41A2E0`), delegate call at `0x41A278`:
  `f(*(STA+0x824), msg, msg+0x10, STA+0x30, &cap, 2)`
- reassembly buffer is a **runtime-assigned pointer** at `STA+0x824`
  (capacity `0x7E0` = 2016 at `STA+0x810`) — static derivation impossible,
  live oracle mandatory
- session struct is static (`STA = P+0x780`, slot `*(P+0xFB0)`) but the
  overflow offsets inside libwps are unmapped
- port plan: RE the libwps `0x92a0`-family copy loop + bounds check, then
  encode as a gen-1 profile

### Pipeline internals (what the profiler derives, and how)

All symbol-free — works on stripped binaries:

1. `_gp`: votes across all PIC prologues (`lui $gp; addiu $gp; addu $gp,$gp,$t9`)
2. context layout: finds the session-open store shape
   (`lw $r1,D($gp); addiu $r2,$r1,K; sw $r2,X($r1)`), resolves `P` from the
   `.data` initializer, filters candidates by requiring STA and the buffer to
   land inside the writable segment, then **cross-confirms** the slot against
   the code that actually accesses the struct
3. vulnerable function + hijack call site: clusters the struct-offset
   accesses, snaps to the `addiu $sp` prologue, finds `lw funcptr` → `jalr`
4. `frag2_preserve`: derives which struct fields the reassembler re-reads
   *after* the overflow copy (build-specific — this is what silently broke
   the first DGN2200v4 payload attempt)
5. `layout_verified` is strict: all offsets present AND the hijack funcptr
   is actually *loaded*. The profiler refuses to emit a usable-looking
   profile when the layout does not match — wrong profiles are worse than
   no profiles (a wrong buffer address crashes the target in oracle mode
   and wastes live-test time).

---

## Limitations / honest caveats

- **MIPS32 big-endian only** today (the dominant Broadcom DSL/router SoCs).
  ARM-based Broadcom builds are out of scope until someone adds that backend.
- **Verified on exactly 3 firmware builds.** Same-SDK-generation builds port
  automatically; different generations (older BCM63xx, potentially Broadcom
  ARM reference builds) need a manual RE session per generation — the
  profiler identifies and documents them but will not guess.
- **Runtime-allocated buffers** cannot be derived statically: only the live
  crash oracle (`--mode oracle`) can find them. Oracle mode intentionally
  crashes the AP on wrong-address probes — lab only.
- The emulator verifies the exploit **logic** against the real code, not the
  real hardware. Runtime state (heap layout, NVRAM contents) can still
  differ. That is what check → oracle → rce escalation is for.
- **Runtime unknowns, honestly**: the FRAG_ACK callback was stubbed in
  emulation (the live tool already paces the real exchange, so risk is low
  and failure is clean — frag2 simply never sends); concurrent WPS sessions
  are near-zero on a lab AP (the session struct is a global singleton);
  scheduling differences are low-risk (the reassembly copy completes in
  microseconds). These fail *clean* — silence, not a bricked session — and
  cost a retry. The pre-flight checklist in the airgeddon-plugins
  wpsplinter kit README covers the environmental preconditions (right
  build, WPS enabled, not locked, target aired alone) which are the actual
  dominant failure sources.
- Struct layouts are Broadcom SDK internals; vendors that forked the SDK
  heavily (or shipped their own WPS stack) are out of scope.

## Safety / legality

For authorized research on networks and hardware **you own**. Oracle mode
crashes routers by design. Pre-auth RCE is serious: do not point any of this
at networks you do not own or do not have written permission to test.

## Credits

- Quentin Kaiser — original broadcom-wps research and exploit technique
- ricardojoserf — WPSplinter PoC (the live tool this pipeline feeds)
- The wpsplinter-ng analysis, profiler, harness and profiles: skinnypuppy, GPL-3.0
