把 GGUF 模型文件放在这个目录。

示例：
  models\qwen2.5-3b-instruct-q4_k_m.gguf

如果 config.json 里的 model.file 为空，启动器会自动选择本目录下按文件名排序的第一个 .gguf 文件。
如果你有多个模型，建议在 config.json 中明确填写：

  "model": {
    "file": "你的模型文件名.gguf"
  }

首次启动时，模型会复制到：

  %LOCALAPPDATA%\PortableOfflineAI\models

后续如果本机缓存模型已经存在且文件大小一致，会跳过复制。

