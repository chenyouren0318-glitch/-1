# cc 桌寵安裝：備份並修改 Claude Code 的 settings.json（只改 statusLine）

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

function Get-ClaudeSettingsPath {
    $dir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
    return (Join-Path $dir 'settings.json')
}

try {
    $settingsPath = Get-ClaudeSettingsPath
    $scriptPath = Join-Path $PSScriptRoot 'statusline.ps1'
    Write-Host '先在你的電腦上試跑狀態列（不會改任何設定）…'
    $modes = Find-StatuslineMode -ScriptPath $scriptPath
    $mode = if ($modes['file'].Ok) { 'file' } elseif ($modes['command'].Ok) { 'command' } else { $null }
    if ($null -eq $mode) {
        $mode = 'command'
        Write-Host '提醒：兩種方式的中文都怪怪的。額度數字不受影響，只有對話名稱可能顯示亂碼。' -ForegroundColor Yellow
    } else {
        Write-Host ('試跑成功，使用方式：' + $mode) -ForegroundColor Green
    }
    $command = 'powershell ' + (Get-StatuslineArgs $scriptPath $mode)

    $obj = $null
    $existed = Test-Path -LiteralPath $settingsPath
    if ($existed) {
        $raw = Read-Utf8Text $settingsPath
        $backup = $settingsPath + '.bak-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
        Copy-Item -LiteralPath $settingsPath -Destination $backup
        Write-Host ('已備份原本的設定到：' + $backup)
        if ($raw.Trim()) {
            try { $obj = $raw | ConvertFrom-Json } catch {
                Write-Host '你的 settings.json 格式讀不懂，為了安全沒有修改任何東西。' -ForegroundColor Red
                Write-Host ('錯誤：' + $_.Exception.Message)
                exit 1
            }
        }
    } else {
        $dir = Split-Path -Parent $settingsPath
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        Write-Host '原本沒有 settings.json，會建立一份新的。'
    }
    if ($null -eq $obj) { $obj = New-Object PSObject }

    $petSettings = Read-PetSettings
    $current = Get-JsonProp $obj 'statusLine'
    $currentCmd = [string](Get-JsonProp $current 'command')
    $alreadyOurs = ($currentCmd -and ($currentCmd -eq [string]$petSettings['installedCommand'] -or $currentCmd -eq $command)) -or ($currentCmd -like '*statusline.ps1*' -and $currentCmd -like '*cc-pet*')

    $changes = @{ installedCommand = $command; installedAt = (Get-Date).ToString('o'); statuslineMode = $mode }
    if ($alreadyOurs) {
        Write-Host '偵測到之前已經裝過 cc 桌寵，會保留之前記下的原本狀態列。'
    } else {
        if ($null -ne $current) {
            $changes['originalStatusLine'] = ($current | ConvertTo-Json -Depth 20 -Compress)
            $changes['chainCommand'] = $(if ($currentCmd) { $currentCmd } else { $null })
            Write-Host ('你原本就有狀態列，cc 會接著執行它：' + $currentCmd)
        } else {
            $changes['originalStatusLine'] = $null
            $changes['chainCommand'] = $null
            $changes['hadNoStatusLine'] = $true
        }
    }

    $newStatus = [pscustomobject][ordered]@{ type = 'command'; command = $command; padding = 0 }
    $obj | Add-Member -NotePropertyName 'statusLine' -NotePropertyValue $newStatus -Force

    $json = $obj | ConvertTo-Json -Depth 100
    [void]($json | ConvertFrom-Json)   # 寫入前再確認一次是合法 JSON
    Write-AtomicText -Path $settingsPath -Text $json

    Initialize-PetHome
    Update-PetSettings $changes

    Write-Host ''
    Write-Host '安裝完成！' -ForegroundColor Green
    Write-Host ('已修改：' + $settingsPath)
    Write-Host ('狀態列命令：' + $command)
    Write-Host '接下來：開一個新的 Claude Code 工作階段，送出一則訊息，狀態列就會出現橘子那一行。'
    exit 0
} catch {
    Write-Host ('安裝失敗：' + $_.Exception.Message) -ForegroundColor Red
    Write-PetLog ('install.ps1 失敗：' + $_.Exception.ToString())
    exit 1
}
