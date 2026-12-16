#!/usr/bin/env bash
set -euo pipefail

# Cross-platform build helper for Vexanium Node (vex-spring)
# Supports:
#   - macOS (Apple Silicon arm64 & Intel x86_64)
#   - Ubuntu 20.04, 22.04, 24.04 LTS, 25.x, and 26.04 LTS

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-${ROOT_DIR}/build}"
BUILD_TYPE="${BUILD_TYPE:-Release}"
INSTALL_PREFIX="${INSTALL_PREFIX:-/usr/local}"

INSTALL_DEPS=0
BUILD_PACKAGE=0
BUILD_FULL=0
CLEAN_BUILD=0
ENABLE_OC="ON"
JOBS=""

usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  --install-deps       Install system dependencies (Homebrew on macOS, apt + LLVM 11 on Ubuntu 20.04-26.04)
  -j, --jobs <N>       Parallel compile jobs (default: auto-calculated from available RAM & CPU cores)
  --build-dir <DIR>    Build directory (default: ./build)
  --prefix <DIR>       CMake install prefix (default: /usr/local)
  --debug              Build with Debug configuration (default: Release)
  --full               Build all targets including unit_test, plugin_test, and benchmark
  --package            Build distributable package (.tar.gz/.tar.zst on macOS, .deb/.tar.zst on Ubuntu)
  --no-oc              Disable EOS VM OC on Linux x86_64 (-DENABLE_OC=OFF)
  --clean              Remove build directory before configuring
  -h, --help           Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-deps)
      INSTALL_DEPS=1
      shift
      ;;
    -j|--jobs)
      JOBS="$2"
      shift 2
      ;;
    --build-dir)
      BUILD_DIR="$2"
      shift 2
      ;;
    --prefix)
      INSTALL_PREFIX="$2"
      shift 2
      ;;
    --debug)
      BUILD_TYPE="Debug"
      shift
      ;;
    --full)
      BUILD_FULL=1
      shift
      ;;
    --package)
      BUILD_PACKAGE=1
      shift
      ;;
    --no-oc)
      ENABLE_OC="OFF"
      shift
      ;;
    --clean)
      CLEAN_BUILD=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

OS_NAME="$(uname -s)"
HOST_ARCH="$(uname -m)"

# On Apple Silicon, if the shell runs under Rosetta 2, uname -m may report x86_64.
if [[ "${OS_NAME}" == "Darwin" ]]; then
  if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == "1" ]]; then
    HOST_ARCH="arm64"
  fi
fi

compute_safe_jobs() {
  local cores mem_bytes mem_gb ram_jobs
  if [[ "${OS_NAME}" == "Darwin" ]]; then
    cores="$(sysctl -n hw.ncpu)"
    mem_bytes="$(sysctl -n hw.memsize)"
    mem_gb=$(( mem_bytes / 1073741824 ))
  else
    cores="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN || echo 2)"
    local mem_kb
    mem_kb="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null || echo 8388608)"
    mem_gb=$(( mem_kb / 1048576 ))
  fi
  # Heavy C++20 translation units in eosio_chain consume ~2.5-3.5 GB RAM each at -O3.
  ram_jobs=$(( mem_gb / 3 ))
  [[ "${ram_jobs}" -lt 1 ]] && ram_jobs=1
  if [[ "${ram_jobs}" -lt "${cores}" ]]; then
    echo "${ram_jobs}"
  else
    echo "${cores}"
  fi
}

if [[ -z "${JOBS}" ]]; then
  JOBS="$(compute_safe_jobs)"
fi

CMAKE_BIN="cmake"
NINJA_BIN=""
EXTRA_CMAKE_ARGS=()

