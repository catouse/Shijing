#!/bin/bash
set -eu
cd "$(dirname "$0")"
destination="${1:-build/拾镜.app}"
stage="$(mktemp -d "${TMPDIR:-/private/tmp}/shijing.XXXXXXXX")"
target="$stage/拾镜.app"
out="$target/Contents"
res="$out/Resources"
framework="$out/Frameworks"
lib="libonnxruntime.1.24.4.dylib"
mkdir -p "$res" "$framework" "$out/MacOS" build
cp Info.plist "$out/"
cp models/{Vision.onnx,Text.onnx,vocab.txt} demo/{Credits.txt,Journey.index,Journey.mp4} icon/AppIcon.icns "$res/"
cp deps/{Chinese-CLIP-LICENSE,ONNX-LICENSE,ThirdPartyNotices.txt} "$res/"
cp "deps/$lib" "$framework/"
codesign --force -s - "$framework/$lib"
clang -O3 -mmacosx-version-min=15 -I deps -c src/Inference.c -o build/Inference.o
swiftc -swift-version 5 -target arm64-apple-macosx15.0 -O -whole-module-optimization -module-cache-path "$PWD/build/modules" -import-objc-header src/Inference.h src/*.swift build/Inference.o "$framework/$lib" -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$out/MacOS/Shijing"
codesign --force -s - "$target"
codesign --verify --deep --strict "$target"
ditto --norsrc --noextattr "$target" "$destination"
codesign --verify --deep "$destination"
echo "$destination"
