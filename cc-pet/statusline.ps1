# cc 桌寵：Claude Code 狀態列命令
# 從 stdin 收 JSON → 寫一份精簡快照 → 輸出一行狀態列文字。
# 任何錯誤都吞掉並記到 log.txt，一定以 exit code 0 結束。

$ErrorActionPreference = 'Stop'
# 先把輸入編碼設成 UTF-8（中文 session 名稱才不會變亂碼）
try { [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
$outText = $null
$outBytes = $null

try {
    . (Join-Path $PSScriptRoot 'lib.ps1')
} catch {
    $o = [System.Text.Encoding]::UTF8.GetBytes('cc (lib.ps1 missing)')
    $s = [Console]::OpenStandardOutput(); $s.Write($o, 0, $o.Length); $s.Flush()
    exit 0
}

function Get-GitBash {
    $cands = @()
    if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $cands += $env:CLAUDE_CODE_GIT_BASH_PATH }
    if ($env:ProgramFiles) { $cands += (Join-Path $env:ProgramFiles 'Git\bin\bash.exe') }
    if (${env:ProgramFiles(x86)}) { $cands += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe') }
    if ($env:LOCALAPPDATA) { $cands += (Join-Path $env:LOCALAPPDATA 'Programs\Git\bin\bash.exe') }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    return $null
}

# Windows 命令列參數的標準引號規則
function ConvertTo-QuotedArg {
    param([string]$s)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq '\') { $bs++; continue }
        if ($ch -eq '"') { [void]$sb.Append([char]'\', 2 * $bs + 1); [void]$sb.Append('"'); $bs = 0; continue }
        if ($bs -gt 0) { [void]$sb.Append([char]'\', $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append([char]'\', 2 * $bs) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# 把同一份 stdin 交給使用者原本的狀態列命令；成功就回傳它的原始輸出（bytes），失敗回傳 $null
function Invoke-ChainCommand {
    param([string]$Command, [byte[]]$InputBytes)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $bash = Get-GitBash
    if ($bash) {
        $psi.FileName = $bash
        $psi.Arguments = '-c ' + (ConvertTo-QuotedArg $Command)
    } else {
        $psi.FileName = $(if ($env:ComSpec) { $env:ComSpec } else { 'cmd.exe' })
        $psi.Arguments = '/d /s /c "' + $Command + '"'
    }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ms = New-Object System.IO.MemoryStream
    $copy = $p.StandardOutput.BaseStream.CopyToAsync($ms)
    $err = $p.StandardError.ReadToEndAsync()
    try {
        $p.StandardInput.BaseStream.Write($InputBytes, 0, $InputBytes.Length)
        $p.StandardInput.Close()
    } catch { }
    if (-not $p.WaitForExit(5000)) {
        try { $p.Kill() } catch { }
        Write-PetLog ('原狀態列命令超過 5 秒，已停止：' + $Command)
        return $null
    }
    [void]$copy.Wait(2000)
    $bytes = $ms.ToArray()
    if ($p.ExitCode -ne 0 -or $bytes.Length -eq 0) {
        $e = ''
        try { if ($err.Wait(500)) { $e = $err.Result } } catch { }
        Write-PetLog ('原狀態列命令失敗（exit ' + $p.ExitCode + '）：' + $e.Trim())
        return $null
    }
    return $bytes
}

$snap = $null
try {
    # 1. 讀完整的 stdin（UTF-8）
    $stdin = [Console]::OpenStandardInput()
    $buf = New-Object System.IO.MemoryStream
    $stdin.CopyTo($buf)
    $inBytes = $buf.ToArray()
    if ($inBytes.Length -eq 0) {
        # 備案：有些情況 PowerShell 會先把 stdin 收進 $input
        $joined = (@($input) -join "`n")
        if ($joined) {
            $inBytes = [System.Text.Encoding]::UTF8.GetBytes($joined)
            Write-PetLog '注意：stdin 已被 PowerShell 先讀走，改用 $input（中文可能變亂碼）'
        }
    }
    $text = [System.Text.Encoding]::UTF8.GetString($inBytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }

    # 2. 有原本的狀態列命令就交給它
    try {
        $settings = Read-PetSettings
        $chain = [string]$settings['chainCommand']
        if ($chain.Trim()) { $outBytes = Invoke-ChainCommand -Command $chain -InputBytes $inBytes }
    } catch { Write-PetLog ('執行原狀態列命令時出錯：' + $_.Exception.Message) }

    # 3. 解析並寫快照
    try {
        $data = $text | ConvertFrom-Json
        if ($data -isnot [System.Management.Automation.PSCustomObject]) { throw '不是 JSON 物件' }
        $snap = New-PetSnapshot -Data $data
        Initialize-PetHome
        $path = Join-Path (Get-SnapshotDir) (Get-SnapshotFileName $snap.sessionId)
        Write-AtomicText -Path $path -Text ($snap | ConvertTo-Json -Depth 5)
    } catch {
        Write-PetLog ('狀態列 JSON 解析或快照寫入失敗：' + $_.Exception.Message)
    }
} catch {
    try { Write-PetLog ('statusline.ps1 發生錯誤：' + $_.Exception.Message) } catch { }
}

try {
    if ($null -eq $outBytes) {
        $outText = Format-StatusLine $snap
        $outBytes = [System.Text.Encoding]::UTF8.GetBytes($outText)
    }
    $o = [Console]::OpenStandardOutput()
    $o.Write($outBytes, 0, $outBytes.Length)
    $o.Flush()
} catch { }
exit 0