if [[ "${OS_NAME}" == "Darwin" ]]; then
  if [[ "${HOST_ARCH}" == "arm64" && -x "/opt/homebrew/bin/brew" ]]; then
    BREW_BIN="/opt/homebrew/bin/brew"
    BREW_PREFIX="/opt/homebrew"
  elif [[ -x "/usr/local/bin/brew" ]]; then
    BREW_BIN="/usr/local/bin/brew"
    BREW_PREFIX="/usr/local"
  elif command -v brew >/dev/null 2>&1; then
    BREW_BIN="$(command -v brew)"
    BREW_PREFIX="$("${BREW_BIN}" --prefix)"
  else
    BREW_BIN=""
    BREW_PREFIX=""
  fi

  if [[ "${INSTALL_DEPS}" -eq 1 ]]; then
    if [[ "${HOST_ARCH}" == "x86_64" ]]; then
      # Homebrew dropped prebuilt Intel x86_64 bottles in late 2026; only install missing tools
      # and build GMP 6.3.0 directly from release tarball if libgmp.dylib is absent.
      for tool in cmake ninja; do
        if ! command -v "${tool}" >/dev/null 2>&1 && [[ -n "${BREW_BIN}" ]]; then
          "${BREW_BIN}" install "${tool}"
        fi
      done
      if [[ ! -f "/usr/local/lib/libgmp.dylib" ]]; then
        echo "[build.sh] Building shared GMP 6.3.0 for macOS x86_64..."
        GMP_TMP="$(mktemp -d "${TMPDIR:-/tmp}/gmp-build.XXXXXX")"
        curl -fL --retry 3 -o "${GMP_TMP}/gmp-6.3.0.tar.xz" "https://mirrors.kernel.org/gnu/gmp/gmp-6.3.0.tar.xz" \
          || curl -fL --retry 3 -o "${GMP_TMP}/gmp-6.3.0.tar.xz" "https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz"
        tar -xf "${GMP_TMP}/gmp-6.3.0.tar.xz" -C "${GMP_TMP}"
        (
          cd "${GMP_TMP}/gmp-6.3.0"
          ./configure --prefix=/usr/local --enable-shared --disable-static
          make -j"$(sysctl -n hw.ncpu)"
          if [[ -w "/usr/local/lib" ]]; then
            make install
          else
            sudo make install
          fi
        )
        rm -rf "${GMP_TMP}"
      fi
    else
      if [[ -z "${BREW_BIN}" ]]; then
        echo "Error: Homebrew is required on macOS to install dependencies (https://brew.sh)." >&2
        exit 1
      fi
      echo "[build.sh] Installing macOS (${HOST_ARCH}) dependencies via ${BREW_BIN}..."
      "${BREW_BIN}" install gmp cmake ninja
    fi
  fi

  if [[ -n "${BREW_PREFIX}" ]]; then
    [[ -x "${BREW_PREFIX}/bin/cmake" ]] && CMAKE_BIN="${BREW_PREFIX}/bin/cmake"
    [[ -x "${BREW_PREFIX}/bin/ninja" ]] && NINJA_BIN="${BREW_PREFIX}/bin/ninja"
    EXTRA_CMAKE_ARGS+=("-DCMAKE_PREFIX_PATH=${BREW_PREFIX}")
  fi
  EXTRA_CMAKE_ARGS+=("-DCMAKE_OSX_ARCHITECTURES=${HOST_ARCH}")

