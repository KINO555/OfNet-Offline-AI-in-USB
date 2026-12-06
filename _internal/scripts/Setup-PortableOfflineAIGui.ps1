param([switch]$AutoStart)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$outerRoot = Split-Path -Parent $projectRoot
$libRoot = Join-Path $PSScriptRoot "lib"
$modelDir = Join-Path $projectRoot "models"
$state = @{ Process = $null; AttemptPath = ""; LogPath = ""; CancelRequested = $false; ExitCode = 2 }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

function Set-ModelRows {
    $grid.Rows.Clear()
    $latestConfig = Get-PortableConfig -ProjectRoot $projectRoot
    $firstInstalled = -1
    $nextSelected = -1
    $recommendedRow = -1
    $files = @(Get-ChildItem -LiteralPath $modelDir -Filter "*.gguf" -File -ErrorAction SilentlyContinue)
    $items = @($catalog | ForEach-Object {
        [pscustomobject]@{ Name = $_.name; File = $_.file; UseCase = $_.useCase; Entry = $_ }
    })
    foreach ($file in $files) {
        if ($file.Name -notin $catalog.file) {
            $option = Find-PortableModelOption -Config $latestConfig -Selection $file.Name
            $name = if ($null -ne $option) { [string]$option.name } else { $file.BaseName }
            $items += [pscustomobject]@{ Name = $name; File = $file.Name; UseCase = "本地模型，可离线使用。保存时会先校验文件。"; Entry = $null }
        }
    }
    foreach ($item in $items) {
        $file = $files | Where-Object Name -eq $item.File | Select-Object -First 1
        $installed = $null -ne $file -and ($null -eq $item.Entry -or $file.Length -eq [int64]$item.Entry.sizeBytes)
        $size = if ($installed) { $file.Length } else { $item.Entry.sizeBytes }
        $isCurrent = $installed -and [string]$latestConfig.model.file -eq $item.File
        $installLabel = if ($isCurrent) { "当前默认" } elseif ($installed) { "已安装" } elseif ($null -ne $file) { "需要修复" } else { "可下载" }
        $display = $item.Name
        if ($item.File -eq $recommended.file) { $display += "  ·  本机推荐" }
        $row = $grid.Rows.Add([object[]]@($display, ("{0:N2} GB" -f ($size / 1e9)), $installLabel))
        $grid.Rows[$row].Tag = [pscustomobject]@{ Model = $item; Installed = $installed }
        if ($installed -and $firstInstalled -lt 0) { $firstInstalled = $row }
        if ($isCurrent) { $nextSelected = $row }
        if ($item.File -eq $recommended.file) { $recommendedRow = $row }
    }
    if ($nextSelected -lt 0) { $nextSelected = $firstInstalled }
    if ($nextSelected -lt 0) { $nextSelected = $recommendedRow }
    if ($nextSelected -ge 0) { $grid.CurrentCell = $grid.Rows[$nextSelected].Cells[0] }
    Update-ModelSelection
}

function Update-ModelSelection {
    $row = $grid.CurrentRow
    if ($null -eq $row -or $null -eq $row.Tag) { return }
    $selection = $row.Tag
    $modelDetail.Text = $selection.Model.UseCase
    $runtimePresent = Test-Path -LiteralPath $runtimeServer -PathType Leaf
    $save.Text = if ($selection.Installed -and $runtimePresent) { "使用此模型" } else { "下载并使用" }
    $copyDownload.Enabled = $null -ne $selection.Model.Entry
}

function Set-SetupBusy {
    param([bool]$Busy)

    $grid.Enabled = -not $Busy
    $openFolder.Enabled = -not $Busy
    $refresh.Enabled = -not $Busy
    $copyDownload.Enabled = -not $Busy -and $null -ne $grid.CurrentRow.Tag.Model.Entry
    $save.Enabled = -not $Busy
    $cancel.Enabled = $true
    $cancel.Text = if ($Busy) { "取消操作" } else { "关闭" }
    $progress.Visible = $Busy
}

function Read-SetupStatus {
    Read-PortableSetupSnapshot -Path "$($state.AttemptPath).json"
}

