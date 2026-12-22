#!/bin/sh
# Baut den Rust-Kern als statische Bibliothek für iPhone und Simulator.
# Xcode linkt die .a mit vollem Pfad: neben ihr liegt eine .dylib, die es auf dem iPhone nicht gibt.
# Vor dem ersten Xcode-Build und nach jeder Änderung in core/ ausführen.
set -e
cd "$(dirname "$0")/../core"
PATH="$(dirname "$(rustup which cargo)"):$PATH"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
for target in aarch64-apple-ios aarch64-apple-ios-sim; do
  cargo build --release --target "$target"
done
