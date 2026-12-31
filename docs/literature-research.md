# Literature Research: Compiling Sculpt OS with Nix & Porting Packages

## 1. Executive Summary

**Sculpt OS** is a general-purpose, capability-based desktop operating system built on the **Genode OS Framework**. Combining Sculpt OS with **Nix** is architecturally compelling—Genode's decentralized **Depot** (immutable, versioned `api`/`src`/`bin`/`raw`/`pkg` archives) shares deep philosophical overlap with Nix's functional, content-addressed build graph—yet prior attempts show that naive integration fails on two fronts:

1. **Build-time impurity & toolchain strictness:** Genode requires a custom-configured GNU toolchain (GCC 14.2.0 / Binutils 2.44 as of toolchain 25.05) with specific TLS, unwinding, and linker configurations, and relies on two network-fetching subsystems (`tool/ports/prepare_port` and `tool/depot/download`) that conflict with Nix's sandboxed builds unless translated into fixed-output derivations (FODs).
2. **Runtime non-UNIX semantics:** Porting arbitrary Nixpkgs software to Sculpt OS is *not* like cross-compiling to another Linux or BSD target. Genode has no monolithic kernel, no global `/` filesystem, uses a component-level dynamic linker (`ld.lib.so`), and only emulates `fork()`/`execve()` with steep limitations. Every deployable Sculpt package also requires explicit XML capability manifests (`runtime`, `archives`, `<vfs>`).

Literature and community prior art point to a **pragmatic staged architecture**: start by packaging Genode's toolchain and translating `.port` manifests into Nix FODs to hermetically build Sculpt OS images, then model Genode **Depot archives** and **Goa SDK** projects as Nix derivations before attempting broader `pkgsCross` (`x86_64-genode`) porting.

---

## 2. Prior Art & Lessons from the Literature

Several community projects and upstream discussions have explored the Nix + Genode intersection:

