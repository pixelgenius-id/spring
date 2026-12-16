#!/usr/bin/env bash
set -euo pipefail

# Builds minimal static LLVM 11.1.0 required by EOS VM OC on modern Linux distros
# (Ubuntu 24.04 LTS, 25.x, 26.04 LTS, Debian 12/13, etc.) where llvm-11-dev is no
# longer available in default apt repositories, with GCC 13/14/15 header compatibility.

LLVM_VERSION="${LLVM_VERSION:-11.1.0}"
PREFIX="${LLVM11_PREFIX:-/opt/llvm-11}"
FORCE=0
JOBS=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix)
      PREFIX="$2"
      shift 2
      ;;
    --jobs|-j)
      JOBS="$2"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --help|-h)
      echo "Usage: $0 [--prefix /opt/llvm-11] [--jobs N] [--force]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "${FORCE}" -eq 0 && -f "${PREFIX}/lib/cmake/llvm/LLVMConfig.cmake" ]]; then
  echo "[install_llvm11] LLVM 11 already installed at ${PREFIX}"
  exit 0
fi

if [[ -z "${JOBS}" ]]; then
  CPU_CORES="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN || echo 2)"
  MEM_KB="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null || echo 4194304)"
  MEM_JOBS=$(( MEM_KB / 2097152 ))
  [[ "${MEM_JOBS}" -lt 1 ]] && MEM_JOBS=1
  if [[ "${MEM_JOBS}" -lt "${CPU_CORES}" ]]; then
    JOBS="${MEM_JOBS}"
  else
    JOBS="${CPU_CORES}"
  fi
fi

SUDO=""
if [[ ! -w "$(dirname "${PREFIX}")" ]]; then
  if [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  fi
fi

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/llvm11-build.XXXXXX")"
trap 'rm -rf "${WORKDIR}"' EXIT

TARBALL="llvm-project-${LLVM_VERSION}.src.tar.xz"
URL="https://github.com/llvm/llvm-project/releases/download/llvmorg-${LLVM_VERSION}/${TARBALL}"

echo "[install_llvm11] Downloading LLVM ${LLVM_VERSION}..."
curl -fL --retry 3 -o "${WORKDIR}/${TARBALL}" "${URL}"

echo "[install_llvm11] Extracting ${TARBALL}..."
tar -xf "${WORKDIR}/${TARBALL}" -C "${WORKDIR}"

LLVM_SRC="${WORKDIR}/llvm-project-${LLVM_VERSION}.src/llvm"

# Patch LLVM 11 for CMake 4.x (Ubuntu 25.10 / 26.04) and GCC 13/14/15 headers:
# 1. Bump cmake_minimum_required >= 3.16 and upgrade removed 'cmake_policy(SET CMP0... OLD)' calls to NEW.
# 2. Ensure public headers consumed by eos-vm-oc explicitly include <cstdint>.
python3 - "${LLVM_SRC}" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])

for cmake_file in [root / "CMakeLists.txt", *root.glob("cmake/**/*.cmake"), *root.glob("**/CMakeLists.txt")]:
    if not cmake_file.is_file():
        continue
    txt = cmake_file.read_text(errors="ignore")
    new_txt = re.sub(
        r"cmake_minimum_required\s*\(\s*VERSION\s+[0-9.]+\s*\)",
        "cmake_minimum_required(VERSION 3.16)",
        txt,
        flags=re.IGNORECASE,
    )
    new_txt = re.sub(
        r"cmake_policy\s*\(\s*SET\s+(CMP0[0-9]{3})\s+OLD\s*\)",
        r"cmake_policy(SET \1 NEW)",
        new_txt,
        flags=re.IGNORECASE,
    )
    if new_txt != txt:
        cmake_file.write_text(new_txt)

for rel in (
    "include/llvm/Support/Signals.h",
    "include/llvm/ADT/SmallVector.h",
    "include/llvm/Support/ConvertUTF.h",
    "include/llvm/Support/BinaryByteStream.h",
):
    p = root / rel
    if p.exists():
        txt = p.read_text()
        if "#include <cstdint>" not in txt:
            lines = txt.splitlines(keepends=True)
            for idx, line in enumerate(lines):
                if line.startswith("#include "):
                    lines.insert(idx, "#include <cstdint>\n")
                    p.write_text("".join(lines))
                    break
PY

GENERATOR_ARGS=()
if command -v ninja >/dev/null 2>&1; then
  GENERATOR_ARGS=(-GNinja)
fi

# GCC 13/14/15 removed transitive <cstdint> and <limits> includes from libstdc++ headers,
# and GCC 15 defaults C to gnu23. Force C17 + cstdint/limits for Ubuntu 24.04 - 26.04.
COMPAT_CXXFLAGS="-include cstdint -include limits -Wno-deprecated-declarations"

echo "[install_llvm11] Configuring static LLVM ${LLVM_VERSION} (jobs=${JOBS}, prefix=${PREFIX})..."
cmake -S "${LLVM_SRC}" \
      -B "${WORKDIR}/build" \
      "${GENERATOR_ARGS[@]}" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_STANDARD=17 \
      -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
      -DCMAKE_CXX_FLAGS="${COMPAT_CXXFLAGS}" \
      -DLLVM_TARGETS_TO_BUILD="host" \
      -DLLVM_BUILD_TOOLS=OFF \
      -DLLVM_BUILD_UTILS=OFF \
      -DLLVM_INCLUDE_BENCHMARKS=OFF \
      -DLLVM_INCLUDE_EXAMPLES=OFF \
      -DLLVM_INCLUDE_TESTS=OFF \
      -DLLVM_INCLUDE_DOCS=OFF \
      -DLLVM_ENABLE_RTTI=ON \
      -DLLVM_ENABLE_TERMINFO=OFF \
      -DLLVM_ENABLE_ZLIB=OFF \
      -DLLVM_ENABLE_LIBXML2=OFF \
      -DLLVM_ENABLE_BACKTRACES=OFF

echo "[install_llvm11] Building LLVM ${LLVM_VERSION}..."
cmake --build "${WORKDIR}/build" --parallel "${JOBS}"

echo "[install_llvm11] Installing LLVM ${LLVM_VERSION} to ${PREFIX}..."
${SUDO} cmake --install "${WORKDIR}/build"

echo "[install_llvm11] Done! LLVMConfig.cmake installed at ${PREFIX}/lib/cmake/llvm"