elif [[ "${OS_NAME}" == "Linux" ]]; then
  SUDO=""
  if [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  fi

  UBUNTU_VER=""
  if [[ -f /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "${ID:-}" == "ubuntu" ]]; then
      UBUNTU_VER="${VERSION_ID:-}"
    fi
  fi

  if [[ "${INSTALL_DEPS}" -eq 1 ]]; then
    if ! command -v apt-get >/dev/null 2>&1; then
      echo "Error: --install-deps on Linux currently requires apt-get (Ubuntu/Debian)." >&2
      exit 1
    fi
    echo "[build.sh] Installing Ubuntu/Debian build dependencies..."
    ${SUDO} apt-get update
    APT_PKGS=(
      build-essential
      cmake
      curl
      file
      git
      libcurl4-openssl-dev
      libgmp-dev
      ninja-build
      python3
      python3-numpy
      python3-setuptools
      xz-utils
      zlib1g-dev
      zstd
    )
    if [[ "${UBUNTU_VER}" == "20.04" ]]; then
      APT_PKGS+=(gcc-10 g++-10)
    fi
    if [[ "${ENABLE_OC}" == "ON" && "${HOST_ARCH}" == "x86_64" ]]; then
      CANDIDATE="$(apt-cache policy llvm-11-dev 2>/dev/null | awk '/Candidate:/ {print $2}')"
      if [[ -n "${CANDIDATE}" && "${CANDIDATE}" != "(none)" ]]; then
        APT_PKGS+=(llvm-11-dev)
      fi
    fi
    ${SUDO} DEBIAN_FRONTEND=noninteractive apt-get install -y "${APT_PKGS[@]}"

    if [[ "${ENABLE_OC}" == "ON" && "${HOST_ARCH}" == "x86_64" ]]; then
      if [[ ! -f "/usr/lib/llvm-11/lib/cmake/llvm/LLVMConfig.cmake" && ! -f "/opt/llvm-11/lib/cmake/llvm/LLVMConfig.cmake" ]]; then
        echo "[build.sh] llvm-11-dev is not in apt on this Ubuntu release; building static LLVM 11.1.0..."
        "${SCRIPT_DIR}/install_llvm11.sh" --prefix /opt/llvm-11 --jobs "${JOBS}"
      fi
    fi
  fi

  if [[ "${UBUNTU_VER}" == "20.04" ]] && command -v g++-10 >/dev/null 2>&1; then
    EXTRA_CMAKE_ARGS+=("-DCMAKE_C_COMPILER=gcc-10" "-DCMAKE_CXX_COMPILER=g++-10")
  fi

  if [[ "${ENABLE_OC}" == "ON" && "${HOST_ARCH}" == "x86_64" ]]; then
    if [[ -f "/opt/llvm-11/lib/cmake/llvm/LLVMConfig.cmake" ]]; then
      EXTRA_CMAKE_ARGS+=("-DLLVM_DIR=/opt/llvm-11/lib/cmake/llvm")
    elif [[ -f "/usr/lib/llvm-11/lib/cmake/llvm/LLVMConfig.cmake" ]]; then
      EXTRA_CMAKE_ARGS+=("-DLLVM_DIR=/usr/lib/llvm-11/lib/cmake/llvm")
    fi
  fi
fi

if [[ -z "${NINJA_BIN}" ]] && command -v ninja >/dev/null 2>&1; then
  NINJA_BIN="$(command -v ninja)"
fi

if [[ -n "${NINJA_BIN}" ]]; then
  EXTRA_CMAKE_ARGS+=("-GNinja" "-DCMAKE_MAKE_PROGRAM=${NINJA_BIN}")
fi

if [[ "${CLEAN_BUILD}" -eq 1 && -d "${BUILD_DIR}" ]]; then
  echo "[build.sh] Cleaning ${BUILD_DIR}..."
  rm -rf "${BUILD_DIR}"
fi

echo "[build.sh] Platform: ${OS_NAME} (${HOST_ARCH}) | Build: ${BUILD_TYPE} | Jobs: ${JOBS} | OC: ${ENABLE_OC}"
"${CMAKE_BIN}" -S "${ROOT_DIR}" -B "${BUILD_DIR}" \
  -DCMAKE_BUILD_TYPE="${BUILD_TYPE}" \
  -DCMAKE_INSTALL_PREFIX="${INSTALL_PREFIX}" \
  -DENABLE_OC="${ENABLE_OC}" \
  "${EXTRA_CMAKE_ARGS[@]}"

if [[ "${BUILD_FULL}" -eq 1 ]]; then
  "${CMAKE_BIN}" --build "${BUILD_DIR}" --parallel "${JOBS}"
else
  TARGETS=(nodeos cleos keosd spring-util trace_api_util)
  "${CMAKE_BIN}" --build "${BUILD_DIR}" --parallel "${JOBS}" --target "${TARGETS[@]}"
fi

echo "[build.sh] Verifying compiled binaries..."
"${BUILD_DIR}/bin/nodeos" --full-version
"${BUILD_DIR}/bin/cleos" version client
"${BUILD_DIR}/bin/keosd" --full-version

if [[ "${BUILD_PACKAGE}" -eq 1 ]]; then
  CPACK_BIN="${CMAKE_BIN/%cmake/cpack}"
  if [[ ! -x "${CPACK_BIN}" ]]; then
    CPACK_BIN="cpack"
  fi
  echo "[build.sh] Building packages with ${CPACK_BIN}..."
  "${CPACK_BIN}" --config "${BUILD_DIR}/CPackConfig.cmake" -B "${BUILD_DIR}"
  if [[ "${OS_NAME}" == "Linux" ]] && compgen -G "${BUILD_DIR}/vex-spring_*.deb" >/dev/null; then
    "${ROOT_DIR}/tools/tweak-deb.sh" "${BUILD_DIR}"/vex-spring_*.deb
  fi
  ls -lh "${BUILD_DIR}"/vex-spring*
fi

echo "[build.sh] Build completed successfully! Binaries are in ${BUILD_DIR}/bin/"
