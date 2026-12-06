(function () {
  "use strict";

  const runtimeConfig = window.PORTABLE_OFFLINE_AI_CONFIG || {};
  const config = {
    apiPath: runtimeConfig.apiPath || "/v1/chat/completions",
    apiKey: typeof runtimeConfig.apiKey === "string" ? runtimeConfig.apiKey : "",
    securityEnabled: Boolean(runtimeConfig.securityEnabled),
    model: runtimeConfig.model || "local-model",
    systemPrompt:
      runtimeConfig.systemPrompt ||
      "请用简洁、清晰的语言直接回答。默认用中文，并跟随用户指定的语言。代码放在标注语言的 Markdown 代码块中，保持可直接复制。",
    temperature: Number(runtimeConfig.temperature !== undefined ? runtimeConfig.temperature : 0.2),
    topP: Number(runtimeConfig.topP !== undefined ? runtimeConfig.topP : 0.9),
    maxTokens: Number(runtimeConfig.maxTokens !== undefined ? runtimeConfig.maxTokens : 1024),
    ctxSize: Number(runtimeConfig.ctxSize !== undefined ? runtimeConfig.ctxSize : 2048),
    parallel: Number(runtimeConfig.parallel || 1),
    maxHistoryMessages: Number(runtimeConfig.maxHistoryMessages !== undefined ? runtimeConfig.maxHistoryMessages : 20),
    promptReserveTokens: Number(runtimeConfig.promptReserveTokens !== undefined ? runtimeConfig.promptReserveTokens : 384),
    theme: runtimeConfig.theme || "light",
    knowledgeEnabled: runtimeConfig.knowledgeEnabled !== undefined ? Boolean(runtimeConfig.knowledgeEnabled) : true,
    knowledgeMaxChunks: Number(runtimeConfig.knowledgeMaxChunks !== undefined ? runtimeConfig.knowledgeMaxChunks : 4),
    knowledgeMaxChars: Number(runtimeConfig.knowledgeMaxChars !== undefined ? runtimeConfig.knowledgeMaxChars : 1600),
    knowledgeMinScore: Number(runtimeConfig.knowledgeMinScore !== undefined ? runtimeConfig.knowledgeMinScore : 2),
    activeModelName: runtimeConfig.activeModelName || runtimeConfig.model || "local-model",
    modelOptions: Array.isArray(runtimeConfig.modelOptions) ? runtimeConfig.modelOptions : [],
    hardware: runtimeConfig.hardware && typeof runtimeConfig.hardware === "object" ? runtimeConfig.hardware : null,
    temporaryFiles: Object.assign(
      {
        enabled: true,
        maxFiles: 4,
        maxBytes: 15728640,
        maxChars: 12000,
        allowedExtensions: [".txt", ".md", ".markdown", ".csv", ".log", ".json", ".pdf", ".docx", ".pptx", ".xlsx"]
      },
      runtimeConfig.temporaryFiles || {}
    ),
    documentExtraction: Object.assign(
      {
        enabled: true,
        serviceUrl: "http://127.0.0.1:18081",
        maxUploadBytes: 15728640,
        maxExtractedChars: 120000,
        chunkChars: 900,
        overlapChars: 120,
        maxChunks: 6,
        ocrFallbackForPdf: true,
        allowedExtensions: [".txt", ".md", ".markdown", ".csv", ".log", ".json", ".pdf", ".docx", ".pptx", ".xlsx"]
      },
      runtimeConfig.documentExtraction || {}
    ),
    chatHistory: Object.assign(
      {
        enabled: true,
        defaultSave: false,
        directory: "chats",
        formats: ["md", "json"]
      },
      runtimeConfig.chatHistory || {}
    ),
    ocr: Object.assign(
      {
        enabled: true,
        language: "chi_sim+eng",
        dpi: 200,
        maxPdfPages: 20,
        processTimeoutSeconds: 120,
        inputPath: "ocr\\input",
        outputPath: "knowledge\\raw\\ocr",
        serviceEnabled: true,
        serviceUrl: "http://127.0.0.1:18081",
        maxUploadBytes: 5242880,
        maxChars: 5000,
        allowedExtensions: [".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".pdf"]
      },
      runtimeConfig.ocr || {}
    )
  };

  const messageList = document.getElementById("messageList");
  const chatForm = document.getElementById("chatForm");
  const promptInput = document.getElementById("promptInput");
  const sendButton = document.getElementById("sendButton");
  const stopButton = document.getElementById("stopButton");
  const clearButton = document.getElementById("clearButton");
  const themeSelect = document.getElementById("themeSelect");
  const statusText = document.getElementById("statusText");
  const knowledgeStatus = document.getElementById("knowledgeStatus");
  const temperatureInput = document.getElementById("temperatureInput");
  const temperatureValue = document.getElementById("temperatureValue");
  const contextSizeSelect = document.getElementById("contextSizeSelect");
  const contextStatus = document.getElementById("contextStatus");
  const systemPromptInput = document.getElementById("systemPromptInput");
  const resetPromptButton = document.getElementById("resetPromptButton");
  const modelSelect = document.getElementById("modelSelect");
  const strictMaterialToggle = document.getElementById("strictMaterialToggle");
  const fileInput = document.getElementById("fileInput");
  const temporaryFileList = document.getElementById("temporaryFileList");
  const clearFilesButton = document.getElementById("clearFilesButton");
  const documentStatus = document.getElementById("documentStatus");
  const dropHint = document.getElementById("dropHint");
  const saveChatToggle = document.getElementById("saveChatToggle");
  const chooseChatFolderButton = document.getElementById("chooseChatFolderButton");
  const exportChatButton = document.getElementById("exportChatButton");
  const savedChatSelect = document.getElementById("savedChatSelect");
  const loadChatButton = document.getElementById("loadChatButton");
  const openChatButton = document.getElementById("openChatButton");
  const openChatFileInput = document.getElementById("openChatFileInput");
  const chatSaveStatus = document.getElementById("chatSaveStatus");
  const ocrModeToggle = document.getElementById("ocrModeToggle");
  const ocrImageInput = document.getElementById("ocrImageInput");
  const ocrImageList = document.getElementById("ocrImageList");
  const clearOcrButton = document.getElementById("clearOcrButton");
  const ocrStatus = document.getElementById("ocrStatus");
  const attachDocumentButton = document.getElementById("attachDocumentButton");
  const attachOcrButton = document.getElementById("attachOcrButton");
  const workspacePanel = document.getElementById("workspacePanel");
  const knowledgePanel = document.getElementById("knowledgePanel");
  const settingsPanel = document.getElementById("settingsPanel");
  const knowledgeButton = document.getElementById("knowledgeButton");
  const settingsButton = document.getElementById("settingsButton");
  const knowledgeFileInput = document.getElementById("knowledgeFileInput");
  const knowledgeUploadButton = document.getElementById("knowledgeUploadButton");
  const knowledgeDropZone = document.getElementById("knowledgeDropZone");
  const knowledgeDocuments = document.getElementById("knowledgeDocuments");
  const knowledgeActionStatus = document.getElementById("knowledgeActionStatus");
  const knowledgeErrors = document.getElementById("knowledgeUploadErrors");
  const refreshKnowledgeButton = document.getElementById("refreshKnowledgeButton");
  const welcomeTemplate = messageList.firstElementChild.cloneNode(true);

  let messages = [{ role: "system", content: config.systemPrompt }];
  let abortController = null;
  let knowledgeIndex = null;
  let knowledgeIndexRevision = 0;
  let knowledgeLibraryBusy = false;
  let knowledgeLibraryReady = false;
  let knowledgeLibraryStarted = false;
  let knowledgeUploadLimit = Number(config.documentExtraction.maxUploadBytes);
  let temporaryFiles = [];
  let ocrItems = [];
  let documentServiceReady = false;
  let ocrServiceReady = false;
  let chatDirectoryHandle = null;
  let savedChatEntries = [];
  let conversationStartedAt = new Date();
  let conversationId = makeConversationId(conversationStartedAt);
  let shouldStickToBottom = true;
  const streamedText = new WeakMap();
  const stoppedMarker = "[已停止]";
  const markdownRenderer = new window.marked.Renderer();
  markdownRenderer.html = ({ text }) => escapeMarkup(text);
  markdownRenderer.image = ({ text }) => escapeMarkup(text);
  markdownRenderer.link = function ({ href, tokens }) {
    const label = this.parser.parseInline(tokens);
    if (!/^https?:\/\//i.test(href)) {
      return label;
    }
    return '<a target="_blank" rel="noopener noreferrer" href="' + escapeMarkup(href) + '">' + label + '</a>';
  };
  function setStatus(text, isWarning) {
    const connected = text === getConnectedStatusText();
    statusText.textContent = connected ? "本地运行" : text;
    statusText.title = text;
    statusText.parentElement.classList.toggle("is-warning", Boolean(isWarning));
    statusText.parentElement.classList.toggle("is-connected", connected);
  }

  function getConnectedStatusText() {
    const parts = ["\u672c\u5730\u670d\u52a1\u5df2\u8fde\u63a5"];
    if (config.securityEnabled) {
      parts.push("\u4f1a\u8bdd\u5df2\u4fdd\u62a4");
    }
    if (config.hardware && config.hardware.profileName) {
      parts.push(config.hardware.profileName);
    }
    return parts.join(" \u00b7 ");
  }

  function getLocalApiHeaders(includeJsonContentType) {
    const headers = {};
    if (includeJsonContentType) {
      headers["Content-Type"] = "application/json";
    }
    if (config.apiKey) {
      headers.Authorization = `Bearer ${config.apiKey}`;
    }
    return headers;
  }

  function getLocalToolsHeaders(includeJsonContentType) {
    const headers = {};
    if (includeJsonContentType) {
      headers["Content-Type"] = "application/json";
    }
    if (config.apiKey) {
      headers["X-Portable-Token"] = config.apiKey;
    }
    return headers;
  }

  function setDocumentStatus(text, isWarning) {
    if (!documentStatus) {
      return;
    }
    documentStatus.textContent = text;
    documentStatus.style.color = isWarning ? "var(--warning)" : "var(--muted)";
  }

  function setKnowledgeStatus(text, isWarning) {
    if (!knowledgeStatus) {
      return;
    }
    knowledgeStatus.textContent = text;
    knowledgeStatus.style.color = isWarning ? "var(--warning)" : "var(--signal)";
  }

  function normalizeTheme(value) {
    return value === "dark" ? "dark" : "light";
  }

  function getInitialTheme() {
    try {
      const storedTheme = localStorage.getItem("portableOfflineAiTheme");
      if (storedTheme === "dark" || storedTheme === "light") {
        return storedTheme;
      }
    } catch (error) {}

    return normalizeTheme(config.theme);
  }

  function applyTheme(theme) {
    const nextTheme = normalizeTheme(theme);
    document.documentElement.dataset.theme = nextTheme;
    document.documentElement.style.colorScheme = nextTheme;
    if (themeSelect) {
      themeSelect.value = nextTheme;
    }

    try {
      localStorage.setItem("portableOfflineAiTheme", nextTheme);
    } catch (error) {}
  }

  function initThemeControl() {
    applyTheme(getInitialTheme());
    if (!themeSelect) {
      return;
    }

    themeSelect.addEventListener("change", function () {
      applyTheme(themeSelect.value);
    });
  }

  function getKnowledgeMaxChars() {
    let value = config.knowledgeMaxChars;
    try {
      value = Number(localStorage.getItem("portableOfflineAiKnowledgeChars")) || value;
    } catch (error) {}
    return Math.min(6000, Math.max(600, Number(value) || 1600));
  }
  function refreshKnowledgeStatus() {
    if (!knowledgeIndex || !Array.isArray(knowledgeIndex.chunks)) {
      return;
    }

    const documentCount = Array.isArray(knowledgeIndex.documents) ? knowledgeIndex.documents.length : 0;
    const errorCount = Array.isArray(knowledgeIndex.errors) ? knowledgeIndex.errors.length : 0;
    const errorText = errorCount > 0 ? `\uff1b${errorCount} \u4e2a\u6587\u4ef6\u89e3\u6790\u5931\u8d25` : "";
    if (knowledgeIndex.chunks.length > 0) {
      setKnowledgeStatus(`${documentCount} 份资料可检索 · ${knowledgeIndex.chunks.length} 个片段${errorText}`, errorCount > 0);
    }
  }

  async function initContextControls() {
    const active = getContextSize();
    document.getElementById("activeContextSize").textContent = active.toLocaleString() + " token 生效中";
    let saved = config.ctxSize;
    const update = function (value) {
      if (!Array.from(contextSizeSelect.options).some((option) => Number(option.value) === value)) {
        contextSizeSelect.add(new Option(value.toLocaleString() + " token", String(value)));
      }
      contextSizeSelect.value = String(value);
    };
    update(saved);

    if (!config.apiKey) {
      contextStatus.textContent = "从 Ofnet 启动器打开聊天后可修改。";
      return;
    }

    const showStatus = function () {
      contextStatus.textContent = saved === config.ctxSize
        ? ""
        : "已保存。回到 Ofnet 启动器，停止并重新启动后生效。";
    };

    try {
      const settings = await requestLocalToolsJson("/settings/context", "GET");
      saved = settings.ctxSize;
      update(saved);
      showStatus();
    } catch (error) {
      contextStatus.textContent = "暂时无法读取窗口设置，当前窗口仍可使用。";
      return;
    }

    contextSizeSelect.disabled = false;
    contextSizeSelect.addEventListener("change", async function () {
      contextSizeSelect.disabled = true;
      contextStatus.textContent = "正在保存…";
      try {
        const settings = await requestLocalToolsJson("/settings/context", "POST", {
          ctxSize: Number(contextSizeSelect.value)
        });
        saved = settings.ctxSize;
        showStatus();
      } catch (error) {
        update(saved);
        contextStatus.textContent = "保存失败，请重试。" + (saved === config.ctxSize ? "" : "上次保存的设置将在重启后生效。");
      } finally {
        contextSizeSelect.disabled = false;
      }
    });
  }
  function scrollToBottom(force) {
    if (!force && !shouldStickToBottom) {
      return;
    }
    messageList.scrollTop = messageList.scrollHeight;
    shouldStickToBottom = true;
  }

  messageList.addEventListener("scroll", function () {
    const remaining = messageList.scrollHeight - messageList.scrollTop - messageList.clientHeight;
    shouldStickToBottom = remaining < 96;
  }, { passive: true });

  function pad2(value) {
    return String(value).padStart(2, "0");
  }

  function pad3(value) {
    return String(value).padStart(3, "0");
  }

  function makeConversationSuffix() {
    if (window.crypto && window.crypto.getRandomValues) {
      const values = new Uint32Array(1);
      window.crypto.getRandomValues(values);
      return values[0].toString(36).padStart(7, "0").slice(-7);
    }

    return Math.floor(Math.random() * 0xffffffff).toString(36).padStart(7, "0").slice(-7);
  }

  function makeConversationId(date) {
    return [
      date.getFullYear(),
      pad2(date.getMonth() + 1),
      pad2(date.getDate()),
      "-",
      pad2(date.getHours()),
      pad2(date.getMinutes()),
      pad2(date.getSeconds()),
      "-",
      pad3(date.getMilliseconds()),
      "-",
      makeConversationSuffix()
    ].join("");
  }

  function startNewConversation() {
    conversationStartedAt = new Date();
    conversationId = makeConversationId(conversationStartedAt);
  }

  function setChatSaveStatus(text, isWarning) {
    if (!chatSaveStatus) {
      return;
    }
    chatSaveStatus.textContent = text;
    chatSaveStatus.style.color = isWarning ? "var(--warning)" : "var(--muted)";
  }

  function setOcrStatus(text, isWarning) {
    if (!ocrStatus) {
      return;
    }
    ocrStatus.textContent = text;
    ocrStatus.style.color = isWarning ? "var(--warning)" : "var(--muted)";
  }

  function escapeMarkup(text) {
    return String(text || "").replace(/[&<>"']/g, (char) => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
    })[char]);
  }

  function renderAssistantMessage(bubble, text, streaming, stopped) {
    bubble.classList.add("markdown");
    bubble.innerHTML = window.marked.parse(text, { renderer: markdownRenderer, gfm: true });
    if (!streaming) {
      bubble.querySelectorAll("pre > code").forEach(function (code) {
        const pre = code.parentElement;
        const block = document.createElement("div");
        block.className = "code-block";
        const toolbar = document.createElement("div");
        toolbar.className = "code-toolbar";
        const language = document.createElement("span");
        language.textContent = Array.from(code.classList)
          .find((name) => name.startsWith("language-"))?.slice(9) || "代码";
        const button = document.createElement("button");
        button.type = "button";
        button.textContent = "复制代码";
        button.addEventListener("click", async function () {
          const value = code.textContent;
          try {
            await navigator.clipboard.writeText(value);
            button.textContent = "已复制";
          } catch (error) {
            // A browser can restrict clipboard access. Keep the code selected for Ctrl+C.
            const selection = window.getSelection();
            const range = document.createRange();
            range.selectNodeContents(code);
            selection.removeAllRanges();
            selection.addRange(range);
            button.textContent = "按 Ctrl+C 复制";
          }
        });
        toolbar.append(language, button);
        pre.replaceWith(block);
        block.append(toolbar, pre);
      });
    }
    if (stopped) {
      const status = document.createElement("p");
      status.className = "answer-stopped";
      status.textContent = "已停止生成";
      bubble.appendChild(status);
    }
  }

  function createMessage(role, content, isError, stopped) {
    const welcome = messageList.querySelector(".welcome");
    if (welcome) {
      welcome.remove();
    }
    const article = document.createElement("article");
    article.className = `message ${role}`;
    article.setAttribute("aria-label", role === "user" ? "你的消息" : "AI 回复");

    const avatar = document.createElement("div");
    avatar.className = "avatar";
    avatar.textContent = role === "user" ? "\u4f60" : "AI";
    avatar.setAttribute("aria-hidden", "true");

    const bubble = document.createElement("div");
    bubble.className = isError ? "bubble error" : "bubble";
    if (role === "assistant" && !isError) {
      const text = content || "";
      renderAssistantMessage(bubble, stopped ? text.replace(/\n\n\[已停止\]$|^\[已停止\]$/u, "") : text, false, stopped);
    } else {
      bubble.textContent = content || "";
    }

    article.appendChild(avatar);
    article.appendChild(bubble);
    messageList.appendChild(article);
    scrollToBottom(role === "user");

    return bubble;
  }

  function isStrictMaterialMode() {
    return Boolean(strictMaterialToggle && strictMaterialToggle.checked);
  }

  function formatKnowledgeLocation(value) {
    const location = String(value || "");
    const page = /^Page (\d+)$/i.exec(location);
    const slide = /^Slide (\d+)( notes)?$/i.exec(location);
    if (page) {
      return `第 ${page[1]} 页`;
    }
    if (slide) {
      return `第 ${slide[1]} 张幻灯片${slide[2] ? "的备注" : ""}`;
    }
    return location.replace(/^Sheet\s+/i, "工作表 ");
  }

  function createMessageEvidence(hits) {
    return {
      strictMaterialMode: isStrictMaterialMode(),
      knowledge: (hits || []).map(function (hit) {
        return {
          source: String(hit.source || ""),
          path: String(hit.path || ""),
          location: String(hit.location || ""),
          chunkIndex: Number(hit.chunkIndex || 0),
          score: Number(Number(hit.score || 0).toFixed(3))
        };
      }),
      temporaryFiles: temporaryFiles.map(function (file) {
        return {
          name: file.name,
          size: Number(file.size || 0),
          extractor: String(file.extractor || ""),
          encoding: String(file.encoding || ""),
          textLength: String(file.text || "").length,
          truncated: Boolean(file.truncated),
          unitCount: Number(file.unitCount || 0)
        };
      }),
      ocrFiles: ocrItems.map(function (file) {
        return { name: file.name, size: Number(file.size || 0), textLength: String(file.text || "").length };
      }),
      knowledgeMaxChars: getKnowledgeMaxChars()
    };
  }

  function addCitations(bubble, hits, storedEvidence) {
    const evidence = storedEvidence || createMessageEvidence(hits);
    const knowledgeSources = Array.isArray(evidence.knowledge) ? evidence.knowledge : [];
    const fileSources = Array.isArray(evidence.temporaryFiles) ? evidence.temporaryFiles : [];
    const ocrSources = Array.isArray(evidence.ocrFiles) ? evidence.ocrFiles : [];
    const hasKnowledge = knowledgeSources.length > 0;
    const hasFiles = fileSources.length > 0;
    const hasOcr = ocrSources.length > 0;
    if (!hasKnowledge && !hasFiles && !hasOcr) {
      return;
    }

    const citationBox = document.createElement("details");
    citationBox.className = "citations";
    const summary = document.createElement("summary");
    const sourceCount = knowledgeSources.length + fileSources.length + ocrSources.length;
    summary.textContent = `\u5f15\u7528\u4e0e\u672c\u5730\u8d44\u6599 \u00b7 ${sourceCount}`;
    citationBox.appendChild(summary);

    const sourceList = document.createElement("div");
    sourceList.className = "citation-list";
    function appendSource(label, text, detail) {
      const row = document.createElement("div");
      row.className = "citation-row";
      const marker = document.createElement("strong");
      marker.textContent = label;
      const content = document.createElement("span");
      content.textContent = text;
      if (detail) {
        content.title = detail;
      }
      row.appendChild(marker);
      row.appendChild(content);
      sourceList.appendChild(row);
    }
    if (hasKnowledge) {
      knowledgeSources.forEach(function (hit, index) {
        const title = String(hit.source || hit.path || "知识库");
        const location = formatKnowledgeLocation(hit.location);
        appendSource(`K${index + 1}`, location ? `${title} · ${location}` : title, String(hit.path || ""));
      });
    }
    if (hasFiles) {
      fileSources.forEach(function (file, index) {
        const meta = [getDocumentExtractorLabel(file), file.textLength ? `${file.textLength} \u5b57` : "", file.truncated ? "\u5df2\u622a\u65ad" : ""].filter(Boolean).join(" \u00b7 ");
        appendSource(`F${index + 1}`, file.name, meta);
      });
    }
    if (hasOcr) {
      ocrSources.forEach(function (file, index) {
        appendSource(`O${index + 1}`, file.name, "OCR");
      });
    }
    citationBox.appendChild(sourceList);
    bubble.parentElement.appendChild(citationBox);
    scrollToBottom();
  }

  function setBusy(isBusy) {
    chatForm.classList.toggle("is-busy", isBusy);
    messageList.setAttribute("aria-busy", String(isBusy));
    sendButton.disabled = isBusy;
    stopButton.disabled = !isBusy;
    promptInput.disabled = isBusy;
    clearButton.disabled = isBusy;
    if (fileInput) {
      fileInput.disabled = isBusy;
    }
    attachDocumentButton.disabled = isBusy || !config.temporaryFiles.enabled;
    if (clearFilesButton) {
      clearFilesButton.disabled = isBusy || temporaryFiles.length === 0;
    }
    if (exportChatButton) {
      exportChatButton.disabled = isBusy || messages.length <= 1;
    }
    if (loadChatButton) {
      loadChatButton.disabled = isBusy || savedChatEntries.length === 0;
    }
    if (openChatButton) {
      openChatButton.disabled = isBusy;
    }
    updateOcrControls(isBusy);
  }

  function clampTemperature(value) {
    const number = Number(value);
    if (!Number.isFinite(number)) {
      return 0.2;
    }
    return Math.min(1.5, Math.max(0, number));
  }

  function updateTemperatureLabel() {
    if (!temperatureInput || !temperatureValue) {
      return;
    }
    temperatureValue.textContent = clampTemperature(temperatureInput.value).toFixed(2);
  }

  function getCurrentTemperature() {
    if (!temperatureInput) {
      return clampTemperature(config.temperature);
    }
    return clampTemperature(temperatureInput.value);
  }

  function getCurrentSystemPrompt() {
    if (!systemPromptInput) {
      return config.systemPrompt;
    }

    const text = systemPromptInput.value.trim();
    return text || config.systemPrompt;
  }

  function syncSystemMessage() {
    messages[0] = { role: "system", content: getCurrentSystemPrompt() };
  }

  function initSettingsControls() {
    if (modelSelect) {
      const options = config.modelOptions.length > 0
        ? config.modelOptions
        : [{ id: config.model, name: config.activeModelName, file: config.model }];
      modelSelect.innerHTML = "";
      options.forEach(function (option) {
        const element = document.createElement("option");
        element.value = option.file || option.id || "";
        const details = [];
        if (Number(option.sizeGB) > 0) {
          details.push(`${Number(option.sizeGB).toFixed(1)}GB`);
        }
        if (option.fitLabel) {
          details.push(option.fitLabel);
        }
        const baseLabel = option.name || option.file || option.id || "";
        element.textContent = details.length > 0 ? `${baseLabel} \u00b7 ${details.join(" \u00b7 ")}` : baseLabel;
        modelSelect.appendChild(element);
      });
      modelSelect.value = config.model;
    }

    if (temperatureInput) {
      temperatureInput.value = String(clampTemperature(config.temperature));
      updateTemperatureLabel();
      temperatureInput.addEventListener("input", updateTemperatureLabel);
    }

    if (systemPromptInput) {
      systemPromptInput.value = config.systemPrompt;
      systemPromptInput.addEventListener("input", syncSystemMessage);
    }

    if (resetPromptButton && systemPromptInput) {
      resetPromptButton.addEventListener("click", function () {
        systemPromptInput.value = config.systemPrompt;
        syncSystemMessage();
        systemPromptInput.focus();
      });
    }

    if (saveChatToggle) {
      saveChatToggle.checked = Boolean(config.chatHistory.enabled && config.chatHistory.defaultSave);
      if (!config.chatHistory.enabled) {
        saveChatToggle.disabled = true;
      }
    }

    if (strictMaterialToggle) {
      try {
        strictMaterialToggle.checked = localStorage.getItem("portableOfflineAiStrictMaterial") === "true";
      } catch (error) {
        strictMaterialToggle.checked = false;
      }
      strictMaterialToggle.addEventListener("change", function () {
        try {
          localStorage.setItem("portableOfflineAiStrictMaterial", String(strictMaterialToggle.checked));
        } catch (error) {}
      });
    }

    if (chooseChatFolderButton && !window.showDirectoryPicker) {
      chooseChatFolderButton.disabled = true;
    }

    updateChatHistoryControls();
  }

  function updateChatHistoryControls() {
    if (!config.chatHistory.enabled) {
      setChatSaveStatus("\u4fdd\u5b58\u5bf9\u8bdd\u5df2\u5728\u914d\u7f6e\u4e2d\u5173\u95ed", true);
      if (savedChatSelect) {
        savedChatSelect.disabled = true;
      }
      if (loadChatButton) {
        loadChatButton.disabled = true;
      }
      if (openChatButton) {
        openChatButton.disabled = true;
      }
      return;
    }

    if (chooseChatFolderButton) {
      chooseChatFolderButton.disabled = !window.showDirectoryPicker;
    }

    if (exportChatButton) {
      exportChatButton.disabled = messages.length <= 1;
    }

    if (savedChatSelect) {
      savedChatSelect.disabled = savedChatEntries.length === 0;
    }

    if (loadChatButton) {
      loadChatButton.disabled = savedChatEntries.length === 0;
    }

    if (openChatButton) {
      openChatButton.disabled = false;
    }

    if (saveChatToggle && saveChatToggle.checked) {
      if (chatDirectoryHandle) {
        setChatSaveStatus("\u5df2\u5f00\u542f\u4fdd\u5b58", false);
      } else if (window.showDirectoryPicker) {
        setChatSaveStatus("\u5df2\u5f00\u542f\uff0c\u9700\u9009\u62e9\u76ee\u5f55", true);
      } else {
        setChatSaveStatus("\u6d4f\u89c8\u5668\u4e0d\u652f\u6301\u76ee\u5f55\u5199\u5165\uff0c\u8bf7\u4f7f\u7528\u5bfc\u51fa", true);
      }
    } else {
      setChatSaveStatus("\u672a\u4fdd\u5b58", false);
    }
  }

  function getConversationPayload() {
    return {
      schemaVersion: 2,
      id: conversationId,
      startedAt: conversationStartedAt.toISOString(),
      savedAt: new Date().toISOString(),
      model: config.activeModelName,
      modelFile: config.model,
      temperature: getCurrentTemperature(),
      topP: config.topP,
      maxTokens: config.maxTokens,
      ctxSize: config.ctxSize,
      knowledgeMaxChars: getKnowledgeMaxChars(),
      strictMaterialMode: isStrictMaterialMode(),
      messages: messages.slice()
    };
  }

  function buildConversationMarkdown(payload) {
    const lines = [
      `# Ofnet 对话 ${payload.id}`,
      "",
      `- Started: ${payload.startedAt}`,
      `- Saved: ${payload.savedAt}`,
      `- Model: ${payload.model}`,
      `- Model file: ${payload.modelFile}`,
      `- Temperature: ${payload.temperature}`,
      "",
      "## Messages",
      ""
    ];

    payload.messages.forEach(function (message) {
      const title = message.role === "user" ? "User" : (message.role === "assistant" ? "Assistant" : "System");
      lines.push(`### ${title}`);
      lines.push("");
      lines.push(message.content || "");
      lines.push("");
      if (message.evidence) {
        const evidence = message.evidence;
        const sourceLines = [];
        (evidence.knowledge || []).forEach(function (item, index) {
          const reference = [item.source, item.path, formatKnowledgeLocation(item.location)].filter(Boolean).join(" · ");
          sourceLines.push(`[K${index + 1}] ${reference}`);
        });
        (evidence.temporaryFiles || []).forEach(function (item, index) {
          sourceLines.push(`[F${index + 1}] ${item.name}`);
        });
        (evidence.ocrFiles || []).forEach(function (item, index) {
          sourceLines.push(`[O${index + 1}] ${item.name}`);
        });
        if (sourceLines.length > 0) {
          lines.push("Sources:");
          lines.push("");
          lines.push(sourceLines.join("\n"));
          lines.push("");
        }
      }
    });

    return lines.join("\n");
  }

  function downloadTextFile(fileName, text, mimeType) {
    const blob = new Blob([text], { type: mimeType });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = fileName;
    document.body.appendChild(link);
    link.click();
    link.remove();
    URL.revokeObjectURL(url);
  }

  async function writeTextFileToDirectory(fileName, text) {
    if (!chatDirectoryHandle) {
      return false;
    }

    const handle = await chatDirectoryHandle.getFileHandle(fileName, { create: true });
    const writable = await handle.createWritable();
    await writable.write(text);
    await writable.close();
    return true;
  }

  async function saveConversationToDirectory() {
    const payload = getConversationPayload();
    const baseName = `chat-${payload.id}`;
    const md = buildConversationMarkdown(payload);
    const json = JSON.stringify(payload, null, 2);

    await writeTextFileToDirectory(`${baseName}.md`, md);
    await writeTextFileToDirectory(`${baseName}.json`, json);
    setChatSaveStatus("\u5df2\u4fdd\u5b58\u5bf9\u8bdd", false);
  }

  function exportConversation() {
    const payload = getConversationPayload();
    const baseName = `chat-${payload.id}`;
    downloadTextFile(`${baseName}.md`, buildConversationMarkdown(payload), "text/markdown;charset=utf-8");
    downloadTextFile(`${baseName}.json`, JSON.stringify(payload, null, 2), "application/json;charset=utf-8");
    setChatSaveStatus("\u5df2\u5bfc\u51fa\u5bf9\u8bdd", false);
  }

  async function maybeAutoSaveConversation() {
    if (!saveChatToggle || !saveChatToggle.checked) {
      updateChatHistoryControls();
      return;
    }

    if (!chatDirectoryHandle) {
      updateChatHistoryControls();
      return;
    }

    try {
      await saveConversationToDirectory();
      await refreshSavedChatList();
    } catch (error) {
      setChatSaveStatus(`\u4fdd\u5b58\u5931\u8d25\uff1a${error.message}`, true);
      console.error(error);
    }
  }

  function renderSavedChatSelect() {
    if (!savedChatSelect) {
      return;
    }

    savedChatSelect.innerHTML = "";
    const empty = document.createElement("option");
    empty.value = "";
    empty.textContent = savedChatEntries.length > 0
      ? "\u9009\u62e9\u5df2\u4fdd\u5b58\u5bf9\u8bdd"
      : "\u672a\u627e\u5230\u5386\u53f2\u5bf9\u8bdd";
    savedChatSelect.appendChild(empty);

    savedChatEntries.forEach(function (entry, index) {
      const option = document.createElement("option");
      option.value = String(index);
      option.textContent = entry.name;
      savedChatSelect.appendChild(option);
    });

    savedChatSelect.disabled = savedChatEntries.length === 0;
    if (loadChatButton) {
      loadChatButton.disabled = savedChatEntries.length === 0;
    }
  }

  async function refreshSavedChatList() {
    if (!chatDirectoryHandle || !savedChatSelect || !chatDirectoryHandle.entries) {
      renderSavedChatSelect();
      return;
    }

    const entries = [];
    for await (const entry of chatDirectoryHandle.entries()) {
      const name = entry[0];
      const handle = entry[1];
      if (handle.kind === "file" && /\.json$/i.test(name)) {
        entries.push({ name, handle });
      }
    }

    entries.sort(function (a, b) {
      return b.name.localeCompare(a.name);
    });
    savedChatEntries = entries;
    renderSavedChatSelect();
  }

  function normalizeLoadedMessages(rawMessages) {
    if (!Array.isArray(rawMessages)) {
      throw new Error("\u5386\u53f2\u5bf9\u8bdd\u683c\u5f0f\u4e0d\u6b63\u786e");
    }

    const loaded = rawMessages
      .filter(function (message) {
        return message && ["system", "user", "assistant"].indexOf(message.role) >= 0;
      })
      .map(function (message) {
        return {
          role: message.role,
          content: String(message.content || ""),
          evidence: message.evidence && typeof message.evidence === "object" ? message.evidence : null,
          stopped: Boolean(message.stopped)
        };
      });

    if (loaded.length === 0 || loaded[0].role !== "system") {
      loaded.unshift({ role: "system", content: getCurrentSystemPrompt() });
    }

    return loaded;
  }

  function renderLoadedConversation() {
    messageList.innerHTML = "";
    const visibleMessages = messages.slice(1);
    if (visibleMessages.length === 0) {
      createMessage("assistant", "\u5df2\u8f7d\u5165\u7a7a\u5bf9\u8bdd\u3002");
      return;
    }

    visibleMessages.forEach(function (message) {
      const bubble = createMessage(message.role === "user" ? "user" : "assistant", message.content || "", false, message.stopped);
      if (message.role === "assistant" && message.evidence) {
        addCitations(bubble, [], message.evidence);
      }
    });
  }

  function loadConversationPayload(payload) {
    if (!payload || typeof payload !== "object") {
      throw new Error("\u5386\u53f2\u5bf9\u8bdd\u683c\u5f0f\u4e0d\u6b63\u786e");
    }

    messages = normalizeLoadedMessages(payload.messages);
    const loadedDate = new Date(payload.startedAt || "");
    conversationStartedAt = Number.isNaN(loadedDate.getTime()) ? new Date() : loadedDate;
    conversationId = payload.id || makeConversationId(conversationStartedAt);

    if (strictMaterialToggle && payload.strictMaterialMode !== undefined) {
      strictMaterialToggle.checked = Boolean(payload.strictMaterialMode);
    }

    if (systemPromptInput && messages[0] && messages[0].content) {
      systemPromptInput.value = messages[0].content;
    }

    renderLoadedConversation();
    setChatSaveStatus("\u5df2\u8f7d\u5165\u5386\u53f2\u5bf9\u8bdd\uff0c\u53ef\u7ee7\u7eed\u63d0\u95ee", false);
    updateChatHistoryControls();
    promptInput.focus();
  }

  async function loadSelectedChatFromDirectory() {
    if (!savedChatSelect || !chatDirectoryHandle) {
      setChatSaveStatus("\u8bf7\u5148\u9009\u62e9 chats \u76ee\u5f55", true);
      return;
    }

    const index = Number(savedChatSelect.value);
    if (!Number.isInteger(index) || index < 0 || index >= savedChatEntries.length) {
      setChatSaveStatus("\u8bf7\u5148\u9009\u62e9\u4e00\u6b21\u5386\u53f2\u5bf9\u8bdd", true);
      return;
    }

    const file = await savedChatEntries[index].handle.getFile();
    const payload = JSON.parse(await file.text());
    loadConversationPayload(payload);
  }

  async function loadChatFile(file) {
    if (!file) {
      return;
    }

    const payload = JSON.parse(await file.text());
    loadConversationPayload(payload);
  }

  function getFileExtension(name) {
    const index = String(name || "").lastIndexOf(".");
    if (index < 0) {
      return "";
    }
    return String(name).slice(index).toLowerCase();
  }

  function formatBytes(bytes) {
    const value = Number(bytes) || 0;
    if (value >= 1048576) {
      return `${(value / 1048576).toFixed(1)} MB`;
    }
    if (value >= 1024) {
      return `${Math.ceil(value / 1024)} KB`;
    }
    return `${value} B`;
  }

  function getDocumentExtractorLabel(file) {
    const labels = {
      text: file.encoding ? `\u6587\u672c ${file.encoding}` : "\u6587\u672c",
      docx: "Word",
      pptx: "PPT",
      xlsx: "Excel",
      "pdf-text": "PDF \u6587\u672c",
      "pdf-ocr": "PDF OCR",
      "browser-text": "\u6587\u672c"
    };
    return labels[file.extractor] || String(file.extension || "\u6587\u6863").replace(/^\./, "").toUpperCase();
  }

  function splitTemporaryDocumentText(text) {
    const value = String(text || "").trim();
    if (!value) {
      return [];
    }
    const chunkChars = Math.max(200, Math.min(10000, Number(config.documentExtraction.chunkChars || 900)));
    const overlapChars = Math.max(0, Math.min(chunkChars - 1, Number(config.documentExtraction.overlapChars || 120)));
    const chunks = [];
    let start = 0;

    while (start < value.length) {
      let end = Math.min(value.length, start + chunkChars);
      if (end < value.length) {
        const boundary = value.lastIndexOf("\n", end);
        if (boundary > start + Math.floor(chunkChars * 0.6)) {
          end = boundary;
        }
      }
      const chunkText = value.slice(start, end).trim();
      if (chunkText) {
        chunks.push({
          index: chunks.length,
          text: chunkText,
          tokens: tokenizeKnowledgeText(chunkText)
        });
      }
      if (end >= value.length) {
        break;
      }
      start = Math.max(start + 1, end - overlapChars);
    }
    return chunks;
  }

  function renderTemporaryFiles() {
    if (!temporaryFileList) {
      return;
    }

    temporaryFileList.innerHTML = "";
    temporaryFiles.forEach(function (file, index) {
      const chip = document.createElement("div");
      chip.className = "file-chip";

      const label = document.createElement("span");
      const extractor = getDocumentExtractorLabel(file);
      const lengthText = `${String(file.text || "").length.toLocaleString()} \u5b57`;
      const warningText = file.truncated ? " \u00b7 \u5df2\u622a\u65ad" : "";
      label.textContent = `${file.name} \u00b7 ${extractor} \u00b7 ${lengthText}${warningText}`;
      label.title = `${file.name} (${formatBytes(file.size)})`;

      const remove = document.createElement("button");
      remove.type = "button";
      remove.textContent = "×";
      remove.setAttribute("aria-label", `移除文档 ${file.name}`);
      remove.addEventListener("click", function () {
        temporaryFiles.splice(index, 1);
        renderTemporaryFiles();
      });

      chip.appendChild(label);
      chip.appendChild(remove);
      temporaryFileList.appendChild(chip);
    });

    if (clearFilesButton) {
      clearFilesButton.disabled = temporaryFiles.length === 0;
    }
  }

  function getLocalToolsServiceUrl() {
    return String(config.documentExtraction.serviceUrl || config.ocr.serviceUrl || "http://127.0.0.1:18081").replace(/\/+$/, "");
  }

  async function extractTemporaryDocument(file) {
    const buffer = await file.arrayBuffer();
    const response = await fetch(`${getLocalToolsServiceUrl()}/extract`, {
      method: "POST",
      headers: getLocalToolsHeaders(true),
      body: JSON.stringify({
        fileName: file.name,
        dataBase64: arrayBufferToBase64(buffer)
      })
    });

    let payload = null;
    try {
      payload = await response.json();
    } catch (error) {
      throw new Error(`HTTP ${response.status}`);
    }
    if (!response.ok || !payload || !payload.ok) {
      throw new Error((payload && payload.error) || `HTTP ${response.status}`);
    }

    const text = String(payload.text || "");
    return {
      name: file.name,
      size: file.size,
      extension: String(payload.extension || getFileExtension(file.name)),
      text,
      extractor: String(payload.extractor || "document"),
      encoding: String(payload.encoding || ""),
      originalLength: Number(payload.originalLength || text.length),
      truncated: Boolean(payload.truncated),
      unitCount: Number(payload.unitCount || 0),
      usedOcrFallback: Boolean(payload.usedOcrFallback),
      chunks: splitTemporaryDocumentText(text)
    };
  }

  async function addTemporaryFiles(files) {
    if (!config.temporaryFiles.enabled || !files || files.length === 0) {
      return;
    }

    const allowed = new Set((config.temporaryFiles.allowedExtensions || []).map(function (item) {
      return String(item).toLowerCase();
    }));
    const structuredExtensions = new Set([".pdf", ".docx", ".pptx", ".xlsx"]);
    if (config.documentExtraction.enabled && !documentServiceReady) {
      await checkOcrService();
    }
    let added = 0;

    for (const file of Array.from(files)) {
      if (temporaryFiles.length >= config.temporaryFiles.maxFiles) {
        setStatus("\u4e34\u65f6\u6587\u4ef6\u6570\u91cf\u5df2\u8fbe\u5230\u4e0a\u9650", true);
        break;
      }

      const extension = getFileExtension(file.name);
      if (!allowed.has(extension)) {
        setStatus(`\u6682\u4e0d\u652f\u6301\u4e34\u65f6\u8bfb\u53d6\uff1a${file.name}`, true);
        continue;
      }

      const maxBytes = Math.min(
        Number(config.temporaryFiles.maxBytes || 15728640),
        Number(config.documentExtraction.maxUploadBytes || 15728640)
      );
      if (file.size > maxBytes) {
        setStatus(`\u6587\u4ef6\u8fc7\u5927\uff1a${file.name}`, true);
        continue;
      }

      try {
        setDocumentStatus(`\u6b63\u5728\u8bfb\u53d6\uff1a${file.name}`, false);
        let item;
        if (documentServiceReady) {
          item = await extractTemporaryDocument(file);
        } else if (!structuredExtensions.has(extension)) {
          const text = String(await file.text() || "");
          item = {
            name: file.name,
            size: file.size,
            extension,
            text,
            extractor: "browser-text",
            encoding: "UTF-8",
            originalLength: text.length,
            truncated: false,
            unitCount: 0,
            usedOcrFallback: false,
            chunks: splitTemporaryDocumentText(text)
          };
        } else {
          throw new Error("本地文档服务尚未就绪，请通过 Ofnet 启动器停止后再启动。");
        }

        if (!item.text.trim()) {
          throw new Error("\u6ca1\u6709\u63d0\u53d6\u5230\u53ef\u8bfb\u6587\u5b57");
        }
        temporaryFiles.push(item);
        added++;
        renderTemporaryFiles();
      } catch (error) {
        setDocumentStatus(`\u8bfb\u53d6\u5931\u8d25\uff1a${file.name} \u00b7 ${error.message}`, true);
        console.error(error);
      }
    }

    if (fileInput) {
      fileInput.value = "";
    }
    renderTemporaryFiles();
    if (added > 0) {
      setStatus(`\u5df2\u52a0\u5165 ${added} \u4e2a\u4e34\u65f6\u6587\u6863`, false);
      setDocumentStatus(`\u5df2\u8bfb\u53d6 ${added} \u4e2a\u6587\u6863\uff0c\u4ec5\u5728\u672c\u6b21\u5bf9\u8bdd\u4f7f\u7528`, false);
    }
  }

  function getOcrServiceUrl() {
    return getLocalToolsServiceUrl();
  }

  function updateOcrControls(isBusy) {
    const busy = Boolean(isBusy || abortController);
    const enabled = Boolean(config.ocr.enabled && config.ocr.serviceEnabled);
    const active = enabled && ocrModeToggle && ocrModeToggle.checked;

    if (ocrModeToggle) {
      ocrModeToggle.disabled = !enabled || busy;
    }
    if (ocrImageInput) {
      ocrImageInput.disabled = busy || !active || !ocrServiceReady;
      attachOcrButton.disabled = ocrImageInput.disabled;
    }
    if (clearOcrButton) {
      clearOcrButton.disabled = busy || ocrItems.length === 0;
    }
  }

  function renderOcrFiles() {
    if (!ocrImageList) {
      return;
    }

    ocrImageList.innerHTML = "";
    ocrItems.forEach(function (file, index) {
      const chip = document.createElement("div");
      chip.className = "file-chip";

      const label = document.createElement("span");
      label.textContent = `${file.name} (${formatBytes(file.size)})`;

      const remove = document.createElement("button");
      remove.type = "button";
      remove.textContent = "×";
      remove.setAttribute("aria-label", `移除 OCR 文件 ${file.name}`);
      remove.addEventListener("click", function () {
        ocrItems.splice(index, 1);
        renderOcrFiles();
      });

      chip.appendChild(label);
      chip.appendChild(remove);
      ocrImageList.appendChild(chip);
    });

    updateOcrControls(false);
  }

  async function checkOcrService() {
    const documentEnabled = Boolean(config.documentExtraction.enabled);
    const ocrEnabled = Boolean(config.ocr.enabled && config.ocr.serviceEnabled);
    if (!documentEnabled && !ocrEnabled) {
      documentServiceReady = false;
      ocrServiceReady = false;
      setDocumentStatus("\u6587\u6863\u8bfb\u53d6\u5df2\u5173\u95ed", true);
      setOcrStatus("OCR \u5df2\u5173\u95ed", true);
      updateOcrControls(false);
      return false;
    }

    try {
      const response = await fetch(`${getOcrServiceUrl()}/health`, {
        cache: "no-store",
        headers: getLocalToolsHeaders(false)
      });
      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`);
      }

      const payload = await response.json();
      documentServiceReady = Boolean(payload && payload.ready && payload.documentReady && documentEnabled);
      ocrServiceReady = Boolean(payload && payload.ready && payload.ocrReady && ocrEnabled);
      if (documentServiceReady) {
        setDocumentStatus("", false);
      } else {
        setDocumentStatus("\u7ed3\u6784\u5316\u6587\u6863\u670d\u52a1\u672a\u5c31\u7eea\uff0c\u4ec5\u53ef\u8bfb\u7eaf\u6587\u672c", true);
      }
      if (ocrServiceReady) {
        setOcrStatus("OCR \u5df2\u5c31\u7eea", false);
      } else {
        setOcrStatus("OCR \u5de5\u5177\u672a\u5c31\u7eea", true);
      }
      updateOcrControls(false);
      return documentServiceReady || ocrServiceReady;
    } catch (error) {
      documentServiceReady = false;
      ocrServiceReady = false;
      setDocumentStatus("\u672c\u5730\u6587\u6863\u670d\u52a1\u672a\u542f\u52a8\uff0c\u4ec5\u53ef\u8bfb\u7eaf\u6587\u672c", true);
      setOcrStatus("OCR \u670d\u52a1\u672a\u542f\u52a8", true);
      updateOcrControls(false);
      return false;
    }
  }

  function arrayBufferToBase64(buffer) {
    const bytes = new Uint8Array(buffer);
    const chunks = [];
    const chunkSize = 32768;

    for (let i = 0; i < bytes.length; i += chunkSize) {
      chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize)));
    }

    return btoa(chunks.join(""));
  }

  async function recognizeOcrFile(file) {
    const buffer = await file.arrayBuffer();
    const response = await fetch(`${getOcrServiceUrl()}/ocr`, {
      method: "POST",
      headers: getLocalToolsHeaders(true),
      body: JSON.stringify({
        fileName: file.name,
        language: config.ocr.language,
        dataBase64: arrayBufferToBase64(buffer)
      })
    });

    let payload = null;
    try {
      payload = await response.json();
    } catch (error) {
      throw new Error(`HTTP ${response.status}`);
    }

    if (!response.ok || !payload || !payload.ok) {
      throw new Error((payload && payload.error) || `HTTP ${response.status}`);
    }

    return {
      name: file.name,
      size: file.size,
      text: String(payload.text || "")
    };
  }

  async function addOcrFiles(files) {
    if (!files || files.length === 0) {
      return;
    }

    if (!ocrModeToggle || !ocrModeToggle.checked) {
      setOcrStatus("OCR \u672a\u542f\u7528", true);
      return;
    }

    if (!ocrServiceReady) {
      await checkOcrService();
    }
    if (!ocrServiceReady) {
      return;
    }

    const allowed = new Set((config.ocr.allowedExtensions || []).map(function (item) {
      return String(item).toLowerCase();
    }));
    let added = 0;

    for (const file of Array.from(files)) {
      const extension = getFileExtension(file.name);
      if (!allowed.has(extension)) {
        setOcrStatus(`OCR \u4e0d\u652f\u6301\uff1a${file.name}`, true);
        continue;
      }

      if (file.size > Number(config.ocr.maxUploadBytes || 5242880)) {
        setOcrStatus(`OCR \u6587\u4ef6\u8fc7\u5927\uff1a${file.name}`, true);
        continue;
      }

      try {
        setOcrStatus(`OCR \u8bc6\u522b\u4e2d\uff1a${file.name}`, false);
        const item = await recognizeOcrFile(file);
        ocrItems.push(item);
        added++;
        renderOcrFiles();
      } catch (error) {
        setOcrStatus(`OCR \u5931\u8d25\uff1a${error.message}`, true);
        console.error(error);
      }
    }

    if (ocrImageInput) {
      ocrImageInput.value = "";
    }
    if (added > 0) {
      setOcrStatus(`\u5df2\u8bc6\u522b ${added} \u4e2a OCR \u6587\u4ef6`, false);
    }
  }

  function initAttachmentDropZone() {
    if (!chatForm) {
      return;
    }
    let dragDepth = 0;

    function hasFileDrag(event) {
      return event.dataTransfer && Array.from(event.dataTransfer.types || []).indexOf("Files") >= 0;
    }

    function setDragging(active) {
      chatForm.classList.toggle("is-dragging", active);
      if (dropHint) {
        dropHint.setAttribute("aria-hidden", active ? "false" : "true");
      }
    }

    chatForm.addEventListener("dragenter", function (event) {
      if (!hasFileDrag(event)) {
        return;
      }
      event.preventDefault();
      dragDepth++;
      setDragging(true);
    });
    chatForm.addEventListener("dragover", function (event) {
      if (hasFileDrag(event)) {
        event.preventDefault();
        event.dataTransfer.dropEffect = "copy";
      }
    });
    chatForm.addEventListener("dragleave", function (event) {
      if (!hasFileDrag(event)) {
        return;
      }
      dragDepth = Math.max(0, dragDepth - 1);
      if (dragDepth === 0) {
        setDragging(false);
      }
    });
    chatForm.addEventListener("drop", function (event) {
      if (!hasFileDrag(event)) {
        return;
      }
      event.preventDefault();
      dragDepth = 0;
      setDragging(false);
      const files = Array.from(event.dataTransfer.files || []);
      const imageExtensions = new Set([".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff"]);
      const imageFiles = files.filter(function (file) { return imageExtensions.has(getFileExtension(file.name)); });
      const documentFiles = files.filter(function (file) { return !imageExtensions.has(getFileExtension(file.name)); });

      if (documentFiles.length > 0) {
        addTemporaryFiles(documentFiles).catch(function (error) {
          setDocumentStatus(`\u6587\u6863\u8bfb\u53d6\u5931\u8d25\uff1a${error.message}`, true);
        });
      }
      if (imageFiles.length > 0) {
        if (ocrModeToggle && ocrModeToggle.checked) {
          addOcrFiles(imageFiles).catch(function (error) {
            setOcrStatus(`OCR \u5931\u8d25\uff1a${error.message}`, true);
          });
        } else {
          setOcrStatus("\u8bfb\u53d6\u56fe\u7247\u524d\u8bf7\u5148\u5f00\u542f OCR", true);
        }
      }
    });
  }

  function uniqueSorted(values) {
    return Array.from(new Set(values)).sort();
  }

  function tokenizeKnowledgeText(text) {
    const tokens = [];
    const value = String(text || "");
    const lower = value.toLowerCase();
    const asciiMatches = lower.match(/[a-z0-9][a-z0-9._-]{1,}/g) || [];
    tokens.push.apply(tokens, asciiMatches);

    const chineseMatches = value.match(/[\u4e00-\u9fff]+/g) || [];
    chineseMatches.forEach(function (segment) {
      const chars = Array.from(segment);
      if (chars.length === 1) {
        tokens.push(chars[0]);
        return;
      }

      if (chars.length <= 8) {
        tokens.push(segment);
      }

      [2, 3].forEach(function (size) {
        if (chars.length < size) {
          return;
        }
        for (let i = 0; i <= chars.length - size; i++) {
          tokens.push(chars.slice(i, i + size).join(""));
        }
      });
    });

    return uniqueSorted(tokens);
  }

  async function loadKnowledgeIndex() {
    const revision = ++knowledgeIndexRevision;
    if (!config.knowledgeEnabled) {
      setKnowledgeStatus("知识库已关闭", true);
      return false;
    }

    try {
      const response = await fetch(`./knowledge/index.json?v=${Date.now()}-${revision}`, {
        cache: "no-store",
        headers: getLocalApiHeaders(false)
      });
      if (!response.ok && response.status !== 404) {
        throw new Error(`HTTP ${response.status}`);
      }
      const index = response.status === 404 ? { documents: [], chunks: [], errors: [] } : await response.json();
      if (!index || !Array.isArray(index.chunks)) {
        throw new Error("知识库索引格式不正确");
      }
      if (revision !== knowledgeIndexRevision) {
        return false;
      }
      knowledgeIndex = index;
      if (index.chunks.length === 0) {
        const errorCount = Array.isArray(index.errors) ? index.errors.length : 0;
        setKnowledgeStatus(errorCount > 0 ? `${errorCount} 个文件读取失败` : "暂无可检索内容", errorCount > 0);
      } else {
        refreshKnowledgeStatus();
      }
      return true;
    } catch (error) {
      if (revision === knowledgeIndexRevision) {
        knowledgeIndex = null;
        setKnowledgeStatus("知识库索引读取失败。请点刷新重试。", true);
      }
      return false;
    }
  }

  function setKnowledgeActionStatus(text, warning) {
    knowledgeActionStatus.textContent = text;
    knowledgeActionStatus.classList.toggle("is-warning", Boolean(warning));
  }

  function setKnowledgeLibraryBusy(busy) {
    knowledgeLibraryBusy = busy;
    const uploadDisabled = busy || !knowledgeLibraryReady;
    knowledgeFileInput.disabled = uploadDisabled;
    knowledgeUploadButton.disabled = uploadDisabled;
    refreshKnowledgeButton.disabled = busy || !config.knowledgeEnabled;
    knowledgeDocuments.setAttribute("aria-busy", String(busy));
    knowledgeDocuments.querySelectorAll(".remove-file").forEach(function (button) {
      button.disabled = uploadDisabled;
    });
  }

  function renderKnowledgeLibrary(payload, localErrors = []) {
    const documents = Array.isArray(payload.documents) ? payload.documents : [];
    document.getElementById("knowledgeCount").textContent = String(documents.length);
    document.getElementById("knowledgeEmpty").hidden = documents.length !== 0;
    knowledgeDocuments.replaceChildren();
    documents.forEach(function (source) {
      const row = document.createElement("li");
      const name = document.createElement("span");
      const label = String(source.path || source.title || "本地文档");
      name.className = "file-name";
      name.textContent = label.replace(/.*[\\/]/, "");
      name.title = label;
      row.appendChild(name);
      const type = String(source.type || getFileExtension(label)).replace(/^\./, "").toUpperCase();
      if (type) {
        const tag = document.createElement("span");
        tag.className = "file-type";
        tag.textContent = type;
        row.appendChild(tag);
      }
      if (source.path && knowledgeLibraryReady) {
        const remove = document.createElement("button");
        remove.className = "small-button remove-file";
        remove.type = "button";
        remove.textContent = "移除";
        remove.setAttribute("aria-label", `从知识库移除 ${label}`);
        remove.disabled = knowledgeLibraryBusy;
        remove.addEventListener("click", function () { removeKnowledgeDocument(source.path); });
        row.appendChild(remove);
      }
      knowledgeDocuments.appendChild(row);
    });

    knowledgeErrors.replaceChildren();
    const indexErrors = (Array.isArray(payload.errors) ? payload.errors : []).map(function (error) {
      return `${error.path || "文件"} · ${error.message || "读取失败"}`;
    });
    const errors = [...new Set(indexErrors.concat(localErrors))];
    errors.forEach(function (error) {
      const row = document.createElement("li");
      row.textContent = error;
      knowledgeErrors.appendChild(row);
    });
    knowledgeErrors.hidden = errors.length === 0;

    if (Number(payload.maxUploadBytes) > 0) {
      knowledgeUploadLimit = Number(payload.maxUploadBytes);
      document.getElementById("knowledgeUploadHint").textContent =
        `PDF、Word、PPT、Excel 和文本 · 每个文件最多 ${formatBytes(knowledgeUploadLimit).replace(" ", "\u00a0")}`;
    }
    if (Array.isArray(payload.allowedExtensions) && payload.allowedExtensions.length) {
      knowledgeFileInput.accept = payload.allowedExtensions.join(",");
    }
  }

  async function requestLocalToolsJson(path, method, body) {
    const response = await fetch(`${getLocalToolsServiceUrl()}${path}`, {
      method,
      cache: "no-store",
      headers: getLocalToolsHeaders(body !== undefined),
      body: body === undefined ? undefined : JSON.stringify(body)
    });
    const payload = await response.json().catch(function () { return null; });
    if (!response.ok || !payload || !payload.ok) {
      throw new Error((payload && payload.error) || `HTTP ${response.status}`);
    }
    return payload;
  }

  function requestKnowledgeLibrary(method, body) {
    return requestLocalToolsJson("/knowledge", method, body);
  }

  async function refreshKnowledgeLibrary() {
    if (knowledgeLibraryBusy) {
      return;
    }
    knowledgeLibraryStarted = true;
    setKnowledgeLibraryBusy(true);
    if (!config.knowledgeEnabled) {
      setKnowledgeActionStatus("知识库已关闭。", true);
      setKnowledgeLibraryBusy(false);
      return;
    }
    setKnowledgeActionStatus("正在读取知识库…");
    try {
      if (!config.documentExtraction.enabled || !config.apiKey) {
        throw new Error("需要开启受保护的本地文档服务");
      }
      const payload = await requestKnowledgeLibrary("GET");
      knowledgeLibraryReady = true;
      renderKnowledgeLibrary(payload);
      setKnowledgeActionStatus("");
      await loadKnowledgeIndex();
    } catch (error) {
      knowledgeLibraryReady = false;
      await loadKnowledgeIndex();
      renderKnowledgeLibrary(knowledgeIndex || {});
      setKnowledgeActionStatus("当前无法管理资料。请确认应用仍在运行，再点刷新。", true);
    } finally {
      setKnowledgeLibraryBusy(false);
    }
  }

  async function addKnowledgeDocuments(files) {
    if (!knowledgeLibraryReady || knowledgeLibraryBusy || files.length === 0) {
      return;
    }
    setKnowledgeLibraryBusy(true);
    const errors = [];
    let added = 0;
    let duplicates = 0;
    let latestPayload = null;
    const allowed = new Set(knowledgeFileInput.accept.toLowerCase().split(","));
    try {
      for (const [index, file] of Array.from(files).entries()) {
        setKnowledgeActionStatus(`正在导入 ${index + 1}/${files.length} · ${file.name}`);
        try {
          if (!allowed.has(getFileExtension(file.name))) {
            throw new Error("暂不支持此格式");
          }
          if (file.size === 0 || file.size > knowledgeUploadLimit) {
            throw new Error(file.size ? `超过 ${formatBytes(knowledgeUploadLimit)} 上限` : "文件为空");
          }
          latestPayload = await requestKnowledgeLibrary("POST", {
            fileName: file.name,
            dataBase64: arrayBufferToBase64(await file.arrayBuffer())
          });
          if (latestPayload.duplicate) {
            duplicates++;
          } else {
            added++;
          }
        } catch (error) {
          errors.push(`${file.name} · ${error.message}`);
        }
      }
      const updated = latestPayload ? await loadKnowledgeIndex() : true;
      renderKnowledgeLibrary(latestPayload || knowledgeIndex || {}, errors);
      const result = [added ? `已导入 ${added} 个文件` : "",
        duplicates ? `${duplicates} 个文件已存在` : "",
        errors.length ? `${errors.length} 个文件导入失败` : ""].filter(Boolean).join(" · ");
      setKnowledgeActionStatus(updated ? result : `${result}。检索索引尚未读到，请点刷新。`, errors.length > 0 || !updated);
    } finally {
      setKnowledgeLibraryBusy(false);
    }
  }

  async function removeKnowledgeDocument(path) {
    if (!knowledgeLibraryReady || knowledgeLibraryBusy ||
        !window.confirm(`从知识库中移除「${path}」？此操作会删除应用文件夹里的这一份。`)) {
      return;
    }
    setKnowledgeLibraryBusy(true);
    let removed = false;
    try {
      const payload = await requestKnowledgeLibrary("DELETE", { path });
      removed = true;
      renderKnowledgeLibrary(payload);
      const updated = await loadKnowledgeIndex();
      setKnowledgeActionStatus(updated ? "已移除文件。" : "文件已移除。请刷新检索索引。", !updated);
    } catch (error) {
      setKnowledgeActionStatus(`移除失败 · ${error.message}`, true);
    } finally {
      setKnowledgeLibraryBusy(false);
      if (removed && !knowledgePanel.hidden && !workspacePanel.hidden) {
        refreshKnowledgeButton.focus();
      }
    }
  }

  function initWorkbench() {
    const shell = document.querySelector(".app-shell");
    const chat = document.querySelector(".chat-workspace");
    const scrim = document.getElementById("workspaceScrim");
    const compact = window.matchMedia("(max-width: 870px)");
    let activePanel = "";
    function updatePanel(panel, focus) {
      const previous = activePanel;
      activePanel = panel;
      workspacePanel.hidden = !panel;
      knowledgePanel.hidden = panel !== "knowledge";
      settingsPanel.hidden = panel !== "settings";
      shell.classList.toggle("has-panel", Boolean(panel));
      chat.inert = compact.matches && Boolean(panel);
      scrim.hidden = !compact.matches || !panel;
      knowledgeButton.setAttribute("aria-expanded", String(panel === "knowledge"));
      settingsButton.setAttribute("aria-expanded", String(panel === "settings"));
      if (panel === "knowledge" && !knowledgeLibraryStarted) {
        refreshKnowledgeLibrary();
      }
      if (focus) {
        const target = panel ? document.getElementById(`${panel}Title`) : previous === "knowledge" ? knowledgeButton : settingsButton;
        target.focus();
      }
    }
    knowledgeButton.addEventListener("click", function () { updatePanel(activePanel === "knowledge" ? "" : "knowledge", true); });
    settingsButton.addEventListener("click", function () { updatePanel(activePanel === "settings" ? "" : "settings", true); });
    scrim.addEventListener("click", function () { updatePanel("", true); });
    workspacePanel.querySelectorAll("[data-close-panel]").forEach(function (button) {
      button.addEventListener("click", function () { updatePanel("", true); });
    });
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape" && !event.isComposing && activePanel &&
          (compact.matches || workspacePanel.contains(document.activeElement))) {
        updatePanel("", true);
      }
    });
    compact.addEventListener("change", function () { updatePanel(activePanel, false); });
    updatePanel("", false);

    knowledgeUploadButton.addEventListener("click", function () { knowledgeFileInput.click(); });
    refreshKnowledgeButton.addEventListener("click", refreshKnowledgeLibrary);
    knowledgeFileInput.addEventListener("change", function () {
      const files = Array.from(knowledgeFileInput.files);
      knowledgeFileInput.value = "";
      addKnowledgeDocuments(files);
    });
    knowledgeDropZone.addEventListener("dragover", function (event) {
      if (Array.from(event.dataTransfer.types).includes("Files")) {
        event.preventDefault();
        event.dataTransfer.dropEffect = knowledgeUploadButton.disabled ? "none" : "copy";
        knowledgeDropZone.classList.toggle("is-dragging", !knowledgeUploadButton.disabled);
      }
    });
    knowledgeDropZone.addEventListener("dragleave", function () { knowledgeDropZone.classList.remove("is-dragging"); });
    knowledgeDropZone.addEventListener("drop", function (event) {
      event.preventDefault();
      knowledgeDropZone.classList.remove("is-dragging");
      addKnowledgeDocuments(Array.from(event.dataTransfer.files));
    });
    messageList.addEventListener("click", function (event) {
      const suggestion = event.target.closest("[data-prompt]");
      if (suggestion && !abortController) {
        promptInput.value = suggestion.dataset.prompt;
        promptInput.focus();
        promptInput.setSelectionRange(promptInput.value.length, promptInput.value.length);
      }
    });
  }

  function searchKnowledge(question) {
    if (!knowledgeIndex || !Array.isArray(knowledgeIndex.chunks)) {
      return [];
    }

    const queryTokens = tokenizeKnowledgeText(question);
    if (queryTokens.length === 0) {
      return [];
    }

    const chunks = knowledgeIndex.chunks;
    const queryLower = String(question || "").toLowerCase();
    const invertedIndex = knowledgeIndex.invertedIndex;
    let scored;

    if (invertedIndex && typeof invertedIndex === "object") {
      const scores = new Map();
      queryTokens.forEach(function (token) {
        if (!Object.prototype.hasOwnProperty.call(invertedIndex, token)) {
          return;
        }

        const postings = Array.isArray(invertedIndex[token]) ? invertedIndex[token] : [];
        const idf = Math.log(1 + (chunks.length + 1) / (postings.length + 1));
        const tokenLength = Array.from(token).length;
        const weight = Math.max(1, Math.min(tokenLength, 6)) * (1 + idf);
        postings.forEach(function (chunkIndex) {
          const index = Number(chunkIndex);
          if (Number.isInteger(index) && index >= 0 && index < chunks.length) {
            scores.set(index, (scores.get(index) || 0) + weight);
          }
        });
      });

      scored = Array.from(scores.entries()).map(function (entry) {
        return Object.assign({}, chunks[entry[0]], { score: entry[1] });
      });
    } else {
      scored = chunks.map(function (chunk) {
        const chunkTokens = new Set(chunk.tokens || tokenizeKnowledgeText(`${chunk.source} ${chunk.text}`));
        let score = 0;
        queryTokens.forEach(function (token) {
          if (chunkTokens.has(token)) {
            score += Math.max(1, Math.min(Array.from(token).length, 6));
          }
        });
        return Object.assign({}, chunk, { score });
      });
    }

    scored.forEach(function (item) {
      const textLower = String(item.text || "").toLowerCase();
      const sourceLower = `${item.source || ""} ${item.path || ""}`.toLowerCase();
      queryTokens.forEach(function (token) {
        if (Array.from(token).length >= 2 && textLower.indexOf(token.toLowerCase()) >= 0) {
          item.score += 1.5;
        }
        if (Array.from(token).length >= 2 && sourceLower.indexOf(token.toLowerCase()) >= 0) {
          item.score += 2.5;
        }
      });
      if (queryLower.length >= 4 && textLower.indexOf(queryLower) >= 0) {
        item.score += 10;
      }
      if (queryLower.length >= 2 && sourceLower.indexOf(queryLower) >= 0) {
        item.score += 12;
      }
    });

    const minScore = Math.max(1, Number(config.knowledgeMinScore || 1));
    const maximumHits = Math.max(1, Number(config.knowledgeMaxChunks || 1));
    const documentCount = Array.isArray(knowledgeIndex.documents) ? knowledgeIndex.documents.length : 1;
    const perSourceLimit = documentCount > 1 ? Math.max(1, Math.ceil(maximumHits / 2)) : maximumHits;
    const perSourceCounts = new Map();
    const selected = [];

    const candidates = scored
      .filter(function (item) {
        return item.score >= minScore;
      })
      .sort(function (a, b) {
        return b.score - a.score;
      });

    function trySelectKnowledgeItem(item, allowAdjacent) {
        if (selected.length >= maximumHits) {
          return;
        }
        const sourceKey = item.path || item.source || "";
        const count = perSourceCounts.get(sourceKey) || 0;
        if (count >= perSourceLimit) {
          return;
        }
        const adjacent = selected.some(function (chosen) {
          const chosenSource = chosen.path || chosen.source || "";
          return chosenSource === sourceKey && Math.abs(Number(chosen.chunkIndex || 0) - Number(item.chunkIndex || 0)) <= 1;
        });
        if (adjacent && !allowAdjacent) {
          return;
        }
        selected.push(item);
        perSourceCounts.set(sourceKey, count + 1);
    }

    candidates.forEach(function (item) {
      trySelectKnowledgeItem(item, false);
    });
    if (selected.length < maximumHits) {
      candidates.forEach(function (item) {
        if (selected.indexOf(item) < 0) {
          trySelectKnowledgeItem(item, true);
        }
      });
    }

    return selected;
  }

  function getKnowledgeSearchQuery(question) {
    const value = String(question || "").trim();
    if (!value) {
      return "";
    }

    if (/^(?:\u4f60\u597d|\u60a8\u597d|\u8c22\u8c22|\u518d\u89c1)[!\uff01.\u3002?\uff1f\s]*$/.test(value)) {
      return "";
    }

    const withoutNoExplanation = value.replace(
      /^(?:\u4e0d\u8981\u89e3\u91ca|\u65e0\u9700\u89e3\u91ca|\u4e0d\u7528\u89e3\u91ca)[,\uff0c;\uff1b\s]*/,
      ""
    );
    const controlledOutput = withoutNoExplanation.match(
      /^(?:(?:\u8bf7|\u9ebb\u70e6|\u5e2e\u6211)\s*)?(?:\u53ea|\u4ec5|\u76f4\u63a5)\s*(?:\u56de\u7b54|\u56de\u590d|\u8f93\u51fa|\u8bf4|\u5199)(?:[^:\uff1a]{0,18})[:\uff1a]\s*(.+)$/
    );
    if (!controlledOutput) {
      return value;
    }

    const subject = String(controlledOutput[1] || "").trim();
    const looksLikeQuestion = subject.length > 20 ||
      /[?\uff1f]|\u4ec0\u4e48|\u5982\u4f55|\u600e\u4e48|\u4e3a\u4f55|\u4e3a\u4ec0\u4e48|\u662f\u5426|\u80fd\u5426|\u54ea|\u8c01|\u4ecb\u7ecd|\u89e3\u91ca|\u8bf4\u660e/.test(subject);
    return looksLikeQuestion ? subject : "";
  }

  function getContextSize() {
    const value = Number(config.ctxSize || 2048);
    if (!Number.isFinite(value)) {
      return 2048;
    }

    return Math.max(1, Math.floor(value / config.parallel));
  }

  function estimateTokensFromText(text) {
    const value = String(text || "");
    if (!value) {
      return 0;
    }

    const cjk = value.match(/[\u3400-\u9fff]/g) || [];
    const withoutCjk = value.replace(/[\u3400-\u9fff]/g, "");
    return Math.ceil(cjk.length * 1.15 + withoutCjk.length / 3.2 + 8);
  }

  function estimateMessagesTokens(items) {
    return items.reduce(function (total, item) {
      return total + estimateTokensFromText(item.content || "") + 6;
    }, 0);
  }

  function getPromptTokenBudget() {
    const ctx = getContextSize();
    const reserve = Math.max(128, Number(config.promptReserveTokens || 384));
    const responseRoom = Math.max(192, Math.min(768, Math.floor(ctx * 0.25)));
    return Math.max(256, ctx - reserve - responseRoom);
  }

  function trimToTokenBudget(text, tokenBudget) {
    const value = String(text || "");
    const budget = Math.max(32, Math.floor(Number(tokenBudget) || 32));
    if (estimateTokensFromText(value) <= budget) {
      return value;
    }

    let length = Math.max(80, Math.floor(value.length * budget / Math.max(1, estimateTokensFromText(value))));
    let trimmed = value.slice(0, length).trimEnd();
    const suffix = "\n[\u5185\u5bb9\u8fc7\u957f\uff0c\u5df2\u6309\u4e0a\u4e0b\u6587\u7a97\u53e3\u81ea\u52a8\u622a\u65ad]";

    while (length > 40 && estimateTokensFromText(trimmed + suffix) > budget) {
      length = Math.floor(length * 0.82);
      trimmed = value.slice(0, length).trimEnd();
    }

    return trimmed + suffix;
  }

  function pushBudgetedBlock(blocks, title, text, state) {
    if (state.remainingTokens <= 40) {
      return;
    }

    const prefix = `${title}\n`;
    const prefixTokens = estimateTokensFromText(prefix);
    const contentBudget = state.remainingTokens - prefixTokens;
    if (contentBudget <= 24) {
      return;
    }

    const trimmed = trimToTokenBudget(text, contentBudget);
    const block = prefix + trimmed;
    const used = estimateTokensFromText(block);
    if (used > state.remainingTokens + 8) {
      return;
    }

    blocks.push(block);
    state.remainingTokens -= used;
  }

  function buildKnowledgeBlocks(hits, tokenBudget) {
    if (!hits || hits.length === 0 || tokenBudget <= 40) {
      return [];
    }

    const blocks = [];
    const state = { remainingTokens: tokenBudget };
    let usedChars = 0;

    hits.forEach(function (hit, index) {
      const remainingChars = getKnowledgeMaxChars() - usedChars;
      if (remainingChars <= 0 || state.remainingTokens <= 40) {
        return;
      }

      const text = String(hit.text || "").slice(0, remainingChars);
      usedChars += text.length;
      const reference = [hit.path, formatKnowledgeLocation(hit.location)].filter(Boolean).join(" · ");
      pushBudgetedBlock(blocks, `[K${index + 1}] ${hit.source} (${reference})`, text, state);
    });

    return blocks;
  }

  function selectTemporaryDocumentChunks(question) {
    const maxChunks = Math.max(1, Number(config.documentExtraction.maxChunks || 6));
    const query = String(question || "").trim();
    const queryLower = query.toLowerCase();
    const queryTokens = tokenizeKnowledgeText(query);
    const summaryIntent = /\u603b\u7ed3|\u6982\u62ec|\u6458\u8981|\u8981\u70b9|\u5927\u610f|\u5168\u6587|\u7ed3\u6784|\u68b3\u7406/.test(query);
    const fileCount = Math.max(1, temporaryFiles.length);
    const perFileLimit = Math.max(1, Math.ceil(maxChunks / fileCount));
    const candidates = [];

    temporaryFiles.forEach(function (file, fileIndex) {
      const chunks = Array.isArray(file.chunks) && file.chunks.length > 0
        ? file.chunks
        : splitTemporaryDocumentText(file.text);
      file.chunks = chunks;
      if (chunks.length === 0) {
        return;
      }

      if (summaryIntent || queryTokens.length === 0) {
        const sampleCount = Math.min(perFileLimit, chunks.length);
        const seen = new Set();
        for (let i = 0; i < sampleCount; i++) {
          const index = sampleCount === 1 ? 0 : Math.round(i * (chunks.length - 1) / (sampleCount - 1));
          if (!seen.has(index)) {
            seen.add(index);
            candidates.push({ file, fileIndex, chunk: chunks[index], score: 100 - i });
          }
        }
        return;
      }

      const sourceLower = String(file.name || "").toLowerCase();
      chunks.forEach(function (chunk) {
        const tokenSet = new Set(chunk.tokens || tokenizeKnowledgeText(chunk.text));
        const textLower = String(chunk.text || "").toLowerCase();
        let score = 0;
        queryTokens.forEach(function (token) {
          const length = Array.from(token).length;
          if (tokenSet.has(token)) {
            score += Math.max(1, Math.min(length, 6));
          }
          if (length >= 2 && textLower.indexOf(token.toLowerCase()) >= 0) {
            score += 1.5;
          }
          if (length >= 2 && sourceLower.indexOf(token.toLowerCase()) >= 0) {
            score += 2;
          }
        });
        if (queryLower.length >= 4 && textLower.indexOf(queryLower) >= 0) {
          score += 12;
        }
        if (queryLower.length >= 2 && sourceLower.indexOf(queryLower) >= 0) {
          score += 10;
        }
        if (score > 0) {
          candidates.push({ file, fileIndex, chunk, score });
        }
      });

      if (!candidates.some(function (item) { return item.fileIndex === fileIndex; })) {
        candidates.push({ file, fileIndex, chunk: chunks[0], score: 0.1 });
      }
    });

    candidates.sort(function (a, b) {
      return b.score - a.score;
    });
    const selected = [];
    const perFileCounts = new Map();

    function trySelect(candidate, allowAdjacent) {
      if (selected.length >= maxChunks) {
        return;
      }
      const count = perFileCounts.get(candidate.fileIndex) || 0;
      if (count >= perFileLimit) {
        return;
      }
      const adjacent = selected.some(function (item) {
        return item.fileIndex === candidate.fileIndex && Math.abs(item.chunk.index - candidate.chunk.index) <= 1;
      });
      if (adjacent && !allowAdjacent) {
        return;
      }
      selected.push(candidate);
      perFileCounts.set(candidate.fileIndex, count + 1);
    }

    candidates.forEach(function (candidate) {
      trySelect(candidate, false);
    });
    if (selected.length < maxChunks) {
      candidates.forEach(function (candidate) {
        if (selected.indexOf(candidate) < 0) {
          trySelect(candidate, true);
        }
      });
    }
    return selected;
  }

  function buildTemporaryMaterialBlocks(tokenBudget, question) {
    if ((temporaryFiles.length === 0 && ocrItems.length === 0) || tokenBudget <= 40) {
      return [];
    }

    const blocks = [];
    const state = { remainingTokens: tokenBudget };
    const maxChars = Number(config.temporaryFiles.maxChars || 5000) + Number(config.ocr.maxChars || 5000);
    let usedChars = 0;

    selectTemporaryDocumentChunks(question).forEach(function (selection) {
      const remainingChars = maxChars - usedChars;
      if (remainingChars <= 0 || state.remainingTokens <= 40) {
        return;
      }

      const file = selection.file;
      const text = String(selection.chunk.text || "").slice(0, remainingChars);
      usedChars += text.length;
      const chunkLabel = `\u76f8\u5173\u7247\u6bb5 ${selection.chunk.index + 1}/${file.chunks.length}`;
      pushBudgetedBlock(blocks, `[F${selection.fileIndex + 1}] ${file.name} (${chunkLabel})`, text, state);
    });

    ocrItems.forEach(function (file, index) {
      const remainingChars = maxChars - usedChars;
      if (remainingChars <= 0 || state.remainingTokens <= 40) {
        return;
      }

      const text = String(file.text || "").slice(0, remainingChars);
      usedChars += text.length;
      pushBudgetedBlock(blocks, `[O${index + 1}] ${file.name}`, text, state);
    });

    return blocks;
  }

  function buildAugmentedUserPrompt(question, hits) {
    const promptBudget = getPromptTokenBudget();
    const baseQuestion = String(question || "");
    const questionBudget = Math.max(96, Math.floor(promptBudget * 0.35));
    const safeQuestion = trimToTokenBudget(baseQuestion, questionBudget);
    const materialBudget = Math.max(0, promptBudget - estimateTokensFromText(safeQuestion) - 180);
    const hasTemporaryMaterials = temporaryFiles.length > 0 || ocrItems.length > 0;
    const hasKnowledgeMaterials = Array.isArray(hits) && hits.length > 0;
    const fileBudget = hasTemporaryMaterials
      ? (hasKnowledgeMaterials ? Math.floor(materialBudget * 0.55) : materialBudget)
      : 0;
    const knowledgeBudget = Math.max(0, materialBudget - fileBudget);
    const fileBlocks = buildTemporaryMaterialBlocks(fileBudget, safeQuestion);
    const knowledgeBlocks = buildKnowledgeBlocks(hits, knowledgeBudget);

    if (fileBlocks.length === 0 && knowledgeBlocks.length === 0) {
      return safeQuestion;
    }

    const sections = [];
    if (knowledgeBlocks.length > 0) {
      sections.push([
        "\u4ee5\u4e0b\u662f\u672c\u5730\u79bb\u7ebf\u77e5\u8bc6\u5e93\u68c0\u7d22\u5230\u7684\u7247\u6bb5\u3002",
        isStrictMaterialMode()
          ? "\u53ea\u80fd\u4f9d\u636e\u8fd9\u4e9b\u7247\u6bb5\u56de\u7b54\uff0c\u6bcf\u4e2a\u5173\u952e\u7ed3\u8bba\u6807\u6ce8 [K1] \u8fd9\u6837\u7684\u6765\u6e90\uff1b\u8d44\u6599\u4e0d\u8db3\u65f6\u660e\u786e\u8bf4\u660e\uff0c\u4e0d\u8981\u7528\u5916\u90e8\u5e38\u8bc6\u8865\u5168\u3002"
          : "\u8bf7\u4f18\u5148\u4f9d\u636e\u8fd9\u4e9b\u7247\u6bb5\u56de\u7b54\uff1b\u5982\u679c\u7247\u6bb5\u4e0d\u8db3\uff0c\u8bf7\u660e\u786e\u8bf4\u660e\u201c\u77e5\u8bc6\u5e93\u4e2d\u6ca1\u6709\u8db3\u591f\u4fe1\u606f\u201d\u3002",
        knowledgeBlocks.join("\n\n")
      ].join("\n"));
    }

    if (fileBlocks.length > 0) {
      sections.push([
        "\u4ee5\u4e0b\u662f\u7528\u6237\u672c\u6b21\u4e34\u65f6\u9644\u52a0\u7684\u672c\u5730\u8d44\u6599\uff0c\u53ef\u80fd\u5305\u542b\u6587\u672c\u6587\u4ef6\u548c OCR \u8bc6\u522b\u7ed3\u679c\u3002",
        isStrictMaterialMode()
          ? "\u53ea\u80fd\u4f9d\u636e\u8fd9\u4e9b\u8d44\u6599\u56de\u7b54\uff0c\u5e76\u4f7f\u7528 [F1] \u6216 [O1] \u6807\u6ce8\u6765\u6e90\uff1b\u6ca1\u6709\u76f8\u5173\u4fe1\u606f\u65f6\u660e\u786e\u8bf4\u660e\u3002"
          : "\u8bf7\u4f18\u5148\u7ed3\u5408\u8fd9\u4e9b\u8d44\u6599\u56de\u7b54\uff1b\u5982\u679c\u8d44\u6599\u4e2d\u6ca1\u6709\u76f8\u5173\u4fe1\u606f\uff0c\u8bf7\u660e\u786e\u8bf4\u660e\u3002",
        fileBlocks.join("\n\n")
      ].join("\n"));
    }

    return trimToTokenBudget([
      sections.join("\n\n"),
      "",
      "\u7528\u6237\u95ee\u9898\uff1a",
      safeQuestion
    ].join("\n"), promptBudget);
  }

  function normalizeHistoryMessageForContext(message, tokenBudget) {
    return {
      role: message.role,
      content: trimToTokenBudget(message.content || "", tokenBudget)
    };
  }

  function buildRequestMessages(userText) {
    const promptBudget = getPromptTokenBudget();
    const system = { role: "system", content: getCurrentSystemPrompt() };
    const systemTokens = estimateTokensFromText(system.content);
    const userBudget = Math.max(128, promptBudget - systemTokens - 80);
    const user = { role: "user", content: trimToTokenBudget(userText, userBudget) };
    const selected = [];
    const maxHistoryMessages = Math.max(0, config.maxHistoryMessages);
    const recent = maxHistoryMessages ? messages.slice(1).slice(-maxHistoryMessages) : [];
    const perHistoryBudget = Math.max(96, Math.floor(promptBudget * 0.22));

    for (let i = recent.length - 1; i >= 0; i--) {
      const candidate = normalizeHistoryMessageForContext(recent[i], perHistoryBudget);
      const trial = [system].concat([candidate], selected, [user]);
      if (estimateMessagesTokens(trial) <= promptBudget) {
        selected.unshift(candidate);
      }
    }

    const requestMessages = [system].concat(selected, [user]);
    const limit = Math.max(256, getContextSize() - 128);
    const used = estimateMessagesTokens(requestMessages);
    if (used <= limit) {
      return requestMessages;
    }

    const safeUserBudget = Math.max(128, limit - estimateMessagesTokens([system].concat(selected)) - 16);
    requestMessages[requestMessages.length - 1] = {
      role: "user",
      content: trimToTokenBudget(user.content, safeUserBudget)
    };
    return requestMessages;
  }

  function getRequestMaxTokens(requestMessages) {
    const ctx = getContextSize();
    const used = estimateMessagesTokens(requestMessages);
    const available = ctx - used - 64;
    if (available <= 128) {
      return 128;
    }

    return Math.max(128, Math.min(Number(config.maxTokens || 1024), available));
  }

  function getFriendlyErrorMessage(error) {
    const message = String(error && error.message ? error.message : error);
    if (/exceed_context_size|exceeds the available context size|context size/i.test(message)) {
      return "本轮内容超出上下文窗口。请缩短问题，或在设置中调大窗口并重启 Ofnet。";
    }
    return "暂时无法生成回复。请确认 Ofnet 仍在运行，再试一次。";
  }

  function isContextSizeError(text) {
    return /exceed_context_size|exceeds the available context size|context size/i.test(String(text || ""));
  }

  function buildContextRetryMessages(requestMessages) {
    const promptBudget = Math.max(256, Math.floor(getPromptTokenBudget() * 0.62));
    const system = requestMessages[0] || { role: "system", content: getCurrentSystemPrompt() };
    const user = requestMessages[requestMessages.length - 1] || { role: "user", content: "" };
    const safeSystem = {
      role: "system",
      content: trimToTokenBudget(system.content || "", Math.max(96, Math.floor(promptBudget * 0.3)))
    };
    const safeUser = {
      role: "user",
      content: trimToTokenBudget(user.content || "", Math.max(128, promptBudget - estimateTokensFromText(safeSystem.content) - 32))
    };
    return [safeSystem, safeUser];
  }

  function fetchChatCompletion(requestMessages, maxTokens, signal) {
    const headers = getLocalApiHeaders(true);

    return fetch(config.apiPath, {
      method: "POST",
      headers,
      signal,
      body: JSON.stringify({
        model: config.model,
        messages: requestMessages,
        stream: true,
        temperature: getCurrentTemperature(),
        top_p: config.topP,
        max_tokens: maxTokens
      })
    });
  }

  function parseSseChunk(chunk, onText) {
    const lines = chunk.split(/\r?\n/);

    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith("data:")) {
        continue;
      }

      const payload = trimmed.slice(5).trim();
      if (!payload || payload === "[DONE]") {
        continue;
      }

      try {
        const json = JSON.parse(payload);
        const choice = json.choices && json.choices[0];
        const text =
          (choice && choice.delta && choice.delta.content) ||
          (choice && choice.message && choice.message.content) ||
          (choice && choice.text) ||
          "";

        if (text) {
          onText(text);
        }
      } catch (error) {
        console.warn("Could not parse stream payload", error, payload);
      }
    }
  }

  async function readStreamingResponse(response, bubble) {
    if ((response.headers.get("content-type") || "").includes("application/json")) {
      const json = await response.json();
      const text = json.choices?.[0]?.message?.content || "";
      renderAssistantMessage(bubble, text);
      return text;
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder("utf-8");
    let fullText = "";
    let buffer = "";
    let renderHandle = null;

    function flush() {
      renderHandle = null;
      renderAssistantMessage(bubble, fullText, true);
      scrollToBottom();
    }

    function acceptStreamText(text) {
      const firstChunk = !fullText;
      fullText += text;
      streamedText.set(bubble, fullText);
      if (firstChunk) {
        flush();
      } else if (renderHandle === null) {
        renderHandle = window.setTimeout(flush, 160);
      }
    }

    try {
      while (true) {
        const result = await reader.read();
        if (result.done) {
          buffer += decoder.decode();
          break;
        }

        buffer += decoder.decode(result.value, { stream: true });
        const parts = buffer.split(/\r?\n\r?\n/);
        buffer = parts.pop() || "";
        parts.forEach((part) => parseSseChunk(part, acceptStreamText));
      }

      if (buffer) {
        parseSseChunk(buffer, acceptStreamText);
      }
    } finally {
      window.clearTimeout(renderHandle);
      reader.releaseLock();
    }

    renderAssistantMessage(bubble, fullText);
    scrollToBottom();
    return fullText;
  }
  async function sendMessage(text) {
    syncSystemMessage();
    createMessage("user", text);

    const knowledgeQuery = getKnowledgeSearchQuery(text);
    const knowledgeHits = knowledgeQuery ? searchKnowledge(knowledgeQuery) : [];
    const evidence = createMessageEvidence(knowledgeHits);
    if (isStrictMaterialMode() &&
        evidence.knowledge.length === 0 &&
        evidence.temporaryFiles.length === 0 &&
        evidence.ocrFiles.length === 0) {
      const noMaterialText = "\u4e25\u683c\u4f9d\u636e\u8d44\u6599\u6a21\u5f0f\u5df2\u5f00\u542f\uff0c\u4f46\u672c\u5730\u8d44\u6599\u4e2d\u6ca1\u6709\u68c0\u7d22\u5230\u8db3\u591f\u4fe1\u606f\u3002\u8bf7\u8865\u5145\u77e5\u8bc6\u5e93\u3001\u4e34\u65f6\u6587\u4ef6\u6216 OCR \u56fe\u7247\uff0c\u4e5f\u53ef\u5173\u95ed\u201c\u4ec5\u4f9d\u636e\u8d44\u6599\u201d\u3002";
      createMessage("assistant", noMaterialText);
      messages.push({ role: "user", content: text });
      messages.push({ role: "assistant", content: noMaterialText, evidence });
      await maybeAutoSaveConversation();
      setStatus("\u672c\u5730\u8d44\u6599\u4e2d\u6ca1\u6709\u627e\u5230\u76f8\u5173\u5185\u5bb9", true);
      return;
    }
    const requestText = buildAugmentedUserPrompt(text, knowledgeHits);
    const requestMessages = buildRequestMessages(requestText);
    const requestMaxTokens = getRequestMaxTokens(requestMessages);

    const assistantBubble = createMessage("assistant", "");
    abortController = new AbortController();
    setBusy(true);
    setStatus("\u6b63\u5728\u751f\u6210\u56de\u590d...", false);

    try {
      let response = await fetchChatCompletion(requestMessages, requestMaxTokens, abortController.signal);

      if (!response.ok) {
        const errorText = await response.text();
        if (isContextSizeError(errorText)) {
          setStatus("\u4e0a\u4e0b\u6587\u8f83\u957f\uff0c\u6b63\u5728\u81ea\u52a8\u538b\u7f29\u540e\u91cd\u8bd5...", true);
          const retryMessages = buildContextRetryMessages(requestMessages);
          response = await fetchChatCompletion(
            retryMessages,
            getRequestMaxTokens(retryMessages),
            abortController.signal
          );
          if (!response.ok) {
            const retryErrorText = await response.text();
            throw new Error(retryErrorText || errorText || `HTTP ${response.status}`);
          }
        } else {
          throw new Error(errorText || `HTTP ${response.status}`);
        }
      }

      const assistantText = await readStreamingResponse(response, assistantBubble);
      messages.push({ role: "user", content: text });
      messages.push({ role: "assistant", content: assistantText, evidence });
      addCitations(assistantBubble, knowledgeHits, evidence);
      await maybeAutoSaveConversation();
      setStatus(getConnectedStatusText(), false);
    } catch (error) {
      if (error.name === "AbortError") {
        const partialText = streamedText.get(assistantBubble) || "";
        const stoppedText = partialText + (partialText ? "\n\n" : "") + stoppedMarker;
        renderAssistantMessage(assistantBubble, partialText, false, true);
        messages.push({ role: "user", content: text });
        messages.push({ role: "assistant", content: stoppedText, evidence, stopped: true });
        addCitations(assistantBubble, knowledgeHits, evidence);
        await maybeAutoSaveConversation();
        setStatus("\u5df2\u505c\u6b62\u751f\u6210", true);
      } else {
        assistantBubble.classList.add("error");
        assistantBubble.textContent = getFriendlyErrorMessage(error);
        setStatus("回复失败", true);
        console.error(error);
      }
    } finally {
      abortController = null;
      setBusy(false);
      promptInput.focus();
    }
  }

  chatForm.addEventListener("submit", function (event) {
    event.preventDefault();
    let text = promptInput.value.trim();
    if (!text && (temporaryFiles.length > 0 || ocrItems.length > 0)) {
      text = "\u8bf7\u603b\u7ed3\u8fd9\u4e9b\u672c\u5730\u8d44\u6599\u3002";
    }
    if (!text || abortController) {
      return;
    }

    promptInput.value = "";
    sendMessage(text);
  });

  promptInput.addEventListener("keydown", function (event) {
    if (event.isComposing) {
      return;
    }
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      chatForm.requestSubmit();
    }
  });

  stopButton.addEventListener("click", function () {
    if (abortController) {
      abortController.abort();
    }
  });

  clearButton.addEventListener("click", function () {
    shouldStickToBottom = true;
    startNewConversation();
    messages = [{ role: "system", content: getCurrentSystemPrompt() }];
    messageList.replaceChildren(welcomeTemplate.cloneNode(true));
    promptInput.value = "";
    temporaryFiles = [];
    ocrItems = [];
    renderTemporaryFiles();
    renderOcrFiles();
    setStatus(getConnectedStatusText(), false);
    updateChatHistoryControls();
    promptInput.focus();
  });

  if (fileInput) {
    attachDocumentButton.disabled = !config.temporaryFiles.enabled;
    attachDocumentButton.addEventListener("click", function () { fileInput.click(); });
    fileInput.addEventListener("change", function () {
      addTemporaryFiles(fileInput.files).catch(function (error) {
        setStatus(`\u8bfb\u53d6\u4e34\u65f6\u6587\u4ef6\u5931\u8d25\uff1a${error.message}`, true);
        console.error(error);
      });
    });
  }

  if (clearFilesButton) {
    clearFilesButton.addEventListener("click", function () {
      temporaryFiles = [];
      renderTemporaryFiles();
      promptInput.focus();
    });
  }

  if (ocrModeToggle) {
    ocrModeToggle.addEventListener("change", function () {
      if (ocrModeToggle.checked) {
        checkOcrService();
      } else {
        setOcrStatus("OCR \u672a\u542f\u7528", false);
        updateOcrControls(false);
      }
    });
  }

  if (ocrImageInput) {
    attachOcrButton.addEventListener("click", function () { ocrImageInput.click(); });
    ocrImageInput.addEventListener("change", function () {
      addOcrFiles(ocrImageInput.files).catch(function (error) {
        setOcrStatus(`OCR \u5931\u8d25\uff1a${error.message}`, true);
        console.error(error);
      });
    });
  }

  if (clearOcrButton) {
    clearOcrButton.addEventListener("click", function () {
      ocrItems = [];
      renderOcrFiles();
      setOcrStatus(ocrServiceReady ? "OCR \u5df2\u5c31\u7eea" : "OCR \u672a\u542f\u7528", !ocrServiceReady);
      promptInput.focus();
    });
  }

  if (saveChatToggle) {
    saveChatToggle.addEventListener("change", function () {
      updateChatHistoryControls();
    });
  }

  if (chooseChatFolderButton) {
    chooseChatFolderButton.addEventListener("click", async function () {
      if (!window.showDirectoryPicker) {
        setChatSaveStatus("\u6d4f\u89c8\u5668\u4e0d\u652f\u6301\u76ee\u5f55\u5199\u5165", true);
        return;
      }

      try {
        chatDirectoryHandle = await window.showDirectoryPicker({ mode: "readwrite" });
        if (saveChatToggle) {
          saveChatToggle.checked = true;
        }
        await refreshSavedChatList();
        updateChatHistoryControls();
        await maybeAutoSaveConversation();
      } catch (error) {
        if (error.name !== "AbortError") {
          setChatSaveStatus(`\u9009\u62e9\u76ee\u5f55\u5931\u8d25\uff1a${error.message}`, true);
          console.error(error);
        }
      }
    });
  }

  if (exportChatButton) {
    exportChatButton.addEventListener("click", function () {
      if (messages.length <= 1) {
        setChatSaveStatus("\u5f53\u524d\u6ca1\u6709\u53ef\u5bfc\u51fa\u7684\u5bf9\u8bdd", true);
        return;
      }
      exportConversation();
    });
  }

  if (loadChatButton) {
    loadChatButton.addEventListener("click", function () {
      loadSelectedChatFromDirectory().catch(function (error) {
        setChatSaveStatus(`\u6253\u5f00\u5386\u53f2\u5bf9\u8bdd\u5931\u8d25\uff1a${error.message}`, true);
        console.error(error);
      });
    });
  }

  if (openChatButton && openChatFileInput) {
    openChatButton.addEventListener("click", function () {
      openChatFileInput.click();
    });
  }

  if (openChatFileInput) {
    openChatFileInput.addEventListener("change", function () {
      const file = openChatFileInput.files && openChatFileInput.files[0];
      loadChatFile(file).catch(function (error) {
        setChatSaveStatus(`\u6253\u5f00\u5386\u53f2\u5bf9\u8bdd\u5931\u8d25\uff1a${error.message}`, true);
        console.error(error);
      }).finally(function () {
        openChatFileInput.value = "";
      });
    });
  }

  window.addEventListener("error", function (event) {
    setStatus("\u9875\u9762\u811a\u672c\u9519\u8bef\uff0c\u8bf7\u67e5\u770b\u6d4f\u89c8\u5668\u63a7\u5236\u53f0", true);
    console.error(event.error || event.message);
  });

  initThemeControl();
  initContextControls();
  initSettingsControls();
  initAttachmentDropZone();
  renderSavedChatSelect();
  renderTemporaryFiles();
  renderOcrFiles();
  if (!config.ocr.enabled || !config.ocr.serviceEnabled) {
    setOcrStatus("OCR \u5df2\u5173\u95ed", true);
  } else {
    setOcrStatus("OCR \u672a\u542f\u7528", false);
  }
  setDocumentStatus(config.documentExtraction.enabled ? "\u6b63\u5728\u68c0\u67e5\u6587\u6863\u8bfb\u53d6\u670d\u52a1..." : "\u6587\u6863\u8bfb\u53d6\u5df2\u5173\u95ed", !config.documentExtraction.enabled);
  updateOcrControls(false);
  document.getElementById("runtimeDetails").textContent =
    runtimeConfig.runtimeMode === "vulkan" || runtimeConfig.runtimeMode === "cuda"
      ? "显卡加速"
      : runtimeConfig.runtimeMode === "cpu" ? "CPU 推理" : getConnectedStatusText();
  setStatus(getConnectedStatusText(), false);
  initWorkbench();
  if (!knowledgeLibraryStarted) {
    loadKnowledgeIndex();
  }
  checkOcrService();
  window.OFNET_CHAT_READY = true;
})();
