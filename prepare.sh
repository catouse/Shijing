#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle="${1:-../拾镜.app}/Contents"
if [ ! -d "$bundle/Resources" ]; then
  echo '请传入拾镜.app 的路径，或将应用放在 Shijing 文件夹旁。' >&2
  exit 1
fi
mkdir -p models demo deps
cp "$bundle"/Resources/{Vision.onnx,Text.onnx,vocab.txt} models/
cp "$bundle"/Resources/{Journey.mp4,Journey.index} demo/
cp "$bundle/Frameworks/libonnxruntime.1.24.4.dylib" deps/
