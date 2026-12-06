# Third-party components and release checklist

This project can download or redistribute third-party software and model files. Those files are not covered by any license chosen for this project's own scripts and web UI.

## llama.cpp

- Upstream: https://github.com/ggml-org/llama.cpp
- Upstream license: https://github.com/ggml-org/llama.cpp/blob/master/LICENSE
- Current upstream repository identifies the project license as MIT.

When publishing a prepared runtime, retain the exact license and notices supplied by the downloaded llama.cpp release.

## Tesseract OCR and tessdata

- Engine: https://github.com/tesseract-ocr/tesseract
- Engine license: https://github.com/tesseract-ocr/tesseract/blob/main/LICENSE
- Language data: https://github.com/tesseract-ocr/tessdata_fast

The Tesseract repository identifies its engine code as Apache-2.0 and notes that dependencies can use other licenses. Keep the license files shipped by the exact Windows distribution, including dependency notices and the applicable tessdata license.

## Poppler Windows package

- Windows packaging project: https://github.com/oschwartz10612/poppler-windows
- Poppler upstream: https://gitlab.freedesktop.org/poppler/poppler

The Windows packaging repository has its own license, while the Poppler binaries and bundled dependencies retain their separate upstream licenses. Poppler upstream is GPL-licensed. Do not treat the packaging repository's license as the license for every binary inside its ZIP. Keep the complete license directory from the downloaded package and review the distribution obligations before publishing a portable ZIP.

## GGUF models

Every model has its own license. Quantization does not replace the base model license.

The v0.5 complete package uses Qwen3.5-4B Q4_K_M from ggml-org under Apache-2.0. See `../models/Qwen3.5-4B-NOTICE.txt` for the pinned file and checksum, and `Apache-2.0.txt` for the full license.

The earlier Qwen model `Qwen/Qwen2.5-3B-Instruct-GGUF` is identified as `qwen-research`:

https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF

Before publishing a ZIP that contains this or another GGUF:

1. Open the exact model repository and its base-model repository.
2. Read the current license and acceptable-use terms.
3. Confirm that redistribution, not only local use, is allowed for your intended audience.
4. Include the model license, model card link, model filename, source URL, and any required attribution in the release.
5. Repeat the check separately for DeepSeek, Unsloth, community quantizations, or user-added models.

## Project license

The original Ofnet code is released under the MIT license in [LICENSE](../../LICENSE). Third-party components retain their own licenses.

The bundled Markdown parser Marked is distributed under its own [MIT license](../web/marked-LICENSE.md).

This checklist is an engineering release aid, not legal advice.
