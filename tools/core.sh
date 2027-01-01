#!/bin/sh
# Builds the core for the iPhone, with the disguises of bridges, and writes its Swift bindings. Needs Go.
#   tools/core.sh iphonesimulator   for the simulator, with the network of the tests
#   tools/core.sh iphoneos          for a phone
set -eu
cd "$(dirname "$0")/.."
here=$PWD
platform=${1:-iphonesimulator}
case $platform in
iphonesimulator) target=aarch64-apple-ios-sim features=testnet ;;
iphoneos) target=aarch64-apple-ios features= ;;
*) sed -n '2,4s/^# //p' "$0" && exit 1 ;;
esac
export IPHONEOS_DEPLOYMENT_TARGET=$(sed -n 's/^IPHONEOS_DEPLOYMENT_TARGET = //p' Config/Shared.xcconfig)
tools/disguise.sh "$platform"
cd core
rustup target add "$target"
cargo rustc --locked --release -p msgr-bridge --lib --crate-type staticlib --target "$target" ${features:+--features $features}
mkdir -p "$here/build/$platform" "$here/build/include"
cp "target/$target/release/libmsgr.a" "$here/build/$platform/"
cargo run --locked -q -p msgr-bridge --features uniffi/cli --bin uniffi-bindgen -- generate --language swift --out-dir "$here/build/swift" "target/$target/release/libmsgr.a"
mkdir -p "$here/Bridge"
mv "$here/build/swift/msgr.swift" "$here/Bridge/"
mv "$here/build/swift/msgrFFI.h" "$here/build/include/"
mv "$here/build/swift/msgrFFI.modulemap" "$here/build/include/module.modulemap"
