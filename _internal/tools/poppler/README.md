# Poppler 放置说明

如果要让知识库支持文本型 PDF，请把 Poppler 的 `pdftotext.exe` 放到这里：

```text
tools\poppler\pdftotext.exe
```

如果要让 OCR 支持扫描版 PDF，还需要：

```text
tools\poppler\pdftoppm.exe
```

可以先运行：

```text
prepare-ocr-runtime.bat
```

它会尝试下载 Poppler Windows release zip，找到里面包含 `pdftoppm.exe` 的目录，并把同目录文件复制到 `tools\poppler\`。

只放 `pdftotext.exe` 可能不够，某些 Poppler 发行包还需要同目录 DLL。最简单做法是把包含 `pdftotext.exe` 的 Poppler `bin` 目录里的相关文件复制到 `tools\poppler\`。

没有这个工具时，知识库仍然支持 `.txt`、`.md`、`.markdown`。

扫描版 PDF 不属于文本型 PDF，需要先运行 OCR。