function Read-SetupResult {
    $result = Read-SetupStatus
    if ($result.stage -in "success", "cancelled", "error") { return $result }

    $marker = "OFNET_SETUP_RESULT "
    $line = Get-Content -LiteralPath "$($state.LogPath).log" -Encoding UTF8 -Tail 20 -ErrorAction SilentlyContinue |
        Where-Object { $_.StartsWith($marker) } | Select-Object -Last 1
    if ($line) {
        try { return $line.Substring($marker.Length) | ConvertFrom-Json } catch {}
    }

    $errorLine = Get-Content -LiteralPath "$($state.LogPath).error.log" -Encoding UTF8 -TotalCount 1 -ErrorAction SilentlyContinue
    $detail = if ($errorLine) {
        "$errorLine`n`n完整错误在 _internal\logs 中。"
    }
    else {
        "准备任务提前结束。请确认 Ofnet 已完整解压，并检查 U 盘连接后重试。"
    }
    return [pscustomobject]@{ stage = "error"; detail = $detail }
}

function Request-SetupCancel {
    if ($state.CancelRequested) { return }
    $stage = Read-SetupStatus
    if ($stage.stage -in "save", "success") { return }
    New-Item -ItemType File -Path "$($state.AttemptPath).cancel" -Force | Out-Null
    $state.CancelRequested = $true
    $cancel.Enabled = $false
    $status.Text = "正在停止当前任务…"
}

