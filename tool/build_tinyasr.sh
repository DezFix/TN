#!/usr/bin/env bash
# Builds TinyASR (speech recognition, GPL-3.0) as a shared library:
#   tool/build_tinyasr.sh windows    -> windows/tinyasr/tinyasr.dll
#   tool/build_tinyasr.sh android    -> android/app/src/main/jniLibs/<abi>/
# Needs Rust; for Android also ANDROID_NDK, the path of the NDK (Linux, macOS).
set -euo pipefail

REV=39021c5372df3d311c9968583c60331e03ab097b
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/tinyasr"

# The sources alone: the repository also carries over a gigabyte of models.
if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$REV" ] ||
   [ ! -f "$SRC/src/lib.rs" ]; then
  mkdir -p "$SRC"
  git init -q "$SRC"
  cd "$SRC"
  git config core.sparseCheckout true
  printf 'src/\ninclude/\n/Cargo.toml\n/README.md\n/LICENSE\n' > .git/info/sparse-checkout
  git fetch -q --depth 1 --filter=blob:none https://github.com/dkaraush/tinyasr.git "$REV"
  git -c advice.detachedHead=false checkout -qf FETCH_HEAD
fi
cd "$SRC"

build() { cargo rustc --release --lib --features c-api --crate-type cdylib "$@"; }

case "${1:-}" in
  windows)
    # The C runtime goes inside, so that the DLL runs on any Windows 10.
    RUSTFLAGS="-C target-feature=+crt-static" build
    mkdir -p "$ROOT/windows/tinyasr"
    cp target/release/tinyasr.dll "$ROOT/windows/tinyasr/"
    ;;
  android)
    BIN="$(echo "${ANDROID_NDK:?set it to the path of the NDK}"/toolchains/llvm/prebuilt/*/bin)"
    API=24
    one() { # rust target, clang prefix, Android ABI
      rustup target add "$1"
      local var
      var="CARGO_TARGET_$(echo "$1" | tr 'a-z-' 'A-Z_')_LINKER"
      env "$var=$BIN/$2$API-clang" \
        RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384 -C strip=symbols" \
        cargo rustc --release --lib --features c-api --crate-type cdylib --target "$1"
      mkdir -p "$ROOT/android/app/src/main/jniLibs/$3"
      cp "target/$1/release/libtinyasr.so" "$ROOT/android/app/src/main/jniLibs/$3/"
    }
    one aarch64-linux-android aarch64-linux-android arm64-v8a
    # The 32-bit kernels need NEON, which the plain armv7 target leaves out.
    one thumbv7neon-linux-androideabi armv7a-linux-androideabi armeabi-v7a
    one x86_64-linux-android x86_64-linux-android x86_64
    ;;
  *)
    echo "usage: $0 windows|android" >&2
    exit 2
    ;;
esac
