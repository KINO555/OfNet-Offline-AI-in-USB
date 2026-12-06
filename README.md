# Ofnet

Ofnet 是一款可从 U 盘运行的 Windows 10/11 64 位离线 AI 助手。模型准备完成后，对话和知识库问答在本机运行。当前源码版本为 **v0.5.4**。

- 用内置选模窗口联网下载 Qwen、DeepSeek 等模型，也可以手动导入兼容的 GGUF 文件。
- 支持多轮对话、2,048 至 16,384 token 上下文窗口、Markdown 和代码块复制。
- 可为常用资料建立本地知识库，也支持给当前对话添加临时附件。
- 能使用 CPU 推理。设备具备兼容独显和足够显存时，会尝试 Vulkan 加速。
- 旧浏览器可使用轻量聊天页，Windows 启动器另有 PowerShell 终端聊天入口。

## 从源码运行

1. 将整个仓库下载或克隆到 Windows 10/11 64 位电脑，打开项目文件夹。
2. 首次双击 `setup.bat`。在模型设置窗口选择模型，点击「下载并使用」。推理组件和模型准备完成后即可离线运行。
3. 此后双击 `start.bat` 启动。用完运行 `stop.bat`，或关闭启动脚本，等服务停止后再拔 U 盘。

已经有模型文件时，可将完整的单文件 `.gguf` 放到 `_internal\models`，在模型设置中点「刷新」，选中后点「使用此模型」。对于内存较小的电脑，可先使用 1.5B 或 2B 模型。大于 4 GiB 的单个模型文件需要放在 exFAT 或 NTFS 磁盘。

## Windows 启动器和文档工具

需要图形启动器时，在项目根目录运行以下命令，会生成 `Ofnet.exe`。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\_internal\scripts\Build-PortableLauncher.ps1
```

双击 `Ofnet.exe` 可打开浏览器聊天。网页无法使用时，回到启动器点「终端聊天」。想使用 PDF 文本提取或 OCR，可按照文档安装可选组件。 [PDF 文本提取](./_internal/tools/poppler/README.md) · [Tesseract OCR](./_internal/tools/tesseract/README.md)

如果已经拿到 Windows ZIP，将 ZIP 全部解压，然后双击 `Ofnet.exe`。 [GitHub Releases](https://github.com/KINO555/OfNet-Offline-Windows-AI-that-can-be-booted-from-a-USB-stick/releases)

## 开发验证

在项目根目录运行结构和语法检查。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\_internal\tests\Verify-Project.ps1
```

## 许可证

Ofnet 原创代码采用 MIT 许可证。第三方程序、模型和数据依各自条款分发。 [MIT 许可证](./LICENSE) · [第三方组件声明](./_internal/docs/THIRD_PARTY_NOTICES.md)
