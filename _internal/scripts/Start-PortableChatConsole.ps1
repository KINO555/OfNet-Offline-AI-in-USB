param([string]$Prompt)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$projectRoot = Split-Path -Parent $PSScriptRoot
foreach ($library in "Config", "FileIntegrity", "Security") {
    . (Join-Path $PSScriptRoot "lib\$library.ps1")
}
$config = Get-PortableConfig -ProjectRoot $projectRoot
$url = "http://$($config.app.host):$($config.app.port)/v1/chat/completions"
$keyPath = Get-PortableSessionApiKeyPath -ProjectRoot $projectRoot
$context = [int][Math]::Floor($config.generation.ctxSize / $config.generation.parallel)
$answerTokens = [Math]::Max(32, [Math]::Min($config.generation.maxTokens, [int][Math]::Floor($context / 3)))
$promptBudget = [Math]::Max(64, [int][Math]::Floor(($context - $answerTokens - 128) / 1.25))
$style = [string]$config.generation.systemPrompt
$style = $style.Substring(0, [Math]::Min($style.Length, [int][Math]::Floor($promptBudget / 3)))

function Invoke-ConsoleReply {
    param([object[]]$Messages)

    $payload = @{
        messages = $Messages
        temperature = $config.generation.temperature
        top_p = $config.generation.topP
        max_tokens = $answerTokens
        stream = $true
    } | ConvertTo-Json -Depth 6 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($payload)
    $request = [Net.HttpWebRequest]::Create($url)
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    $request.Method = "POST"
    $request.Timeout = 120000
    $request.ReadWriteTimeout = 600000
    $request.ContentType = "application/json; charset=utf-8"
    $request.ContentLength = $bytes.Length
    if (Test-Path -LiteralPath $keyPath -PathType Leaf) {
        $key = [IO.File]::ReadAllText($keyPath).Trim()
        if ($key -match '^[a-f0-9]{64}$') { $request.Headers["Authorization"] = "Bearer $key" }
    }

    $response = $reader = $null
    $answer = [Text.StringBuilder]::new()
    $thinking = $false
    try {
        $stream = $request.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        $response = $request.GetResponse()
        $reader = [IO.StreamReader]::new($response.GetResponseStream(), [Text.Encoding]::UTF8)
        while ($null -ne ($line = $reader.ReadLine())) {
            if (!$line.StartsWith("data:")) { continue }
            $data = $line.Substring(5).Trim()
            if (!$data) { continue }
            if ($data -eq "[DONE]") { break }
            $event = $data | ConvertFrom-Json
            if ($event.error) { throw "模型暂时无法生成回答。" }
            if (!$event.choices) { continue }
            $delta = $event.choices[0].delta
            if ($delta.reasoning_content -and !$thinking -and $answer.Length -eq 0) {
                [Console]::WriteLine("模型正在思考…")
                $thinking = $true
            }
            if ($delta.content) {
                [Console]::Write([string]$delta.content)
                [void]$answer.Append([string]$delta.content)
            }
        }
        [Console]::WriteLine()
        if ($answer.Length -eq 0) { throw "本轮没有生成正文。可以缩短问题或换用轻量模型。" }
        return $answer.ToString()
    }
    finally {
        if ($reader) { $reader.Dispose() }
        if ($response) { $response.Dispose() }
        $request.Abort()
    }
}

$oneShot = $PSBoundParameters.ContainsKey("Prompt")
$history = [Collections.Generic.List[object]]::new()
if (!$oneShot) {
    [Console]::Title = "Ofnet · 终端聊天"
    Write-Host "Ofnet 终端聊天  ·  /new 开新对话  ·  /exit 退出窗口"
    Write-Host "输入问题后按 Enter。用完可回到 Ofnet 启动器停止模型。"
}
do {
    $question = if ($oneShot) { $Prompt } else { [Console]::Write("你 > "); [Console]::ReadLine() }
    if ($null -eq $question -or $question.Trim() -eq "/exit") { break }
    $question = $question.Trim()
    if (!$question) { continue }
    if ($question -eq "/new") { $history.Clear(); Write-Host "已开始新对话。"; continue }
    $room = $promptBudget - $style.Length - $question.Length - 48
    if ($room -lt 0) {
        Write-Host "问题超出当前窗口。请缩短后再发。" -ForegroundColor Yellow
        if ($oneShot) { exit 1 }
        continue
    }
    $messages = [Collections.Generic.List[object]]::new()
    for ($i = $history.Count - 2; $i -ge 0; $i -= 2) {
        $room -= $history[$i].content.Length + $history[$i + 1].content.Length + 48
        if ($room -lt 0) { break }
        $messages.Insert(0, $history[$i + 1])
        $messages.Insert(0, $history[$i])
    }
    if ($style) { $messages.Insert(0, @{ role = "system"; content = $style }) }
    $user = @{ role = "user"; content = $question }
    $messages.Add($user)
    try {
        [Console]::Write("Ofnet > ")
        $reply = Invoke-ConsoleReply -Messages $messages.ToArray()
        $history.Add($user)
        $history.Add(@{ role = "assistant"; content = $reply })
        while ($history.Count -gt $config.generation.maxHistoryMessages) { $history.RemoveRange(0, 2) }
    }
    catch {
        [Console]::WriteLine()
        Write-Host "暂时无法连接本地模型或生成回答。请确认启动器显示已就绪，再重试。" -ForegroundColor Yellow
        if ($oneShot) { exit 1 }
    }
} while (!$oneShot)
