# cc 桌寵共用函式：statusline.ps1、pet.ps1、test.ps1 都會載入這支。
# 只碰本機檔案，不連網。

$script:FiveLabel = '5 小時'
$script:WeekLabel = '7 天'
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture

function Get-PetHome {
    if ($env:CC_PET_HOME) { return $env:CC_PET_HOME }
    return (Join-Path $env:USERPROFILE '.cc-pet')
}

function Get-SnapshotDir { return (Join-Path (Get-PetHome) 'snapshots') }

function Initialize-PetHome {
    $dir = Get-SnapshotDir
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
}

function Write-PetLog {
    param([string]$Message)
    try {
        $home2 = Get-PetHome
        if (-not (Test-Path -LiteralPath $home2)) { [void](New-Item -ItemType Directory -Path $home2 -Force) }
        $log = Join-Path $home2 'log.txt'
        if (Test-Path -LiteralPath $log) {
            $len = (Get-Item -LiteralPath $log).Length
            if ($len -gt 200KB) {
                # 超過 200 KB：只留後半段
                $text = [System.IO.File]::ReadAllText($log, $script:Utf8NoBom)
                $text = $text.Substring([int]($text.Length / 2))
                [System.IO.File]::WriteAllText($log, "...(前半段已截掉)`r`n" + $text, $script:Utf8NoBom)
            }
        }
        $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' [' + $PID + '] ' + $Message + "`r`n"
        [System.IO.File]::AppendAllText($log, $line, $script:Utf8NoBom)
    } catch { }
}

# 寫檔：同資料夾暫存檔 + 改名（原子寫入）
function Write-AtomicText {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    $tmp = Join-Path $dir ('.' + [System.IO.Path]::GetFileName($Path) + '.' + $PID + '.tmp')
    [System.IO.File]::WriteAllText($tmp, $Text, $script:Utf8NoBom)
    for ($i = 0; $i -lt 5; $i++) {
        try {
            # 注意：要用 [NullString]::Value，直接寫 $null 會被 PowerShell 換成空字串而出錯
            if ([System.IO.File]::Exists($Path)) { [System.IO.File]::Replace($tmp, $Path, [NullString]::Value) }
            else { [System.IO.File]::Move($tmp, $Path) }
            return
        } catch {
            if ($i -eq 4) {
                try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
                throw
            }
            Start-Sleep -Milliseconds 40
        }
    }
}

function Read-Utf8Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

# ---------- 設定檔 %USERPROFILE%\.cc-pet\settings.json ----------
function Read-PetSettings {
    $h = @{}
    $p = Join-Path (Get-PetHome) 'settings.json'
    try {
        if (Test-Path -LiteralPath $p) {
            $o = (Read-Utf8Text $p) | ConvertFrom-Json
            if ($o) { foreach ($prop in $o.PSObject.Properties) { $h[$prop.Name] = $prop.Value } }
        }
    } catch { Write-PetLog ('讀取 settings.json 失敗：' + $_.Exception.Message) }
    return $h
}

# 只更新指定欄位，其他欄位原樣保留
function Update-PetSettings {
    param([hashtable]$Changes)
    $h = Read-PetSettings
    foreach ($k in $Changes.Keys) {
        if ($null -eq $Changes[$k]) { $h.Remove($k) } else { $h[$k] = $Changes[$k] }
    }
    $home2 = Get-PetHome
    if (-not (Test-Path -LiteralPath $home2)) { [void](New-Item -ItemType Directory -Path $home2 -Force) }
    Write-AtomicText -Path (Join-Path $home2 'settings.json') -Text ($h | ConvertTo-Json -Depth 10)
}

# ---------- 數字處理 ----------
# 0–100 的有限數字才收；其他（字串、null、NaN、超出範圍）一律當缺少
function ConvertTo-Percent {
    param($Value)
    if ($null -eq $Value) { return $null }
    if (-not ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single])) { return $null }
    $d = [double]$Value
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
    if ($d -lt 0 -or $d -gt 100) { return $null }
    return $d
}

function ConvertTo-UnixSeconds {
    param($Value)
    if ($null -eq $Value) { return $null }
    if (-not ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal])) { return $null }
    $d = [double]$Value
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d) -or $d -le 0 -or $d -gt 32503680000) { return $null }
    return [long][math]::Floor($d)
}