| Project / Initiative | Author / Era | Approach | Outcome & Key Lessons |
| :--- | :--- | :--- | :--- |
| **`ehmry/genode` & `genode-nix`** | Emery Hemingway (2018–2019) | Attempted to replace Genode's Make build system with Nix derivations (`base.core`, NOVA/Linux targets). | Proved lazy dependency evaluation & binary caching fit Genode conceptually, but duplicating Genode's Make rules created heavy drift against upstream. |
| **`Genodepkgs` / `Sigil`** (`~ehmry/sigil`) | Emery Hemingway, NLnet NGI0 PET funded (2020–2021) | Extended Nixpkgs with an `x86_64-genode` `stdenv` to cross-compile native Genode & POSIX packages and manage Genode-hosted NixOS VMs. | Upstreamed `genode` kernel recognition into `nixpkgs/lib/systems`, but ultimately stalled due to severe cross-compilation friction, POSIX/Noux mismatches, and maintenance cost tracking both Nixpkgs and Genode. |
| **`nixpkgs/lib/systems` support** | Upstream Nixpkgs | Added `genode = { execFormat = elf; families = { }; };` in `lib/systems/parse.nix` and `genode = "Genode"` in `lib/systems/default.nix`. | Nixpkgs already recognizes `x86_64-genode` / `i686-genode` as valid platform tuples, though no maintained `pkgsCross.genode` `stdenv` exists today. |
| **`blitz/genode-nix` & `blitz/hello`** | Julian Stecklina (`blitz`) | Nix shells and packaging wrappers around Genode SDK / Goa dependencies. | Demonstrated that using Nix as a hermetic environment/orchestrator around Genode's own tooling has a far better effort-to-reliability ratio than replacing Genode's build system. |
| **`johannesloetzsch/nixos-genode-hybrid`** | Johannes Lötzsch (recent / active) | Nix Flakes + `disko` modules for dual-booting/hybridizing NixOS and pinned Sculpt OS releases (e.g., `nix build .#sculpt-26_04`). | Modern reference point for declarative Sculpt OS image/installation workflows using Nix Flakes. |
| **Genode Labs Official Stance** | Genode Labs (mailing list, Issue #1399 *ports: nix*) | Evaluated Nix as an alternative build system and as a native port on Genode. | Chose to keep Genode's integrated Make + Depot + **Goa SDK** ecosystem rather than adopting Nix upstream, citing whole-system simplicity and self-hosting goals (running Goa natively on Sculpt OS). |

---

## 3. What It Takes to Compile Sculpt OS with Nix

Building a bootable Sculpt OS image (`sculpt.img` / ISO) hermetically with Nix requires solving four distinct layers.

### 3.1 Packaging the Genode Cross-Toolchain
Genode **cannot** be built reliably with a standard host or Nixpkgs Linux GCC. Distro compilers inject host hardening flags, glibc assumptions, default `.interp` dynamic linker paths (`/lib64/ld-linux-x86-64.so.2`), and incompatible Thread-Local Storage (TLS) and C++ exception unwinding (`.eh_frame` / `libgcc`) configurations.

* **Current Upstream Baseline (Verified against `sculpt-26.10.1` on Codeberg):** Genode updates its unified toolchain on a ~2-year cycle. Toolchain **25.05** uses **GCC 14.2.0** and **Binutils 2.44** (paired with GDB via `contrib/`).
* **Exact `tool/tool_chain` Mechanics:** Crucially, `tool/tool_chain` fetches and patches GCC, Binutils, and GDB using **Genode's own `.port` system** (`tool/ports/prepare_port binutils gcc gdb`) and already supports non-root custom installs via:
  * `INSTALL_LOCATION=$out`, `BUILD_LOCATION=$TMPDIR/build`, `SUDO=` (empty), `MAKE_JOBS=$NIX_BUILD_CORES`
  * `ENABLE_FEATURES="c c++"` (or `"c c++ gdb"`) — omitting `ada` avoids host GNAT version-matching and `git clone` of `gprbuild`/`ali2dep`.
  * Key target flags: `--target=x86_64-pc-elf`, `--program-prefix=genode-x86-`, `--disable-tls --disable-threads --disable-hosted-libstdcxx --disable-sjlj-exceptions`, `CFLAGS_FOR_TARGET="-I$(GENODE_DIR)/tool -DUSE_PT_GNU_EH_FRAME -Dinhibit_libc -fPIC -fno-tree-vectorize"`, `MULTILIB_OPTIONS="m64/m32"`, and Binutils `CFLAGS=-DTE_LINUX --disable-x86-relax-relocations`.
* **Nix Packaging (From-Source):** Pre-populate `contrib/` for `binutils`, `gcc` (and optionally `gdb`) using Nix FODs, then invoke `tool/tool_chain x86` directly inside a Nix derivation with `SUDO=` and `INSTALL_LOCATION=$out`. Pass `CROSS_DEV_PREFIX=${genodeToolchain}/bin/genode-x86-` to Genode builds.

### 3.2 Host Build Environment & Sandbox Compatibility
Genode's build scripts (`tool/create_builddir`, `tool/run`, `tool/depot/*`, `tool/ports/*`) assume a standard Debian/Ubuntu FHS host. Inside Nix's build sandbox:

* **Required Host Dependencies (`nativeBuildInputs`):**
  * Core build: `gnumake`, `gcc` (host), `gawk`, `bison`, `flex`, `texinfo`, `pkg-config`, `python3`, `perl`, `patch`, `diffutils`, `findutils`, `gnutar`, `xz`, `gzip`, `unzip`.
  * Run/image tooling: `tcl`, `expect` (required by `tool/run`), `xorriso`, `grub2` (both PC BIOS and EFI targets), `mtools`, `dosfstools`, `e2fsprogs`, `gptfdisk`/`parted`, `libxml2` (`xmllint`), `libxslt`.
  * Crypto/verification: `gnupg` (for depot signature verification/creation).
  * Optional testing: `qemu` (for automated QEMU run-script verification).
* **Sandbox Friction to Patch:**
  * Hardcoded paths (`/bin/bash`, `/usr/bin/env`, `/usr/local/genode/tool/...`) require `patchShebangs` and explicit `CROSS_DEV_PREFIX` / `TOOL_DIR` overrides.
  * When running **Goa** inside NixOS, Goa's own sandboxing (`gaol` / `bubblewrap`) often collides with missing `/bin` or `/usr/bin` paths and nested user-namespace restrictions; wrapping or patching Goa's environment setup is required.

### 3.3 Solving Genode's Two Impure Fetching Subsystems
Nix sandboxes disable network access during builds. Genode normally fetches external artifacts dynamically in two places:

#### A. Third-Party Ports (`tool/ports/prepare_port` → `contrib/`)
Genode isolates third-party codebases (e.g., `grub2`, `nova`, `dde_linux`, `dde_rump`, `dde_bsd`, `libc`, `openssl`, `mesa`, `virtualbox`) into `.port` files (GNU Make syntax) paired with `.hash` files:
```make
VERSION := 1.2.8
DOWNLOADS := sdl_net.archive
URL(sdl_net) := https://.../SDL_net-$(VERSION).tar.gz
SHA(sdl_net) := <sha1-or-sha256>
DIR(sdl_net) := src/lib/sdl_net
```
* **Key Insight for Nix:** Because `.port` files *already declare* exact URLs, archive types (`.archive`, `.file`, `.git`, `.svn`), and hashes, and `contrib/` addresses unpacked ports by content hash (`contrib/<port>-<hash>`), a Nix generator script (or IFD/lockfile generator) can:
  1. Parse all required `.port` and `.hash` files from the pinned Genode checkout.
  2. Fetch every upstream artifact as a Nix **fixed-output derivation (FOD)** (`fetchurl` / `fetchgit`).
  3. Run the unpack/patch steps offline (pointing `prepare_port` at a local cache or executing the port unpack rules offline) to produce an immutable `contrib/` derivation that gets linked into the Genode source tree.

#### B. Depot Archives (`tool/depot/download` & `tool/depot/create`)
Sculpt OS composes its system from **Depot** archives (`api`, `src`, `bin/<arch>`, `raw`, `pkg`, `index`), verified with GnuPG (`pubkey` + `download` URL files).
* **Option 1 — Pure Source Build (`DEPOT=omit` + local `tool/depot/create`):** Build every required archive from the pre-populated `contrib/` tree inside Nix. Completely hermetic and verifiable from source, but heavy (includes Linux/BSD driver environments `dde_linux`, `dde_rump`, `dde_bsd`, kernels like `nova`, Mesa, VirtualBox/QEMU, etc.).
* **Option 2 — Pinned Depot Mirror FOD:** Fetch signed binary/source depot archives (`genodelabs/bin/...`, `genodelabs/pkg/...`) into Nix FODs verified against `genodelabs`'s GPG key, rebuilding only custom components from source. Best for fast iteration when hacking on Sculpt configs or user packages.

### 3.4 Assembling the Sculpt OS Image (`sculpt-26.10.1`)
Note two major architectural shifts introduced in **Sculpt OS 26.10** (main repo now hosted at `https://codeberg.org/genodelabs/genode.git`, latest tag `sculpt-26.10.1`):
* **Default Microkernel is `base-hw` (`KERNEL=hw`):** Sculpt 26.10 transitioned away from NOVA to Genode's own microkernel (`base-hw-pc`) by default, alongside Linux 6.18 driver components (`dde_linux`) and VirtualBox 7.
* **HID Replaced XML:** Legacy XML configs were removed in favor of Genode's Human-Inclined Data (**HID**) format, validated at build time via `tool/hid check`.

Once the toolchain and offline `contrib/` ports are wired into the Nix build:
1. Build the required Sculpt depot archives from source using `./tool/depot/create` (e.g., `genodelabs/bin/x86_64/base-hw-pc`, `genodelabs/pkg/x86_64/sculpt`, `genodelabs/pkg/x86_64/sculpt_drivers-pc` — with `CROSS_DEV_PREFIX` and `REPOSITORIES` configured).
2. Invoke `./tool/create_builddir x86_64` and generate `build/x86_64/etc/build.conf` declaratively from Nix (enabling `gems`, `libports`, `ports`, `pc`, `dde_linux`, `dde_rump`, `dde_bsd`, setting `CROSS_DEV_PREFIX`, and `RUN_OPT` with `--include image/disk`).
3. Run `make -C build/x86_64 run/sculpt_image KERNEL=hw BOARD=pc DEPOT=omit` (using the locally created source depot).
4. Copy the generated `sculpt-pc-*.img` and boot directory to `$out/`.

---

## 4. What It Takes to Port & Package Software for Sculpt OS

### 4.1 Why Porting Linux / Nixpkgs Software Is Fundamentally Hard
Even with a working cross-compiler, Genode is **not** a POSIX OS:

1. **No Global Filesystem Namespace:** Every component constructs its own private Virtual File System (`<vfs>`) from XML config (RAM filesystems, ROM sessions, block/fs sessions, sockets). Hardcoded paths like `/etc/...`, `/usr/share/...`, or `/nix/store/...` do not exist unless explicitly mapped into that component's `<vfs>` (e.g., via a tar/ROM archive).
2. **Component-Level Dynamic Linking (`ld.lib.so`):** Binaries do not look up shared libraries from a global `/lib` or RPATH `/nix/store/.../lib`. Instead, `ld.lib.so` loads shared objects (`libc.lib.so`, `libm.lib.so`, `stdcxx.lib.so`, etc.) via Genode **ROM sessions** explicitly routed by the parent `init` component.
3. **`fork()` and `execve()` Limitations:** Genode provides a FreeBSD-derived `libc.lib.so` with optional user-space POSIX process emulation (superseding the older Noux environment). However:
   * `fork()` requires heavy region-manager/dataspace duplication and hits strict per-component thread/resource quotas.
   * `execve()` cannot simply swap a process image in-kernel; it must spawn a child component via a parent launcher with pre-authorized binary ROMs and serialized capabilities.
   * POSIX signals (`SIGCHLD`, job control), advisory file locking (`flock`/`fcntl`), and UNIX domain socket credential passing are incomplete or stubbed.
4. **Mandatory Capability Metadata:** A compiled ELF binary is unusable in Sculpt OS on its own. It must be wrapped as a **Depot package** (`pkg`) containing:
   * `archives` — explicit list of all binary, library, and raw data archives required at runtime.
   * `runtime` — manifest (in **HID** format as of Sculpt 26.10, previously XML) declaring required resources (RAM, CPU, ROMs, File_system, NIC, GUI), provided services, and the component's configuration + VFS topology.
   * Cryptographic GPG signature + depot `index` entry so Sculpt's Leitzentrale UI can discover, verify, and deploy it.

### 4.2 Three Architectural Tiers for Porting Packages with Nix

```mermaid
flowchart LR
    subgraph T1["Tier 1: Nix-Wrapped Goa SDK"]
        S1["Nix FODs (Upstream Sources)"] --> G1["Goa Build (CMake / Autotools / Make)"]
        G1 --> D1["Genode Depot Export (api/src/bin/pkg)"]
    end

    subgraph T2["Tier 2: Nix-Native Depot Graph"]
        A2["Nix drv: api/*"] --> B2["Nix drv: bin/arch/*"]
        S2["Nix drv: src/*"] --> B2
        B2 --> P2["Nix drv: pkg/* + runtime XML"]
    end

    subgraph T3["Tier 3: pkgsCross.genode (stdenv)"]
        N3["Nixpkgs Recipe (override/patch)"] --> C3["x86_64-genode cc-wrapper + libc sysroot"]
        C3 --> W3["Auto-wrap into Depot bin + pkg"]
    end
```

| Dimension | Tier 1: Nix-Wrapped Goa SDK (`genode-world` model) | Tier 2: Nix-Native Depot Builder (1 Derivation = 1 Archive) | Tier 3: Full `pkgsCross.genode` (`stdenv`) |
| :--- | :--- | :--- | :--- |
| **Upstream Alignment** | **Highest.** Upstream restructured `genode-world` to house community Goa projects using wildcard `_` depot users. | **High.** Mirrors Genode's exact `api`/`src`/`bin`/`raw`/`pkg` dependency DAG inside Nix. | **Low.** Requires maintaining an out-of-tree Nixpkgs cross-stdenv (the exact hurdle that stalled `genodepkgs`/`Sigil`). |
| **Build Caching & Parallelism** | Per-project caching in Nix; coarse-grained. | **Fine-grained Nix binary caching** per Genode archive, replacing slow recursive Make. | Reuses Nixpkgs' massive library of build recipes (CMake, Meson, Cargo, Autotools). |
| **Porting Effort per App** | Moderate (write Goa `import`/`used_apis`/`runtime`, reuse upstream Goa community ports). | Moderate (same Genode metadata, expressed in Nix). | Low for pure C/C++/Rust libraries; **very high** for POSIX-heavy apps (still requires custom `runtime`/`<vfs>` XML & patching out `fork`/Linuxisms). |
| **Best Use Case** | Getting Sculpt apps & `genode-world` packages building reproducibly right away. | Replacing `tool/depot/create` with a Nix-cached depot builder & reproducible Sculpt system composition. | Experimenting with porting clean, self-contained Nixpkgs libraries or Rust/C CLI tools to Sculpt. |

---

## 5. Recommended Phased Roadmap for `nix-sculpt`

Based on the literature, trying to jump straight to Tier 3 (`pkgsCross.genode`) repeats the failure mode of `Sigil`/`genodepkgs`. A phased progression yields working artifacts at every milestone:

1. **Phase 1 — Hermetic Toolchain & DevShell (`flake.nix`)**
   * Package Genode's **25.05** toolchain (GCC 14.2.0, Binutils 2.44, GDB 16.3) for `x86_64` (and optionally `aarch64`) as pure Nix derivations.
   * Provide a `devShell` with all Genode host dependencies (`expect`, `tcl`, `xorriso`, `grub2`, `mtools`, `dosfstools`, `qemu`, `gnupg`) and `CROSS_DEV_PREFIX` wired up.
2. **Phase 2 — Hermetic Sculpt OS Image Derivation (`nix build .#sculpt-img`)**
   * Build a small lockfile/converter tool that reads Genode's `.port` and `.hash` files and emits a Nix attrset of FODs (`ports-lock.nix`) to assemble `contrib/` offline.
   * Drive `create_builddir`, declarative `build.conf`, and `make run/sculpt_image KERNEL=nova BOARD=pc DEPOT=omit` inside a Nix derivation, plus a `nix run .#sculpt-qemu` test runner.
3. **Phase 3 — Nix-Native Depot & Goa Packaging (`buildGenodeDepotArchive` / `buildGoaPackage`)**
   * Model Genode's `api`, `src`, `bin`, `raw`, and `pkg` archives as Nix derivations so components are cached individually in `/nix/store` and can be assembled into a signed local/HTTP Sculpt **Depot** (`nix build .#depot`).
   * Wrap **Goa** (patching NixOS/sandbox path assumptions) to import and build community projects from `genode-world` deterministically.
4. **Phase 4 — Selective Nixpkgs Cross-Porting Bridge (`genodeStdenv`)**
   * Build a lightweight Nixpkgs cross-compilation wrapper (`x86_64-genode`) backed by Genode's `api/libc`, `api/posix`, `api/stdcxx`, and `ld.lib.so` sysroot (sourced directly from Phase 3's `api` derivations).
   * Target low-friction, high-value packages first: standalone C/C++/Rust CLI utilities, libraries, and single-process GUI/SDL/Qt apps, paired with a Nix helper that generates the Sculpt `runtime` XML, `<vfs>` tar bundle, and `pkg` archive automatically.