try {
    foreach ($library in "Config", "FileIntegrity", "Hardware", "ModelCatalog", "FirstRunSetup") {
        . (Join-Path $libRoot "$library.ps1")
    }
    $catalog = @(Get-PortableFirstRunCatalog -Path (Join-Path $libRoot "FirstRunCatalog.json"))
    $hardware = Get-PortableHardwareProfile -ProjectRoot $projectRoot
    $recommended = Get-PortableFirstRunRecommendation -Catalog $catalog -MemoryGiB $hardware.TotalMemoryGB
    $freeBytes = Get-PortableAvailableFreeSpace -Path $projectRoot
    $runtimeServer = Join-Path $projectRoot "runtime\llama.cpp\win-x64-cpu\llama-server.exe"
    $ink = [Drawing.Color]::FromArgb(32, 33, 38)
    $muted = [Drawing.Color]::FromArgb(96, 97, 107)
    $navy = [Drawing.Color]::FromArgb(25, 90, 212)
    $surface = [Drawing.Color]::FromArgb(245, 245, 247)
    $form = [Windows.Forms.Form]::new()
    $form.Text = "Ofnet · 模型设置"
    $iconPath = Join-Path $projectRoot "brand\ofnet.ico"
    $formIcon = if (Test-Path -LiteralPath $iconPath -PathType Leaf) { [Drawing.Icon]::new($iconPath) }
    if ($null -ne $formIcon) { $form.Icon = $formIcon }
    $form.StartPosition = "CenterScreen"
    $form.AutoScaleMode = "Dpi"
    $form.ClientSize = [Drawing.Size]::new(742, 552)
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.BackColor = $surface
    $form.ForeColor = $ink
    $form.Font = [Drawing.Font]::new("Microsoft YaHei UI", 10)

    $title = [Windows.Forms.Label]::new()
    $title.Text = "选择你的离线模型"
    $title.Font = [Drawing.Font]::new("Microsoft YaHei UI", 19, [Drawing.FontStyle]::Bold)
    $title.SetBounds(23, 23, 696, 38)
    $intro = [Windows.Forms.Label]::new()
    $intro.Text = "选一个模型联网下载，也可将已下载的 .gguf 放入下方目录，刷新后选用。"
    $intro.ForeColor = $muted
    $intro.SetBounds(24, 69, 694, 26)
    $memoryLabel = if ($hardware.TotalMemoryGB -gt 0) { "{0:N1} GiB" -f $hardware.TotalMemoryGB } else { "未检测到" }
    $diskLabel = if ($null -ne $freeBytes) { "{0:N1} GB" -f ($freeBytes / 1e9) } else { "未检测到" }
    $runtimeLabel = if (Test-Path -LiteralPath $runtimeServer -PathType Leaf) { "已准备" } else { "将一同下载" }
    $info = [Windows.Forms.Label]::new()
    $info.Text = "本机内存 $memoryLabel    ·    应用盘可用 $diskLabel    ·    推理组件 $runtimeLabel"
    $info.ForeColor = $navy
    $info.SetBounds(24, 103, 694, 24)

    $grid = [Windows.Forms.DataGridView]::new()
    $grid.SetBounds(24, 139, 694, 218)
    $grid.AccessibleName = "可用模型"
    $grid.BackgroundColor = [Drawing.Color]::White
    $grid.BorderStyle = "FixedSingle"
    $grid.RowHeadersVisible = $false
    $grid.ReadOnly = $true
    $grid.MultiSelect = $false
    $grid.AllowUserToAddRows = $false
    $grid.AllowUserToDeleteRows = $false
    $grid.AllowUserToResizeRows = $false
    $grid.SelectionMode = "FullRowSelect"
    $grid.RowTemplate.Height = 35
    $grid.DefaultCellStyle.SelectionBackColor = $navy
    $grid.DefaultCellStyle.SelectionForeColor = [Drawing.Color]::White
    $grid.AutoSizeColumnsMode = "Fill"
    foreach ($column in @(@("model", "模型", 62), @("size", "模型大小", 17), @("status", "状态", 21))) {
        $colIndex = $grid.Columns.Add($column[0], $column[1])
        $grid.Columns[$colIndex].FillWeight = [int]$column[2]
        $grid.Columns[$colIndex].SortMode = "NotSortable"
    }
    $modelDetail = [Windows.Forms.Label]::new()
    $modelDetail.ForeColor = $muted
    $modelDetail.SetBounds(24, 370, 694, 43)
    $status = [Windows.Forms.Label]::new()
    $status.ForeColor = $ink
    $status.SetBounds(24, 415, 694, 21)
    $progress = [Windows.Forms.ProgressBar]::new()
    $progress.SetBounds(24, 440, 694, 9)
    $progress.Visible = $false

    $pathLabel = [Windows.Forms.Label]::new()
    $pathLabel.Text = "模型目录"
    $pathLabel.SetBounds(24, 465, 76, 23)
    $modelPathBox = [Windows.Forms.TextBox]::new()
    $modelPathBox.SetBounds(104, 459, 614, 30)
    $modelPathBox.AccessibleName = "模型目录，可复制"
    $modelPathBox.ReadOnly = $true
    $modelPathBox.Text = $modelDir

    $save = [Windows.Forms.Button]::new()
    $save.SetBounds(574, 502, 144, 34)
    $save.FlatStyle = "Flat"
    $save.BackColor = $navy
    $save.ForeColor = [Drawing.Color]::White
    $cancel = [Windows.Forms.Button]::new()
    $cancel.SetBounds(462, 502, 102, 34)
    $cancel.Text = "关闭"
    $openFolder = [Windows.Forms.Button]::new()
    $openFolder.SetBounds(24, 502, 142, 34)
    $openFolder.Text = "打开模型文件夹"
    $refresh = [Windows.Forms.Button]::new()
    $refresh.SetBounds(175, 502, 65, 34)
    $refresh.Text = "刷新"
    $copyDownload = [Windows.Forms.Button]::new()
    $copyDownload.SetBounds(249, 502, 142, 34)
    $copyDownload.Text = "复制下载链接"
    $form.Controls.AddRange([Windows.Forms.Control[]]@($title, $intro, $info, $grid, $modelDetail, $status, $progress, $pathLabel, $modelPathBox, $save, $cancel, $openFolder, $refresh, $copyDownload))
    $form.AcceptButton = $save

    $worker = Join-Path $PSScriptRoot "Install-PortableSetupModel.ps1"
    $timer = [Windows.Forms.Timer]::new()
    $timer.Interval = 300
    $timer.Add_Tick({
        $result = Read-SetupStatus
        if ($null -ne $result -and -not $state.CancelRequested) {
            $labels = @{
                inspect = "检查模型与存储空间…"
                runtimeDownload = "正在下载推理组件"
                runtime = "正在准备推理组件…"
                model = "正在下载模型"
                verify = "正在校验文件完整性…"
                save = "正在保存模型设置…"
                success = "模型已准备"
            }
            if ($labels.ContainsKey([string]$result.stage)) {
                $label = $labels[[string]$result.stage]
                if ($result.percent -ge 0) {
                    $status.Text = if ($result.detail) { "$($result.detail)  $($result.percent)%" } else { "$label $($result.percent)%" }
                    $progress.Style = "Continuous"
                    $progress.Value = [Math]::Min(100, [int]$result.percent)
                }
                else {
                    $status.Text = $label
                    $progress.Style = "Marquee"
                }
            }
            if ($result.stage -eq "save") { $cancel.Enabled = $false }
        }
        if (-not $state.Process.HasExited) { return }
        $timer.Stop()
        $state.Process.Dispose()
        $state.Process = $null
        $result = Read-SetupResult
        Remove-Item -LiteralPath "$($state.AttemptPath).json" -Force -ErrorAction SilentlyContinue
        if ($result.stage -eq "success") {
            $state.ExitCode = 0
            $form.Close()
            return
        }
        Set-SetupBusy -Busy $false
        Set-ModelRows
        if ($result.stage -eq "cancelled") {
            $status.Text = "已取消，当前模型设置保留。"
        }
        else {
            $status.Text = "准备失败。可重试或选择其他模型。"
            $message = [string]$result.detail
            [void][Windows.Forms.MessageBox]::Show($form, $message, "模型准备失败", "OK", "Warning")
        }
    })

    $grid.Add_CurrentCellChanged({ Update-ModelSelection })
    $refresh.Add_Click({ Set-ModelRows })
    $copyDownload.Add_Click({
        $entry = $grid.CurrentRow.Tag.Model.Entry
        if ($null -ne $entry) {
            try {
                [Windows.Forms.Clipboard]::SetText([string]$entry.downloadUrl)
                $status.Text = "链接已复制。下载后把 .gguf 放到模型目录。"
            }
            catch {
                [void][Windows.Forms.MessageBox]::Show($form, [string]$entry.downloadUrl, "模型下载链接")
            }
        }
    })
    $openFolder.Add_Click({
        try {
            New-Item -ItemType Directory -Path $modelDir -Force | Out-Null
            Start-Process -FilePath $modelDir
        }
        catch { [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "无法打开模型文件夹") }
    })
    $cancel.Add_Click({
        if ($null -eq $state.Process) { $form.Close() } else { Request-SetupCancel }
    })
    $form.Add_FormClosing({
        param($sender, $eventArgs)
        if ($null -ne $state.Process) {
            $eventArgs.Cancel = $true
            Request-SetupCancel
        }
    })
    $save.Add_Click({
        $selection = $grid.CurrentRow.Tag
        if ($null -eq $selection) { return }
        if ($selection.Model.Entry.id -eq "qwen3.5-9b" -and $hardware.TotalMemoryGB -lt 23) {
            $answer = [Windows.Forms.MessageBox]::Show($form, "9B 模型可能在这台电脑上运行较慢。日常聊天可选 4B。继续准备 9B 吗？", "确认选装 9B 模型", "YesNo", "Information", "Button2")
            if ($answer -ne "Yes") { return }
        }
        try {
            $logsDir = Join-Path $projectRoot "logs"
            New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
            $attemptId = [Guid]::NewGuid().ToString("N")
            $state.AttemptPath = Get-PortableSetupAttemptPath -AttemptId $attemptId
            New-Item -ItemType Directory -Path (Split-Path -Parent $state.AttemptPath) -Force | Out-Null
            $state.LogPath = Join-Path $logsDir "setup-$attemptId"
            $state.CancelRequested = $false
            $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($selection.Model.File))
            $engine = Join-Path $PSHOME "powershell.exe"
            $arguments = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", ('"' + $worker + '"'), "-AttemptId", $attemptId, "-FileToken", $token)
            $state.Process = Start-Process -FilePath $engine -ArgumentList $arguments -WorkingDirectory $outerRoot -PassThru -WindowStyle Hidden -RedirectStandardOutput "$($state.LogPath).log" -RedirectStandardError "$($state.LogPath).error.log"
            Set-SetupBusy -Busy $true
            $progress.Style = "Marquee"
            $status.Text = "正在准备…"
            $timer.Start()
        }
        catch {
            [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "无法启动准备任务", "OK", "Warning")
        }
    })
    Set-ModelRows
    [void]$form.ShowDialog()
    $timer.Dispose()
    $form.Dispose()
    if ($null -ne $formIcon) { $formIcon.Dispose() }
    if ($AutoStart -and $state.ExitCode -eq 0) {
        $launcher = Join-Path $outerRoot "Ofnet.exe"
        if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { $launcher = Join-Path $outerRoot "start.bat" }
        Start-Process -FilePath $launcher -WorkingDirectory $outerRoot
    }
    exit $state.ExitCode
}
catch {
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, "无法打开模型设置", "OK", "Error")
    exit 1
}
