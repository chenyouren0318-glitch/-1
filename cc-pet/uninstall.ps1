# cc 桌寵移除：還原 statusLine、關掉桌寵、刪除 %USERPROFILE%\.cc-pet

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

function Get-ClaudeSettingsPath {
    $dir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
    return (Join-Path $dir 'settings.json')
}

try {
    # 1. 先關掉桌寵
    try {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*pet.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch { }

    # 1-2. 拿掉開機自動出現的捷徑
    try {
        if (Test-Autostart) { Set-Autostart -Enable $false; Write-Host '已取消開機自動出現。' }
    } catch { Write-Host ('取消開機自動出現失敗：' + $_.Exception.Message) -ForegroundColor Yellow }

    # 2. 還原 statusLine
    $settingsPath = Get-ClaudeSettingsPath
    $pet = Read-PetSettings
    if (Test-Path -LiteralPath $settingsPath) {
        $raw = Read-Utf8Text $settingsPath
        $obj = $null
        if ($raw.Trim()) { $obj = $raw | ConvertFrom-Json }
        $current = Get-JsonProp $obj 'statusLine'
        $currentCmd = [string](Get-JsonProp $current 'command')
        if (($currentCmd -and $currentCmd -eq [string]$pet['installedCommand']) -or ($currentCmd -like '*statusline.ps1*' -and $currentCmd -like '*cc-pet*')) {
            $backup = $settingsPath + '.bak-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
            Copy-Item -LiteralPath $settingsPath -Destination $backup
            Write-Host ('修改前已備份到：' + $backup)
            $orig = [string]$pet['originalStatusLine']
            if ($orig.Trim()) {
                $obj | Add-Member -NotePropertyName 'statusLine' -NotePropertyValue ($orig | ConvertFrom-Json) -Force
                Write-Host '已把狀態列還原成你原本的設定。'
            } else {
                [void]$obj.PSObject.Properties.Remove('statusLine')
                Write-Host '你原本沒有狀態列，已把 cc 的狀態列拿掉。'
            }
            $json = $obj | ConvertTo-Json -Depth 100
            [void]($json | ConvertFrom-Json)
            Write-AtomicText -Path $settingsPath -Text $json
        } elseif ($null -ne $current) {
            Write-Host '目前的狀態列不是 cc 桌寵的，所以沒有動它。' -ForegroundColor Yellow
        } else {
            Write-Host '目前沒有設定狀態列，不需要還原。'
        }
    } else {
        Write-Host '找不到 Claude Code 的 settings.json，不需要還原。'
    }

    # 3. 刪除 %USERPROFILE%\.cc-pet
    $home2 = Get-PetHome
    if (Test-Path -LiteralPath $home2) {
        Start-Sleep -Milliseconds 500
        Remove-Item -LiteralPath $home2 -Recurse -Force
        Write-Host ('已刪除：' + $home2)
    }
    Write-Host ''
    Write-Host '移除完成。cc-pet 資料夾本身（程式和圖片）還在，想刪可以直接整個資料夾刪掉。' -ForegroundColor Green
    exit 0
} catch {
    Write-Host ('移除失敗：' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