function Format-Pct {
    param($Value)
    if ($null -eq $Value) { return '未提供' }
    return ([math]::Round([double]$Value, 1)).ToString('0.#', $script:Inv) + '%'
}

function Get-JsonProp {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -isnot [System.Management.Automation.PSCustomObject]) { return $null }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

# ---------- 由狀態列 JSON 產生快照（只留必要欄位） ----------
function New-PetSnapshot {
    param($Data, [DateTimeOffset]$Now = [DateTimeOffset]::Now)
    $rl = Get-JsonProp $Data 'rate_limits'
    $windows = @()
    foreach ($pair in @(@('five_hour', $script:FiveLabel), @('seven_day', $script:WeekLabel))) {
        $w = Get-JsonProp $rl $pair[0]
        if ($null -eq $w) { continue }
        $used = ConvertTo-Percent (Get-JsonProp $w 'used_percentage')
        if ($null -eq $used) { continue }
        $windows += [pscustomobject][ordered]@{
            label            = $pair[1]
            usedPercent      = [math]::Round($used, 2)
            remainingPercent = [math]::Round(100 - $used, 2)
            resetsAt         = (ConvertTo-UnixSeconds (Get-JsonProp $w 'resets_at'))
        }
    }
    $ctx = ConvertTo-Percent (Get-JsonProp (Get-JsonProp $Data 'context_window') 'used_percentage')
    $sid = Get-JsonProp $Data 'session_id'
    $sname = Get-JsonProp $Data 'session_name'
    return [ordered]@{
        provider       = 'claude-code'
        observedAt     = $Now.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz', $script:Inv)
        sessionId      = $(if ($sid) { [string]$sid } else { $null })
        sessionName    = $(if ($sname) { [string]$sname } else { $null })
        windows        = @($windows)
        contextPercent = $ctx
    }
}

function Get-SnapshotFileName {
    param([string]$SessionId)
    if (-not $SessionId) { return 'no-session.json' }
    $safe = $SessionId -replace '[^A-Za-z0-9_\-]', '_'
    if ($safe.Length -gt 100) { $safe = $safe.Substring(0, 100) }
    return $safe + '.json'
}

# ---------- 讀快照（轉成程式內部用的格式） ----------
function ConvertTo-DateTimeOffset {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) { return $Value }
    if ($Value -is [DateTime]) { return [DateTimeOffset]$Value }
    $r = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$Value, $script:Inv, [System.Globalization.DateTimeStyles]::None, [ref]$r)) { return $r }
    return $null
}

function ConvertFrom-PetSnapshot {
    param($Obj)
    $observed = ConvertTo-DateTimeOffset (Get-JsonProp $Obj 'observedAt')
    if ($null -eq $observed) { return $null }
    $wins = @()
    foreach ($w in @(Get-JsonProp $Obj 'windows')) {
        if ($null -eq $w) { continue }
        $used = ConvertTo-Percent (Get-JsonProp $w 'usedPercent')
        if ($null -eq $used) { continue }
        $rs = ConvertTo-UnixSeconds (Get-JsonProp $w 'resetsAt')
        $wins += [pscustomobject]@{
            Label            = [string](Get-JsonProp $w 'label')
            UsedPercent      = $used
            RemainingPercent = [math]::Round(100 - $used, 2)
            ResetsAt         = $(if ($null -ne $rs) { [DateTimeOffset]::FromUnixTimeSeconds($rs) } else { $null })
        }
    }
    return [pscustomobject]@{
        ObservedAt     = $observed
        SessionId      = Get-JsonProp $Obj 'sessionId'
        SessionName    = Get-JsonProp $Obj 'sessionName'
        Windows        = $wins
        ContextPercent = ConvertTo-Percent (Get-JsonProp $Obj 'contextPercent')
    }
}

# 額度整個帳號共用：直接取 observedAt 最新的那一份
function Get-LatestSnapshot {
    param([string]$Dir = (Get-SnapshotDir))
    if (-not (Test-Path -LiteralPath $Dir)) { return $null }
    $best = $null
    foreach ($f in Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File -ErrorAction SilentlyContinue) {
        try {
            $s = ConvertFrom-PetSnapshot ((Read-Utf8Text $f.FullName) | ConvertFrom-Json)
            if ($s -and (($null -eq $best) -or ($s.ObservedAt -gt $best.ObservedAt))) { $best = $s }
        } catch { Write-PetLog ('快照讀取失敗 ' + $f.Name + '：' + $_.Exception.Message) }
    }
    return $best
}

