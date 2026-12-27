set -eu
cd "$(dirname "$0")"
stage="$PWD/build/Tests"
mkdir -p "$stage"
lib="$PWD/deps/libonnxruntime.1.24.4.dylib"
for file in models/{Text.onnx,Vision.onnx,vocab.txt} demo/{Journey.mp4,Journey.index}; do
  ln -sf "$PWD/$file" "$stage/$(basename "$file")"
done
swiftc -swift-version 5 -target arm64-apple-macosx15.0 -O -whole-module-optimization -module-cache-path "$PWD/build/modules" -import-objc-header src/Inference.h src/{Engine,Tokenizer,Render,Studio}.swift Tests.swift build/Inference.o "$lib" -Xlinker -rpath -Xlinker "$PWD/deps" -o "$stage/test"
"$stage/test" "$PWD/demo/2.mp4" "$PWD/demo/7.mp4"
