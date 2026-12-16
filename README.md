# Vexanium Node (Spring)

1. [Vexanium Customizations](#vexanium-customizations)
2. [Branches](#branches)
3. [Supported Operating Systems](#supported-operating-systems)
4. [Quick Build (macOS & Ubuntu 20.04–26.04)](#quick-build-macos--ubuntu-20042604)
5. [Manual Build from Source](#manual-build-from-source)
   - [macOS (Apple Silicon & Intel)](#macos-apple-silicon--intel)
   - [Ubuntu 22.04 / 24.04 / 26.04](#ubuntu-2204--2404--2604)
6. [Verify & Install](#verify--install)
7. [Bash Autocomplete](#bash-autocomplete)

Vexanium Node is a C++20 implementation of the Vexanium blockchain protocol, based on [AntelopeIO/spring](https://github.com/AntelopeIO/spring) v1.2.2 with Savanna consensus support. It contains blockchain node software (`nodeos`), CLI client (`cleos`), key store (`keosd`), and utility tools (`spring-util`, `trace_api_util`) for block producers and developers.

## Vexanium Customizations
Changes applied on top of Spring v1.2.2:

- System account: `eosio` → `vexcore`
- System account prefix: `eosio.*` → `vex.*` (`vex.token`, `vex.msig`, `vex.prods`, `vex.null`, `vex.code`, etc.)
- Core token symbol: `SYS` → `VEX`
- Public key prefix: `EOS` → `VEX`
- Genesis key: Vexanium mainnet initial key (`VEX6MRyAjQq8ud7hVNYcfnVPJqcVpscN5So8BhtHuGYqET5GDW5CV`)
- Default data/config dir:
  - Linux: `~/.local/share/vexcore/`
  - macOS: `~/Library/Application Support/vexcore/`
- Default wallet dir: `~/vex-wallet/`
- EOS VM OC whitelist default: `vexcore` suffix
- Privileged account name guard prefix: `vex.` (was `eosio.`)

## Branches
Use the `vexanium` branch for Vexanium mainnet production. This branch tracks Spring v1.2.2 + Vexanium-specific changes.

## Supported Operating Systems
- **macOS** (Apple Silicon `arm64` and Intel `x86_64`, macOS 13 Ventura or newer)
  - Note: Apple Silicon runs WASM via `eos-vm`; Intel macOS runs `eos-vm` and `eos-vm-jit` (`eos-vm-oc` is Linux `x86_64` only).
- **Ubuntu 26.04 LTS** (Resolute) / **25.x**
- **Ubuntu 24.04 LTS** (Noble)
- **Ubuntu 22.04 LTS** (Jammy)
- **Ubuntu 20.04 LTS** (Focal)

## Quick Build (macOS & Ubuntu 20.04–26.04)

### Install via Homebrew (macOS)
```bash
brew tap pixelgenius-id/spring
brew install spring
```

### Build from Source (Unified Script)
The unified helper script [`scripts/build.sh`](scripts/build.sh) automatically detects your OS/architecture, installs required dependencies (including static LLVM 11 on Ubuntu 24.04–26.04 where `llvm-11-dev` is no longer in `apt`), caps parallel compile jobs based on available RAM (~3 GB per job to avoid swap/OOM), and optionally packages `.tar.gz`/`.tar.zst` (macOS) or `.deb` (Ubuntu):

```bash
git clone --recursive https://github.com/pixelgenius-id/spring.git
cd spring
git checkout vexanium
git submodule update --init --recursive

# Install dependencies, compile binaries, and build release package:
./scripts/build.sh --install-deps --package
```

---

## Manual Build from Source

### Prerequisites
- C++20 compiler (`AppleClang 15+`, `GCC 10.2+`, or `Clang 14+`)
- CMake 3.16+ (compatible through CMake 4.x) & Ninja (recommended)
- LLVM 11 (Linux `x86_64` only, for `eos-vm-oc`)
- libcurl 7.40.0+, GMP, Python 3, python3-numpy, zlib

### macOS (Apple Silicon & Intel)

1. **Install Xcode Command Line Tools & Homebrew packages**:
   ```bash
   xcode-select --install
   brew install gmp cmake ninja
   ```
   *(If you have both Rosetta `/usr/local/bin/brew` and Apple Silicon `/opt/homebrew/bin/brew` installed on an M-series Mac, use `/opt/homebrew/bin/brew install gmp cmake ninja` and `/opt/homebrew/bin/cmake`.)*

2. **Configure & Build**:
   ```bash
   # Recommended parallel jobs: ~1 job per 3 GB RAM (e.g. -j 2 on 8 GB Macs, -j 5 on 16 GB Macs)
   cmake -S . -B build -GNinja -DCMAKE_BUILD_TYPE=Release
   cmake --build build --parallel 2 --target nodeos cleos keosd spring-util trace_api_util
   ```

3. **Create macOS Tarball Package (Optional)**:
   ```bash
   cpack --config build/CPackConfig.cmake -B build
   # Generates build/vex-spring-1.2.2-macos-arm64.tar.gz (or x86_64)
   ```

### Ubuntu 22.04 / 24.04 / 26.04

1. **Install `apt` Dependencies**:
   ```bash
   sudo apt-get update
   sudo apt-get install -y \
           build-essential \
           cmake \
           curl \
           file \
           git \
           libcurl4-openssl-dev \
           libgmp-dev \
           ninja-build \
           python3 \
           python3-numpy \
           python3-setuptools \
           xz-utils \
           zlib1g-dev \
           zstd
   ```

2. **Install LLVM 11 (for `eos-vm-oc`)**:
   - **Ubuntu 22.04 / 20.04**:
     ```bash
     sudo apt-get install -y llvm-11-dev
     # On Ubuntu 20.04, also install GCC 10:
     # sudo apt-get install -y gcc-10 g++-10
     ```
   - **Ubuntu 24.04 / 25.x / 26.04** (`llvm-11-dev` is not in default `apt` repositories; build minimal static LLVM 11.1.0 into `/opt/llvm-11` with GCC 13–15 compatibility):
     ```bash
     ./scripts/install_llvm11.sh --prefix /opt/llvm-11
     ```

3. **Configure & Build**:
   ```bash
   # CMake auto-detects /opt/llvm-11 and /usr/lib/llvm-11
   cmake -S . -B build -GNinja -DCMAKE_BUILD_TYPE=Release
   # Cap --parallel to ~1 job per 3 GB RAM (e.g. --parallel 2 on 8 GB RAM, --parallel $(nproc) on 32+ GB RAM)
   cmake --build build --parallel 4 --target nodeos cleos keosd spring-util trace_api_util
   ```

4. **Create `.deb` Package (Optional)**:
   ```bash
   cmake -S . -B build -GNinja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
   cmake --build build --parallel 4 --target nodeos cleos keosd spring-util trace_api_util
   cpack --config build/CPackConfig.cmake -B build
   ./tools/tweak-deb.sh build/vex-spring_*.deb
   ```

---

## Verify & Install

### Verify
```bash
./build/bin/nodeos --full-version
./build/bin/cleos version client
./build/bin/keosd --full-version
```

### Install Binaries
```bash
sudo cp build/bin/nodeos /usr/local/bin/
sudo cp build/bin/cleos /usr/local/bin/
sudo cp build/bin/keosd /usr/local/bin/
sudo cp build/bin/spring-util /usr/local/bin/
```

## Bash Autocomplete
```bash
# Linux
sudo cp build/programs/cleos/bash-completion/completions/cleos /etc/bash_completion.d/
sudo cp build/programs/spring-util/bash-completion/completions/spring-util /etc/bash_completion.d/

# macOS (Homebrew bash-completion)
cp build/programs/cleos/bash-completion/completions/cleos "$(brew --prefix)/etc/bash_completion.d/"
cp build/programs/spring-util/bash-completion/completions/spring-util "$(brew --prefix)/etc/bash_completion.d/"
```

## Upstream
This repository is a fork of [AntelopeIO/spring](https://github.com/AntelopeIO/spring). Security patches and upstream improvements can be merged from the upstream `release/1.2` branch.
