# llama.cpp 运行时放置说明

本项目不直接附带 `llama-server.exe`。请把对应 Windows 版本的 llama.cpp server 文件放到下面目录。

推荐准备方式：

```bat
prepare-llamacpp-runtime.bat
```

默认会尝试从 llama.cpp GitHub 最新 release 自动下载 Windows x64 CPU 包，并安装到：

```text
runtime\llama.cpp\win-x64-cpu\
```

这一步需要联网。安装完成后，日常运行 `start.bat` 不需要联网。

```text
runtime/llama.cpp/
  win-x64-cpu/
    llama-server.exe
    *.dll
  win-x86-cpu/
    llama-server.exe
    *.dll
  win-x64-cuda/
    llama-server.exe
    *.dll
  win-x64-vulkan/
    llama-server.exe
    *.dll
```

默认 `config.json` 使用：

```json
"runtime": {
  "mode": "auto"
}
```

这会在 64 位 Windows 上选择 `win-x64-cpu`，在 32 位 Windows 上选择 `win-x86-cpu`。

GPU 模式需要手动改配置：

```json
"runtime": {
  "mode": "cuda",
  "nGpuLayers": 35
}
```

或：

```json
"runtime": {
  "mode": "vulkan",
  "nGpuLayers": 35
}
```

说明：

- 32 位 Windows 只能使用 `win-x86-cpu`，且受内存地址空间限制，只适合非常小的模型。
- llama.cpp 官方 release 通常不提供 32 位 Windows 包；如果你确实需要 32 位，需要自行准备或编译 `win-x86-cpu`。
- 如果你没有 GPU 运行时，保持 `mode: "auto"` 或 `mode: "cpu"` 最稳。
- CUDA 运行时可能还需要对应 CUDA runtime DLL。陌生机型优先使用 CPU 包。
- llama.cpp 项目地址：https://github.com/ggml-org/llama.cpp