# 超過 24 小時的快照、殘留暫存檔都刪掉
function Remove-OldSnapshots {
    param([string]$Dir = (Get-SnapshotDir))
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $limit = (Get-Date).AddHours(-24)
    foreach ($f in Get-ChildItem -LiteralPath $Dir -File -Force -ErrorAction SilentlyContinue) {
        $old = $f.LastWriteTime -lt $limit
        $staleTmp = ($f.Name -like '*.tmp') -and ($f.LastWriteTime -lt (Get-Date).AddMinutes(-5))
        if ($old -or $staleTmp) { try { Remove-Item -LiteralPath $f.FullName -Force } catch { } }
    }
}

function Get-ActiveWindow {
    param($Snapshot, [string]$Label, [DateTimeOffset]$Now)
    foreach ($w in @($Snapshot.Windows)) {
        if ($null -eq $w -or $w.Label -ne $Label) { continue }
        if ($null -ne $w.ResetsAt -and $Now -ge $w.ResetsAt) { return $null }  # 已過重置時間：等下一次採樣
        return $w
    }
    return $null
}

# ---------- 狀態判斷 ----------
# 回傳：unknown / limited / long-chat / worried / working / happy
# 優先順序：沒資料或過時 > 用完了 > 對話太長 > 5 小時用量三段（沒有 5 小時就看 7 天）
function Get-PetState {
    param($Snapshot, [DateTimeOffset]$Now = [DateTimeOffset]::Now)
    if ($null -eq $Snapshot) { return 'unknown' }
    if (($Now - $Snapshot.ObservedAt).TotalMinutes -gt 30) { return 'unknown' }
    $five = Get-ActiveWindow $Snapshot $script:FiveLabel $Now
    $week = Get-ActiveWindow $Snapshot $script:WeekLabel $Now
    if (($five -and $five.UsedPercent -ge 95) -or ($week -and $week.UsedPercent -ge 95)) { return 'limited' }
    if ($null -ne $Snapshot.ContextPercent -and $Snapshot.ContextPercent -ge 70) { return 'long-chat' }
    # 5 小時沒提供（常見於新的 5 小時區間還沒開始用）時，改看 7 天
    $basis = if ($five) { $five } else { $week }
    if (-not $basis) { return 'unknown' }
    if ($basis.UsedPercent -ge 80) { return 'worried' }
    if ($basis.UsedPercent -ge 50) { return 'working' }
    return 'happy'
}

$script:StateLines = @{
    'idle'      = '哼，我來上班了。'
    'happy'     = '額度還很多，盡量用沒關係…'
    'working'   = '用一半了喔，我在看著。'
    'worried'   = '快用完了啦！省著點…'
    'limited'   = '沒額度了…等重置再叫我。'
    'long-chat' = '這串太長了，開新視窗比較省額度。'
    'unknown'   = '我還沒拿到額度資料耶？'
    'poked'     = '幹、幹嘛戳我！'
}
function Get-StateLine { param([string]$State) return $script:StateLines[$State] }

# ---------- 單擊時的泡泡卡 ----------
function Format-WindowLine {
    param($Snapshot, [string]$Label, [string]$TimeFormat, [DateTimeOffset]$Now)
    $raw = $null
    foreach ($w in @($Snapshot.Windows)) { if ($w -and $w.Label -eq $Label) { $raw = $w } }
    if ($null -eq $raw) { return ($Label + '：未提供') }
    if ($null -ne $raw.ResetsAt -and $Now -ge $raw.ResetsAt) { return ($Label + '：已重置，等待下一次採樣') }
    $reset = if ($null -ne $raw.ResetsAt) { '，重置於 ' + $raw.ResetsAt.ToLocalTime().ToString($TimeFormat, $script:Inv) } else { '，重置時間未提供' }
    return ($Label + '：已用 ' + (Format-Pct $raw.UsedPercent) + '（剩 ' + (Format-Pct $raw.RemainingPercent) + '）' + $reset)
}

