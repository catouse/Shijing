# 拾镜 1.0

离线中文视频粗剪。Apple 芯片 Mac，部署目标 macOS 15。已在 macOS 27.0.1、Swift 6.4.4 下测试。

## 本地构建

构建需要带 macOS SDK 的 Xcode 和 Git LFS。两个模型、ONNX Runtime 动态库与示例原片由 Git LFS 管理。克隆并取齐资源后，可以离线构建和运行。

```sh
git clone https://github.com/catouse/Shijing.git
cd Shijing
git lfs pull
bash build.sh
bash check.sh
```

新应用输出到 `build/拾镜.app`，使用本机 ad hoc 签名。测试需调用系统视频解码和导出服务，请在普通 macOS 登录会话下运行。

打开应用后可以直接播放示例。导入自己的视频，在左侧每行写一个画面，点「生成粗剪」。点击时间线上的镜头可以替换、微调或改变顺序。按 ⌘S 保存工程，按 ⌘E 导出 MP4。

如果已有完整的拾镜应用，也可以用 `bash prepare.sh "/完整路径/拾镜.app"` 从应用中恢复资源。

## 文件

- `src/Engine.swift` 负责视频采样、缩略图、文字与画面向量、镜头切点估计和去重排序。
- `src/Tokenizer.swift` 和 `src/Inference.c` 实现 BERT 分词与 ONNX Runtime 的绑定。Swift actor 串行访问可复用的推理缓冲区。
- `src/Render.swift` 负责预览和导出，两者使用同一份 AVFoundation 合成逻辑。
- `src/Studio.swift` 管理素材、剪辑、撤销、播放与本地 JSON 工程。`src/Views.swift` 是 SwiftUI 界面。
- `Tests.swift` 覆盖示例、时长微调、替换、排序、撤销、重写脚本、双视频检索、预览就绪与 MP4 导出。两个测试视频取自示例中的第 3、8 段。
- `icon/Icon.swift` 是图标生成源码。`demo/Credits.txt` 列出实拍素材出处与使用条件。

## 模型与依赖

[Chinese-CLIP](https://github.com/OFA-Sys/Chinese-CLIP) ViT-B/16 的 [Xenova 量化 ONNX 版本](https://huggingface.co/Xenova/chinese-clip-vit-base-patch16/tree/f26904860903e70e050b8f48255e5f48401816e9)，原始文件名为 `onnx/model_quantized.onnx`，SHA-256 为 `a2c2849329eafb24100acec5a9421a39f8cb445296444c5c98855b69e5e7a751`。`split.py` 使用 onnx 1.20.1 将图像和文本输出拆成两个独立子图。运行应用和常规构建均无需 Python。更换视觉模型后需重建示例索引。

[ONNX Runtime 1.24.4](https://github.com/microsoft/onnxruntime/tree/v1.24.4) 的 Apple Silicon 动态库来自官方 Python wheel。对应头文件和第三方许可见 deps 目录。本工程没有调用云端服务。
