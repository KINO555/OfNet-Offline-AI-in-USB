# 离线知识库说明

把资料放到：

```text
knowledge\raw\
```

支持：

- `.txt`
- `.md`
- `.markdown`
- `.csv`
- `.docx`
- `.pptx`
- `.xlsx`
- 文本型 `.pdf`

然后双击：

```text
prepare-knowledge.bat
```

脚本会生成：

```text
knowledge\text\              PDF 提取出的文本
knowledge\index\knowledge.json
web\knowledge\index.json     网页聊天界面读取的索引
```

## Office 文档支持

`.docx`、`.pptx`、`.xlsx` 会直接提取文件内部的文字，不需要安装 Office。旧版 `.doc`、`.ppt`、`.xls` 暂不支持，建议先另存为新版格式。

## PDF 支持

PDF 需要一个便携的 `pdftotext.exe`：

```text
tools\poppler\pdftotext.exe
```

如果 PDF 是扫描图片，`pdftotext.exe` 也读不出文字。扫描版 PDF 需要先运行 OCR。

## OCR 支持

把图片或扫描版 PDF 放到：

```text
ocr\input\
```

然后双击：

```text
prepare-ocr.bat
```

OCR 文本会输出到：

```text
knowledge\raw\ocr\
```

再运行 `prepare-knowledge.bat` 即可进入知识库。

OCR 需要：

```text
tools\tesseract\tesseract.exe
tools\tesseract\tessdata\eng.traineddata
tools\tesseract\tessdata\chi_sim.traineddata
```

扫描版 PDF 还需要：

```text
tools\poppler\pdftoppm.exe
```

## 检索方式

当前是离线轻量检索：

- 英文/数字按词检索。
- 中文按 2 字、3 字重叠片段检索。
- 网页提问时会先检索知识库，再把相关片段注入给本地模型。

不需要向量数据库，不需要 embedding 模型，不需要联网。