function Format-Age {
    param([DateTimeOffset]$Observed, [DateTimeOffset]$Now)
    $min = [int][math]::Floor(($Now - $Observed).TotalMinutes)
    if ($min -lt 1) { return '剛剛採樣' }
    if ($min -lt 60) { return ([string]$min + ' 分鐘前採樣') }
    $h = [int][math]::Floor($min / 60)
    return ([string]$h + ' 小時 ' + [string]($min % 60) + ' 分鐘前採樣')
}

function Format-Card {
    param($Snapshot, [DateTimeOffset]$Now = [DateTimeOffset]::Now)
    if ($null -eq $Snapshot) {
        return "還沒有額度資料。`n在 Claude Code 送出一則訊息後就會出現。"
    }
    $lines = @()
    $lines += Format-WindowLine $Snapshot $script:FiveLabel 'HH:mm' $Now
    $lines += Format-WindowLine $Snapshot $script:WeekLabel 'M/d HH:mm' $Now
    $who = if ($Snapshot.SessionName) { [string]$Snapshot.SessionName }
           elseif ($Snapshot.SessionId) { ([string]$Snapshot.SessionId).Substring(0, [math]::Min(8, ([string]$Snapshot.SessionId).Length)) }
           else { '未知工作階段' }
    if ($null -ne $Snapshot.ContextPercent) { $lines += ('對話長度：' + (Format-Pct $Snapshot.ContextPercent) + '（' + $who + '）') }
    else { $lines += ('對話長度：未提供（' + $who + '）') }
    $age = '資料時間：' + (Format-Age $Snapshot.ObservedAt $Now)
    if (($Now - $Snapshot.ObservedAt).TotalMinutes -gt 30) { $age += '（超過 30 分鐘，可能過時）' }
    $lines += $age
    return ($lines -join "`n")
}

# 泡泡卡的圖形版資料：每列 {Label, Percent(可能 $null), Note, IsContext}
function Get-CardRows {
    param($Snapshot, [DateTimeOffset]$Now = [DateTimeOffset]::Now)
    $rows = @()
    if ($null -eq $Snapshot) { return $rows }
    foreach ($def in @(@($script:FiveLabel, 'HH:mm'), @($script:WeekLabel, 'M/d'))) {
        $raw = $null
        foreach ($w in @($Snapshot.Windows)) { if ($w -and $w.Label -eq $def[0]) { $raw = $w } }
        if ($null -eq $raw) {
            $rows += [pscustomobject]@{ Label = $def[0]; Percent = $null; Note = '未提供'; IsContext = $false }
        } elseif ($null -ne $raw.ResetsAt -and $Now -ge $raw.ResetsAt) {
            $rows += [pscustomobject]@{ Label = $def[0]; Percent = $null; Note = '等待下一次採樣'; IsContext = $false }
        } else {
            $note = '剩 ' + (Format-Pct $raw.RemainingPercent)
            if ($null -ne $raw.ResetsAt) { $note += ' · ' + $raw.ResetsAt.ToLocalTime().ToString($def[1], $script:Inv) + ' 重置' }
            $rows += [pscustomobject]@{ Label = $def[0]; Percent = $raw.UsedPercent; Note = $note; IsContext = $false }
        }
    }
    $who = if ($Snapshot.SessionName) { [string]$Snapshot.SessionName }
           elseif ($Snapshot.SessionId) { ([string]$Snapshot.SessionId).Substring(0, [math]::Min(8, ([string]$Snapshot.SessionId).Length)) }
           else { '' }
    if ($null -ne $Snapshot.ContextPercent) {
        $rows += [pscustomobject]@{ Label = '對話'; Percent = $Snapshot.ContextPercent; Note = $who; IsContext = $true }
    } else {
        $rows += [pscustomobject]@{ Label = '對話'; Percent = $null; Note = '未提供'; IsContext = $true }
    }
    return $rows
}

function Get-CardFooter {
    param($Snapshot, [DateTimeOffset]$Now = [DateTimeOffset]::Now)
    $min = [int][math]::Floor(($Now - $Snapshot.ObservedAt).TotalMinutes)
    $t = if ($min -lt 1) { '剛剛更新' } elseif ($min -lt 60) { [string]$min + ' 分鐘前更新' } else { [string][math]::Floor($min / 60) + ' 小時前更新' }
    if ($min -gt 30) { $t += ' · 可能過時' }
    return $t
}

