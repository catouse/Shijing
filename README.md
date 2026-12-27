# 拾镜 · Shijing

用中文写下想看的画面，拾镜会从本地视频里找出对应片段，按分镜顺序排成一条可编辑的时间线。模型随应用安装，选镜、预览和导出都在 Mac 上完成，无需账号或 API Key。

**[下载拾镜 1.0 for Mac](https://github.com/catouse/Shijing/releases/download/v1.0.0/Shijing-1.0.0-macOS-arm64.zip)**　·　[22 秒操作演示](#操作演示)　·　[版本说明与校验值](https://github.com/catouse/Shijing/releases/tag/v1.0.0)

适用于 Apple 芯片 Mac，需 macOS 15 或更高版本。下载约 165 MiB。

![拾镜主窗口，左侧是五行中文分镜，右侧正在预览北极光，底部时间线显示五个镜头](docs/shijing.webp)

## 先剪一条 9 秒短片

解压 ZIP，将「拾镜.app」拖入「应用程序」后打开。应用内置一条 56 秒的无声实拍视频，可以直接试剪。

> 首版使用本机临时签名，未经 Apple 公证。如果 macOS 提示无法验证开发者，请先确认下载来源和 [SHA-256 校验值](https://github.com/catouse/Shijing/releases/tag/v1.0.0)，再参阅 [Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)。

把左侧脚本换成下面三行。保持每镜 3 秒，点「生成粗剪」或按 ⌘↩︎。

```text
喷发的火山
白雪覆盖的山谷
一只美洲狮
```

时间线会从五个镜头变成三个。点选任一镜头，预览区右下角会显示它在原片中的起点。按 ⌘E 可导出 MP4。

<details>
<summary>查看三行脚本对应的时间线和原片位置</summary>

![拾镜已按顺序选出火山、雪谷和美洲狮，第三个镜头来自原片第 16 秒](docs/three-shots.webp)

在内置示例中，三个镜头分别来自原片的 00:03–00:06、00:09–00:12 和 00:16–00:19。

</details>

## 操作演示

[下载完整演示视频（MP4，22 秒，无声）](https://github.com/catouse/Shijing/releases/download/v1.0.0/Shijing-Demo.mp4)

![输入中文分镜，生成粗剪，查看备选画面，调整起点和时长，预览成片](docs/demo.webp)

## 剪自己的视频

1. **导入素材**　拖入一个或多个视频，或按 ⌘I。首次导入会替换示例，再次导入会追加素材。建议使用 H.264 或 HEVC 编码的 MP4、MOV 文件。
2. **描述画面**　每行写一个镜头，如「海边骑车的人」「咖啡杯特写」。每镜可选 1–10 秒。同一批视频分析一次后，改写分镜即可重新选镜。
3. **校对镜头**　点「换镜头」比较其他候选片段，点「调整」修改起点和时长。左右箭头改变顺序，⌥⌘Z 撤销上一步剪辑。重新生成会按当前脚本重选整条时间线。
4. **保存工程**　按 ⌘S 手动保存，按 ⌘O 重新打开。JSON 工程记录原片路径、脚本和剪辑点。请保留原片位置，向他人分享工程前注意其中的本地路径。
5. **导出成片**　按 ⌘E 导出 30 fps 的 MP4。首个镜头决定横屏 1920 × 1080 或竖屏 1080 × 1920，其他比例居中裁切。保留原片第一条音轨，播放器静音仅影响预览。

拾镜按画面匹配，适合风景、人物、物体和空镜。它不搜索对白或音效。快速动作可能落在采样间隔内，缺少目标画面时也会返回相近片段，请在导出前核对。

## 从源码构建

使用带 macOS SDK 的 Xcode 和 [Git LFS](https://git-lfs.com/)。模型、运行库和示例原片通过 LFS 管理，首次克隆需要联网。

```sh
git clone https://github.com/catouse/Shijing.git
cd Shijing
git lfs install --local
git lfs pull
bash build.sh
bash check.sh
```

构建产物位于 `build/拾镜.app`。在 macOS 登录会话下运行测试，覆盖跨视频选镜、重排、替换、调整、撤销、预览和导出。已有完整应用时，也可以用 `bash prepare.sh "/完整路径/拾镜.app"` 从应用恢复资源。

### 工作原理与依赖

[视频索引与选镜](src/Engine.swift) 使用 [Chinese-CLIP ViT-B/16](https://github.com/OFA-Sys/Chinese-CLIP) 将中文描述和抽样画面编码为 512 维向量。排序时结合相邻帧、场景变化和已选片段的重叠程度。[预览与导出](src/Render.swift) 共用一套 AVFoundation 合成逻辑。

- [量化模型](https://huggingface.co/Xenova/chinese-clip-vit-base-patch16/tree/f26904860903e70e050b8f48255e5f48401816e9) 由 [split.py](split.py) 使用 ONNX 1.20.1 拆为视觉与文本两个子图。更换视觉模型后需要重建示例索引。[Chinese-CLIP 许可](deps/Chinese-CLIP-LICENSE)
- [ONNX Runtime 1.24.4](https://github.com/microsoft/onnxruntime/tree/v1.24.4) 提供 Apple Silicon 推理运行库。[运行库许可](deps/ONNX-LICENSE) · [第三方声明](deps/ThirdPartyNotices.txt)
- [示例视频的镜头来源、署名与授权](demo/Credits.txt)

<details>
<summary>模型校验与源码入口</summary>

原始模型为 `onnx/model_quantized.onnx`，SHA-256 为 `a2c2849329eafb24100acec5a9421a39f8cb445296444c5c98855b69e5e7a751`。常规构建和运行不依赖 Python。

- [分词](src/Tokenizer.swift) 与 [推理绑定](src/Inference.c)
- [素材与工程管理](src/Studio.swift) 与 [SwiftUI 界面](src/Views.swift)
- [应用图标生成源码](icon/Icon.swift) 与 [集成测试](Tests.swift)

</details>
