# 推荐 GGUF 模型

v0.5 的 Windows 启动器提供「模型设置」。完整包使用 Qwen3.5 4B Q4_K_M。首次设置包按机器内存推荐 Qwen2.5 1.5B 或 Qwen3.5 2B、4B，也可选装 9B。下载前显示体积，下载后检查 SHA-256。下文保留兼容旧模型和脚本的准备说明。

你的目标是 64GB U 盘、8GB 内存、尽量多陌生 Windows 电脑、偏中文能力。建议优先使用 Qwen2.5 Instruct 系列的 GGUF 量化模型。

## 推荐顺序

当前项目已经在 `config.json` 里预置两个可选模型：

- `Qwen2.5 3B Instruct Q4_K_M`
- `DeepSeek R1 0528 Qwen3 8B Q4`

联网准备 U 盘时可以双击：

```bat
prepare-recommended-models.bat
```

切换当前启动模型时双击：

```bat
select-model.bat
```

切换后需要重新运行 `start.bat`，因为 `llama-server` 每次启动只加载一个 GGUF 模型。

### 1. 稳妥优先：Qwen2.5-1.5B-Instruct Q4_K_M

适合旧电脑、8GB 内存、速度优先、成功率优先。

模型页：

```text
https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/tree/main
```

直接下载命令：

```bat
prepare-direct-gguf.bat "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf?download=true"
```

### 2. 默认推荐：Qwen2.5-3B-Instruct Q4_K_M

中文能力更好，8GB 内存机器通常更吃紧，但仍是这个项目的默认推荐方向。

模型页：

```text
https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/tree/main
```

直接下载命令：

```bat
prepare-direct-gguf.bat "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf?download=true"
```

### 3. 32 位或非常旧电脑：Qwen2.5-0.5B-Instruct Q4_K_M

能力较弱，但文件小、启动成功率高，适合兼容性测试。

模型页：

```text
https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/tree/main
```

直接下载命令：

```bat
prepare-direct-gguf.bat "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf?download=true"
```

## DeepSeek 可选模型

如果更看重推理能力，可以准备 DeepSeek 的 GGUF 量化模型。DeepSeek 不建议作为“陌生电脑兼容优先”的唯一默认模型，因为推理模型通常更慢、更吃内存。

### 1. 推理能力优先：DeepSeek-R1-0528-Qwen3-8B Q4

推荐给 16GB 内存或性能较好的 64 位电脑。它更适合“深度思考”类问题，但在 8GB 内存电脑上可能启动慢或失败。

模型页：

```text
https://huggingface.co/deepseek-ai/DeepSeek-R1-0528-Qwen3-8B
```

准备方式：下载它的 GGUF 量化版本，优先选择 `Q4_K_M` 或类似 4-bit 均衡量化文件，然后用：

```bat
prepare-direct-gguf.bat "<你的 DeepSeek GGUF 下载链接>"
```

当前 `prepare-recommended-models.bat` 使用的 DeepSeek GGUF 下载链接来自：

```text
https://huggingface.co/unsloth/DeepSeek-R1-0528-Qwen3-8B-GGUF
```

### 2. 兼容性优先：DeepSeek-R1-Distill-Qwen-1.5B Q4_K_M

适合旧电脑、8GB 内存、便携测试。它比 8B 小很多，但推理和知识能力也明显弱。

模型页：

```text
https://huggingface.co/deepseek-ai/DeepSeek-R1-Distill-Qwen-1.5B
```

### 3. 折中选择：DeepSeek-R1-Distill-Qwen-7B Q4_K_M

适合 16GB 内存电脑。它比 1.5B 强，但不如 8B 兼容，也不建议作为 8GB 陌生电脑默认模型。

模型页：

```text
https://huggingface.co/deepseek-ai/DeepSeek-R1-Distill-Qwen-7B
```

## 量化怎么选

- `Q4_K_M`：推荐默认，体积、速度、质量比较均衡。
- `Q5_K_M`：质量稍好，文件稍大，8GB 内存可能更吃紧。
- `Q3_K_M` / `Q2_K`：更小更快，但回答质量下降明显。
- `FP16`：不建议本项目使用，文件大，对内存要求高。

## 准备完成后

下载完成后运行：

```bat
check.bat
```

如果诊断显示模型和 runtime 都通过，再运行：

```bat
start.bat
```
