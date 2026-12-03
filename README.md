# CueSpool

![CueSpool 磁带与声波图标](Resources/Icon/icon-128.png)

CueSpool 是一款磁带机外观的 macOS 配乐工具。输入一句话，或在本机分析一段视频，即可生成背景音乐。可以试听两个版本、独立重做音乐或配图，并保存 WAV 和 PNG。

## 安装

在 [GitHub Releases](https://github.com/shian493719730-art/CueSpool/releases/latest) 下载 **CueSpool-macOS.zip**。解压后把 `CueSpool.app` 拖到「应用程序」，再双击打开。支持 Apple Silicon 和 Intel Mac，要求 macOS 14 或更新版本。

当前版本采用临时签名。若首次打开时 macOS 拦截，确认 ZIP 来自本仓库，并可用发布页提供的 SHA-256 校验下载文件。确认来源后，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。受组织管理的 Mac 可能限制这一操作。详见 [Apple 的打开说明](https://support.apple.com/en-us/102445)。

### 从源码构建

需要 macOS 14 或更新版本，以及 Xcode 命令行工具（`xcode-select --install`）。

```sh
bash Tools/build-final.sh
```

脚本会构建含两种架构的 `CueSpool.app`，并使用临时签名。若目标已有同名应用，可用 `CUESPOOL_BUILD_DIR` 指定新的输出目录。要同时生成可传给朋友的 ZIP，使用 `bash Tools/build.sh`。从源码调试可使用 `bash Tools/run-dev.sh`。

## 生成与导出

1. 点击主页「云端 API」或按 ⌘,，从设置页申请自己的 [Stability API 密钥](https://platform.stability.ai/dashboard/api-keys)。粘贴后点「验证并保存」。验证仅查询账号余额，成功后密钥保存在本机钥匙串。生成按 [Stability 服务费率](https://docs.stability.ai/pricing)从个人账户扣除额度。
2. 在「一句话」输入描述，按回车生成。点「生成」可按情绪、题材或场景选择配乐风格。点输入框右侧的 ✨ 可优化提示词：未配置密钥时用本机规则离线扩充（不联网），保存 Anthropic 密钥后自动切换为 Claude 改写；两种方式都先预览，再决定采用或放弃。配图从描述本身构思，点结果区「配图」可查看完整图片。「视频解析」支持拖入 MP4、MOV 或 M4V，再编辑提取的画面要素。
3. 生成时可取消等待。若某一项失败，界面显示原因并提供重试。已成功的音乐可以继续试听和保存，失败的配图可单独重试。
4. 从结果区点「保存」导出 WAV 或 PNG。点「重做」更新音乐、配图，或同时更新两者。进「配乐 → 专业调整」（⌘E）可编辑 BPM、时长、固定种子与视频混音，并管理预设。

「配乐 → 写给你的音乐…」（⇧⌘G）是每日一首歌的入口：写一句今天的线索，本机把它整理成提示词（不联网），生成后落进你的生活 OST 时间线。每条记录可查看来源（线索与发送给音乐服务的完整提示词）、用「不像」写下纠正并重写、删除；可随时暂停与恢复。账本草稿保存在本机 Application Support，V1 只接受文字线索。

「外观」可切换经典黑、透明和鼠尾草绿。使用「配乐 → 热门 BGM 追踪与查找」可保存热门音乐观察，并查找附许可信息的免费替代曲目。平台和字段说明见[热门追踪与免费查找](TRENDS.md)。

## 云端与本机

音乐由 Stable Audio 3.0 生成，配图使用 Stable Image Ultra。配乐提示会要求主旋律与和声尽早出现。较长的配乐会安排前段桥段和前半段第一次高潮，舒缓风格可用和声或织体变化作推进。生成请求仅发送文字和相关参数，原视频和原声留在本机。生成失败时会保留已有结果。设置里可选择每项生成两个候选，增加等待和额度消耗。技术筛选会检查音轨时长、静音和削波，以及配图尺寸和 OCR 可见文字。音乐结构、风格和画面仍可通过试听与目视确认。

可选的 Claude 文案改写需要独立密钥和发送确认；密钥在设置页验证后保存在本机钥匙串。未保存密钥时，主页的提示词优化完全在本机离线运行。生成媒体的使用条件以服务条款为准。免费查找结果使用曲目页面标出的许可。详见[风格及参数](MUSIC.md)、[Stability 服务条款](https://stability.ai/terms-of-use)。

## 开发与许可

界面使用 SwiftUI，试听和导出使用 AVFoundation。默认图标的可编辑源文件是 [signal.svg](Resources/Icon/signal.svg)，同目录有 PNG 和 ICO。用 `bash Tools/build-icon.sh /绝对路径/Cassette.icns` 重新导出 macOS 图标。

可在不配置密钥的情况下验证云端请求流程。测试使用合成响应，不访问供应商。

```sh
mkdir -p .build
xcrun swiftc -swift-version 5 -O -whole-module-optimization \
  $(find Sources -name '*.swift' ! -name App.swift) Tools/CloudProbe.swift -o .build/cloud-probe
.build/cloud-probe
```

项目代码与原创图标及机身素材使用 [MIT 许可证](LICENSE)。模型、API 服务和第三方曲目依各自条款使用。