# 條的顏色：綠 → 橘 → 深橘 → 紅
function Get-LevelColor {
    param([double]$Percent, [bool]$IsContext)
    if ($IsContext) {
        if ($Percent -ge 70) { return '#D8452F' } elseif ($Percent -ge 50) { return '#F0A030' } else { return '#5BB36A' }
    }
    if ($Percent -ge 95) { return '#D8452F' } elseif ($Percent -ge 80) { return '#EC6A2C' } elseif ($Percent -ge 50) { return '#F0A030' } else { return '#5BB36A' }
}

$script:PokeLines = @('幹、幹嘛戳我！', '不要一直戳啦…', '哼，有事嗎？', '再戳我要生氣了喔！', '…好啦，給你看額度。')

# ---------- 狀態列命令的兩種啟動方式 ----------
# file    ：powershell -File statusline.ps1（最單純）
# command ：powershell -Command "先把輸入編碼設成 UTF-8；再執行 statusline.ps1"
#           有些電腦上 PowerShell 5.1 會在腳本開始前就用系統編碼讀走輸入，中文會變亂碼，這種就要用 command
function Get-StatuslineArgs {
    param([string]$ScriptPath, [string]$Mode = 'file')
    $p = $ScriptPath -replace '\\', '/'
    if ($Mode -eq 'command') {
        return ('-NoProfile -ExecutionPolicy Bypass -Command "try{[Console]::InputEncoding=[Text.Encoding]::UTF8}catch{}; & ''' + $p + '''"')
    }
    return ('-NoProfile -ExecutionPolicy Bypass -File "' + $p + '"')
}

function Invoke-StatuslineProcess {
    param([string]$Arguments, [byte[]]$InputBytes, [string]$PetHome, [int]$TimeoutMs = 15000)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psi.FileName)) { $psi.FileName = (Get-Process -Id $PID).Path }
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if ($PetHome) { $psi.EnvironmentVariables['CC_PET_HOME'] = $PetHome }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    $ms = New-Object System.IO.MemoryStream
    $copy = $p.StandardOutput.BaseStream.CopyToAsync($ms)
    $err = $p.StandardError.ReadToEndAsync()
    $p.StandardInput.BaseStream.Write($InputBytes, 0, $InputBytes.Length)
    $p.StandardInput.Close()
    if (-not $p.WaitForExit($TimeoutMs)) { try { $p.Kill() } catch { }; throw ('statusline.ps1 超過 ' + ($TimeoutMs / 1000) + ' 秒沒結束') }
    [void]$copy.Wait(2000)
    $sw.Stop()
    return [pscustomobject]@{
        ExitCode = $p.ExitCode
        Output   = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
        Error    = $err.Result
        Ms       = $sw.ElapsedMilliseconds
    }
}

# 實際在這台電腦試兩種方式，看哪一種中文不會變亂碼
function Find-StatuslineMode {
    param([string]$ScriptPath)
    $expected = 'cc 桌寵測試'
    $sample = '{"session_id":"cc-pet-selftest","session_name":"' + $expected + '","context_window":{"used_percentage":8},"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1795700000}}}'
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($sample)
    $result = [ordered]@{}
    foreach ($mode in @('file', 'command')) {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('cc-pet-mode-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void](New-Item -ItemType Directory -Path $tmp -Force)
        $name = $null; $r = $null; $errText = ''
        try {
            $r = Invoke-StatuslineProcess -Arguments (Get-StatuslineArgs $ScriptPath $mode) -InputBytes $bytes -PetHome $tmp
            $f = Join-Path $tmp 'snapshots\cc-pet-selftest.json'
            if (Test-Path -LiteralPath $f) { $name = ((Read-Utf8Text $f) | ConvertFrom-Json).sessionName }
        } catch { $errText = $_.Exception.Message }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        $result[$mode] = [pscustomobject]@{
            Ok       = (($name -eq $expected) -and ($null -ne $r) -and ($r.ExitCode -eq 0))
            Name     = $name
            ExitCode = $(if ($r) { $r.ExitCode } else { $null })
            Output   = $(if ($r) { $r.Output } else { $errText })
        }
    }
    return $result
}

# ---------- 傲嬌語錄（talk.txt） ----------
function Read-TalkLines {
    param([string]$Path)
    $h = @{}
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $h }
    $sec = 'general'
    foreach ($raw in [System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8)) {
        $l = $raw.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        if ($l -match '^\[(.+)\]$') { $sec = $Matches[1].Trim().ToLower(); continue }
        if (-not $h.ContainsKey($sec)) { $h[$sec] = New-Object System.Collections.ArrayList }
        [void]$h[$sec].Add($l)
    }
    return $h
}

# 從「這個狀態的句子 + 通用句子」裡隨機挑一句，不跟上一句重複
function Get-ChatLine {
    param([hashtable]$Talk, [string]$State, [string]$Last, [System.Random]$Rng = (New-Object System.Random))
    $pool = @()
    if ($Talk -and $Talk.ContainsKey($State)) { $pool += @($Talk[$State]) }
    $sec = Get-TimeSection
    if ($sec -and $Talk -and $Talk.ContainsKey($sec)) { $pool += @($Talk[$sec]) }
    if ($Talk -and $Talk.ContainsKey('general')) { $pool += @($Talk['general']) }
    if ($pool.Count -eq 0) { $pool = @(Get-StateLine $State) }
    $pool = @($pool | Where-Object { $_ })
    if ($pool.Count -gt 1) { $pool = @($pool | Where-Object { $_ -ne $Last }) }
    if ($pool.Count -eq 0) { return $Last }
    return [string]$pool[$Rng.Next($pool.Count)]
}

# 依時間多說幾句：早上／中午／晚上／深夜
function Get-TimeSection {
    param([int]$Hour = (Get-Date).Hour)
    if ($Hour -ge 5 -and $Hour -lt 11) { return 'morning' }
    if ($Hour -ge 11 -and $Hour -lt 14) { return 'noon' }
    if ($Hour -ge 18 -and $Hour -lt 23) { return 'evening' }
    if ($Hour -ge 23 -or $Hour -lt 5) { return 'late' }
    return ''
}

# ---------- 開機自動出現（Windows「啟動」資料夾裡的捷徑） ----------
function Get-AutostartPath {
    param([string]$StartupDir = [Environment]::GetFolderPath('Startup'))
    return (Join-Path $StartupDir 'cc 桌寵.lnk')
}

function Test-Autostart {
    param([string]$StartupDir = [Environment]::GetFolderPath('Startup'))
    return (Test-Path -LiteralPath (Get-AutostartPath $StartupDir))
}

function Set-Autostart {
    param([bool]$Enable, [string]$PetScript, [string]$StartupDir = [Environment]::GetFolderPath('Startup'))
    $lnk = Get-AutostartPath $StartupDir
    if (-not $Enable) {
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
        return
    }
    $ps = Join-Path $PSHOME 'powershell.exe'
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($lnk)
    $sc.TargetPath = $ps
    $sc.Arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $PetScript + '"'
    $sc.WorkingDirectory = Split-Path -Parent $PetScript
    $sc.WindowStyle = 7   # 最小化，開機時不會跳出黑視窗
    $sc.Description = 'cc 桌寵'
    $sc.Save()
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
}

# 狀態列自己的那一行，例如：🍊 5h 23.5% · 7d 41.2% · ctx 8%
function Format-StatusLine {
    param($Snap)
    $orange = [char]::ConvertFromUtf32(0x1F34A)
    $dot = ' ' + [char]0x00B7 + ' '
    $parts = @()
    if ($Snap) {
        foreach ($w in @($Snap.windows)) {
            if ($null -eq $w) { continue }
            $tag = if ($w.label -eq $script:FiveLabel) { '5h' } else { '7d' }
            $parts += ($tag + ' ' + (Format-Pct $w.usedPercent))
        }
        if ($null -ne $Snap.contextPercent) { $parts += ('ctx ' + (Format-Pct $Snap.contextPercent)) }
    }
    if ($parts.Count -eq 0) { return ($orange + ' cc') }
    return ($orange + ' ' + ($parts -join $dot))
}
