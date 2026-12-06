# Portable Tesseract OCR

Put a portable Windows Tesseract runtime here:

```text
tools\tesseract\tesseract.exe
tools\tesseract\tessdata\eng.traineddata
tools\tesseract\tessdata\chi_sim.traineddata
```

You can run this helper first:

```text
prepare-ocr-runtime.bat
```

It can download the `eng` and `chi_sim` language data files. If you have a portable Tesseract zip package, install it with:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Prepare-OcrRuntime.ps1 -TesseractZipUrl "<portable-tesseract-zip-url>"
```

The OCR script uses:

```text
tesseract.exe <image> stdout -l chi_sim+eng --tessdata-dir tools\tesseract\tessdata
```

PDF OCR additionally needs Poppler:

```text
tools\poppler\pdftoppm.exe
```

The chat page OCR button uses the same files through the local OCR service started by `start.bat`.

Do not put installers here. Put the extracted portable executable and language data files here so the U disk can work offline.
