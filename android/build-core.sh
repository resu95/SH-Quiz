#!/bin/sh
# Baut den Rust-Kern samt JNI-Brücke als libquiz.so. Gradle ruft das vor jedem Build auf.
set -e
cd "$(dirname "$0")/../core"
# Android Studio startet ohne den PATH der Shell.
PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
PATH="$(dirname "$(rustup which cargo)"):$PATH"
app=../android/app/src/main
cargo rustc --release --lib --target aarch64-linux-android --crate-type staticlib
mkdir -p "$app/jniLibs/arm64-v8a"
"$ANDROID_NDK"/toolchains/llvm/prebuilt/darwin-x86_64/bin/clang --target=aarch64-linux-android28 -shared -O2 -Wall -Werror \
  -Wl,--no-undefined -Wl,--exclude-libs,ALL -Wl,--gc-sections -Wl,-s \
  -o "$app/jniLibs/arm64-v8a/libquiz.so" "$app/jni/quiz.c" target/aarch64-linux-android/release/libquiz_core.a
