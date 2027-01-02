#!/bin/sh
# Builds disguise/, in Go, for tools/core.sh: tools/disguise.sh iphonesimulator|iphoneos
set -eu
cd "$(dirname "$0")/../disguise"
platform=$1
target=arm64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET
[ "$platform" = iphoneos ] || target=$target-simulator
how="-isysroot $(xcrun --sdk "$platform" --show-sdk-path) -target $target"
CC=$(xcrun --sdk "$platform" --find clang)
export CC GOOS=ios GOARCH=arm64 CGO_ENABLED=1 CGO_CFLAGS="$how" CGO_LDFLAGS="$how"
./ours.sh
# Nobody asks for the header: the core names the two functions itself.
mkdir -p "../build/$platform"
go build -modfile=../build/disguise.mod -trimpath -ldflags='-s -w -checklinkname=0' -buildmode=c-archive -o "../build/$platform/libdisguise.a" .