---

## 6. Key Technical Risks & Open Design Questions

* **Source vs. Binary Depot Tradeoff:** A 100% from-source Sculpt OS build (`DEPOT=omit`) must compile `dde_linux` (Linux kernel driver port), `dde_rump`, `dde_bsd`, `nova`, Mesa, and optionally VirtualBox—requiring significant RAM/disk and generating a large `.port` FOD lockfile (~50–100+ upstream URLs). Supporting both a *full source build* and a *hybrid pinned-depot mode* may save hours during development.
* **Depot Signing in Pure Nix:** Nix derivations cannot hold private GPG keys cleanly. Signing a Nix-built depot for Sculpt OS must be a post-build impure step (`nix run .#sign-depot`) or use an ephemeral/dev test key for QEMU testing.
* **Target Hardware & Kernel:** Sculpt OS supports `x86_64` (`KERNEL=nova` / `BOARD=pc`) as its flagship target, plus ARM64 boards (`KERNEL=hw` / `BOARD=mnt_reform2`, `pinephone`, `rpi3`, etc.). Supporting `x86_64` PC + QEMU first minimizes board-specific port complexity.
* **Linux-only vs. Cross-Host:** Genode's build system assumes a Linux build host (and `base-linux` for local Goa testing). Nix on Linux (`x86_64-linux`) is the natural primary host platform.
