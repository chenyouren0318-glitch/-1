# cc 桌寵自動測試（不需要桌面、不碰你真正的設定）
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File test.ps1

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$script:Pass = 0
$script:Fail = 0
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    if ($Ok) { $script:Pass++; Write-Host ('  [通過] ' + $Name) -ForegroundColor Green }
    else { $script:Fail++; Write-Host ('  [失敗] ' + $Name + $(if ($Detail) { '  → ' + $Detail } else { '' })) -ForegroundColor Red }
}
function Near { param($a, $b) return ($null -ne $a) -and ([math]::Abs([double]$a - [double]$b) -lt 0.001) }

# 用臨時資料夾當 %USERPROFILE%\.cc-pet，不影響真正的資料
$testHome = Join-Path ([System.IO.Path]::GetTempPath()) ('cc-pet-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $testHome -Force)
$env:CC_PET_HOME = $testHome
$statusline = Join-Path $PSScriptRoot 'statusline.ps1'
$fixtures = Join-Path $PSScriptRoot 'fixtures'

$script:Mode = 'file'
function Invoke-Statusline {
    param([byte[]]$InputBytes)
    return (Invoke-StatuslineProcess -Arguments (Get-StatuslineArgs $statusline $script:Mode) -InputBytes $InputBytes -PetHome $testHome)
}

function Clear-TestHome {
    Get-ChildItem -LiteralPath $testHome -Force | Remove-Item -Recurse -Force
}

function Read-TestSnapshotRaw {
    $f = Join-Path $testHome 'snapshots\test-session-abc12345.json'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    return (Read-Utf8Text $f)
}

function Test-CommonOutput {
    param($r, [string]$Tag)
    Check "${Tag}：exit code 0" ($r.ExitCode -eq 0) ('exit=' + $r.ExitCode + ' ' + $r.Error)
    $out = $r.Output.TrimEnd("`r", "`n")
    Check "${Tag}：有輸出一行" ($out.Length -gt 0 -and $out -notmatch "[`r`n]") ('輸出=' + $r.Output)
    Write-Host ('        狀態列輸出：' + $out + '（' + $r.Ms + ' ms）')
}

$fiveLabel = $script:FiveLabel
$weekLabel = $script:WeekLabel

try {
    Write-Host ''
    Write-Host '== 1. 語法檢查 ==' -ForegroundColor Cyan
    foreach ($f in @('lib.ps1', 'statusline.ps1', 'pet.ps1', 'install.ps1', 'uninstall.ps1', 'test.ps1')) {
        $tokens = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $f), [ref]$tokens, [ref]$errs)
        Check ("$f 沒有語法錯誤") ($errs.Count -eq 0) (($errs | ForEach-Object { $_.Message + ' 第' + $_.Extent.StartLineNumber + '行' }) -join '; ')
    }
    foreach ($st in @('idle', 'happy', 'working', 'worried', 'limited', 'long-chat', 'unknown', 'poked')) {
        Check ("assets\$st.png 存在") (Test-Path -LiteralPath (Join-Path $PSScriptRoot "assets\$st.png"))
    }

    Write-Host ''
    Write-Host '== 2. statusline.ps1 + fixtures ==' -ForegroundColor Cyan

    $modes = Find-StatuslineMode -ScriptPath $statusline
    foreach ($k in $modes.Keys) {
        $m = $modes[$k]
        Write-Host ('        啟動方式 ' + $k + '：' + $(if ($m.Ok) { '中文正常' } else { '中文有問題（讀到：' + [string]$m.Name + '，exit ' + [string]$m.ExitCode + '）' }))
    }
    Check '至少一種啟動方式中文正常' ($modes['file'].Ok -or $modes['command'].Ok)
    $script:Mode = if ($modes['file'].Ok) { 'file' } else { 'command' }
    Write-Host ('        接下來的測試用：' + $script:Mode)

    # normal.json
    Clear-TestHome
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'normal.json')))
    Test-CommonOutput $r 'normal'
    $raw = Read-TestSnapshotRaw
    Check 'normal：快照檔有寫出來' ($null -ne $raw)
    if ($raw) {
        $o = $raw | ConvertFrom-Json
        Check 'normal：provider = claude-code' ($o.provider -eq 'claude-code')
        Check 'normal：observedAt 含時區' ([string]$o.observedAt -match '([+-]\d\d:\d\d|Z)$' -or $o.observedAt -is [DateTime]) ([string]$o.observedAt)
        Check 'normal：sessionName' ($o.sessionName -eq 'cc 桌寵測試') ([string]$o.sessionName)
        $w = @($o.windows)
        Check 'normal：兩個窗口' ($w.Count -eq 2) ('數量=' + $w.Count)
        $f5 = $w | Where-Object { $_.label -eq $fiveLabel }
        $f7 = $w | Where-Object { $_.label -eq $weekLabel }
        Check 'normal：5h 23.5%' (Near $f5.usedPercent 23.5) ([string]$f5.usedPercent)
        Check 'normal：5h 剩 76.5%' (Near $f5.remainingPercent 76.5) ([string]$f5.remainingPercent)
        Check 'normal：5h resetsAt 保留 Unix 秒' ($f5.resetsAt -eq 1795700000) ([string]$f5.resetsAt)
        Check 'normal：7d 41.2%' (Near $f7.usedPercent 41.2) ([string]$f7.usedPercent)
        Check 'normal：7d 剩 58.8%' (Near $f7.remainingPercent 58.8) ([string]$f7.remainingPercent)
        Check 'normal：contextPercent 8' (Near $o.contextPercent 8)
        Check 'normal：沒有存路徑或原始資料' ($raw -notmatch 'current_dir|transcript|cwd|workspace|model') $raw
        Check 'normal：狀態列有 5h 23.5%' ($r.Output -like '*5h 23.5%*') $r.Output
    }

    # missing-week.json
    Clear-TestHome
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'missing-week.json')))
    Test-CommonOutput $r 'missing-week'
    $raw = Read-TestSnapshotRaw
    if ($raw) {
        $o = $raw | ConvertFrom-Json
        $w = @($o.windows)
        Check 'missing-week：只有一個窗口（5 小時）' ($w.Count -eq 1 -and $w[0].label -eq $fiveLabel) ('數量=' + $w.Count)
        $s = ConvertFrom-PetSnapshot $o
        $card = Format-Card -Snapshot $s -Now ([DateTimeOffset]::FromUnixTimeSeconds(1795700000 - 3600))
        Check 'missing-week：泡泡卡 7 天為「未提供」' ($card -like ('*' + $weekLabel + '：未提供*')) $card
        Check 'missing-week：泡泡卡沒有 0%' ($card -notlike '*：已用 0%*') $card
    } else { Check 'missing-week：快照檔有寫出來' $false }

    # no-rate-limits.json
    Clear-TestHome
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'no-rate-limits.json')))
    Test-CommonOutput $r 'no-rate-limits'
    $raw = Read-TestSnapshotRaw
    if ($raw) {
        $o = $raw | ConvertFrom-Json
        Check 'no-rate-limits：windows 為空' (@($o.windows | Where-Object { $_ }).Count -eq 0) $raw
        Check 'no-rate-limits：contextPercent 為 null' ($null -eq $o.contextPercent)
        $s = ConvertFrom-PetSnapshot $o
        Check 'no-rate-limits：桌寵狀態 unknown' ((Get-PetState -Snapshot $s -Now $s.ObservedAt) -eq 'unknown')
    } else { Check 'no-rate-limits：快照檔有寫出來' $false }

    # edge-values.json
    Clear-TestHome
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'edge-values.json')))
    Test-CommonOutput $r 'edge-values'
    $raw = Read-TestSnapshotRaw
    if ($raw) {
        $o = $raw | ConvertFrom-Json
        $w = @($o.windows)
        $f5 = $w | Where-Object { $_.label -eq $fiveLabel }
        $f7 = $w | Where-Object { $_.label -eq $weekLabel }
        Check 'edge-values：5h 100% → 剩 0%' ((Near $f5.usedPercent 100) -and (Near $f5.remainingPercent 0))
        Check 'edge-values：7d 0% → 剩 100%' ((Near $f7.usedPercent 0) -and (Near $f7.remainingPercent 100))
        $s = ConvertFrom-PetSnapshot $o
        $now = [DateTimeOffset]::FromUnixTimeSeconds(1795700000 - 3600)   # 重置前一小時
        $s.ObservedAt = $now
        Check 'edge-values：狀態 limited' ((Get-PetState -Snapshot $s -Now $now) -eq 'limited') (Get-PetState -Snapshot $s -Now $now)
    } else { Check 'edge-values：快照檔有寫出來' $false }

    # invalid.txt
    Clear-TestHome
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'invalid.txt')))
    Test-CommonOutput $r 'invalid'
    $log = Join-Path $testHome 'log.txt'
    Check 'invalid：log.txt 有記錄' ((Test-Path -LiteralPath $log) -and ((Read-Utf8Text $log) -like '*JSON*'))

    # 串接原本的狀態列命令
    Clear-TestHome
    Update-PetSettings @{ chainCommand = 'echo CHAINED' }
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'normal.json')))
    Check '串接：原命令的輸出原樣出現' ($r.ExitCode -eq 0 -and $r.Output -like '*CHAINED*') $r.Output
    Check '串接：快照照樣寫出' ($null -ne (Read-TestSnapshotRaw))
    Clear-TestHome
    Update-PetSettings @{ chainCommand = 'exit 3' }
    $r = Invoke-Statusline ([System.IO.File]::ReadAllBytes((Join-Path $fixtures 'normal.json')))
    Check '串接：原命令失敗時改輸出 cc 自己的一行' ($r.ExitCode -eq 0 -and $r.Output -like '*5h 23.5%*') $r.Output
    Clear-TestHome

    Write-Host ''
    Write-Host '== 3. 狀態判斷（邊界值） ==' -ForegroundColor Cyan
    $now = [DateTimeOffset]::Now
    function New-TestSnap {
        param($Five, $Week, $Ctx, [double]$AgeMin = 0, [switch]$FiveExpired)
        $wins = @()
        if ($null -ne $Five) {
            $rs = if ($FiveExpired) { $now.AddMinutes(-1) } else { $now.AddHours(2) }
            $wins += [pscustomobject]@{ Label = $fiveLabel; UsedPercent = [double]$Five; RemainingPercent = 100 - $Five; ResetsAt = $rs }
        }
        if ($null -ne $Week) { $wins += [pscustomobject]@{ Label = $weekLabel; UsedPercent = [double]$Week; RemainingPercent = 100 - $Week; ResetsAt = $now.AddDays(3) } }
        return [pscustomobject]@{ ObservedAt = $now.AddMinutes(-$AgeMin); SessionId = 'abc'; SessionName = $null; Windows = $wins; ContextPercent = $Ctx }
    }
    $cases = @(
        @{ n = '沒有快照';            s = $null;                               e = 'unknown' }
        @{ n = '5h 0';                s = (New-TestSnap 0 10 5);               e = 'happy' }
        @{ n = '5h 49.9';             s = (New-TestSnap 49.9 10 5);            e = 'happy' }
        @{ n = '5h 50';               s = (New-TestSnap 50 10 5);              e = 'working' }
        @{ n = '5h 79.9';             s = (New-TestSnap 79.9 10 5);            e = 'working' }
        @{ n = '5h 80';               s = (New-TestSnap 80 10 5);              e = 'worried' }
        @{ n = '5h 94.9';             s = (New-TestSnap 94.9 10 5);            e = 'worried' }
        @{ n = '5h 95';               s = (New-TestSnap 95 10 5);              e = 'limited' }
        @{ n = '7d 94.9';             s = (New-TestSnap 10 94.9 5);            e = 'happy' }
        @{ n = '7d 95';               s = (New-TestSnap 10 95 5);              e = 'limited' }
        @{ n = 'ctx 69.9';            s = (New-TestSnap 10 10 69.9);           e = 'happy' }
        @{ n = 'ctx 70';              s = (New-TestSnap 10 10 70);             e = 'long-chat' }
        @{ n = 'ctx 70 + 5h 85';      s = (New-TestSnap 85 10 70);             e = 'long-chat' }
        @{ n = 'ctx 70 + 5h 95';      s = (New-TestSnap 95 10 70);             e = 'limited' }
        @{ n = 'ctx null';            s = (New-TestSnap 10 10 $null);          e = 'happy' }
        @{ n = '快照 30 分鐘';        s = (New-TestSnap 10 10 5 -AgeMin 30);   e = 'happy' }
        @{ n = '快照 30.1 分鐘也照用'; s = (New-TestSnap 10 10 5 -AgeMin 30.1); e = 'happy' }
        @{ n = '快照 5 小時前也照用'; s = (New-TestSnap 60 10 5 -AgeMin 300);  e = 'working' }
        @{ n = '沒有 rate_limits';    s = (New-TestSnap $null $null 5);        e = 'unknown' }
        @{ n = '只有 7 天 10';         s = (New-TestSnap $null 10 5);           e = 'happy' }
        @{ n = '只有 7 天 60';         s = (New-TestSnap $null 60 5);           e = 'working' }
        @{ n = '5h 已過重置時間';     s = (New-TestSnap 99 10 5 -FiveExpired); e = 'happy' }
    )
    foreach ($c in $cases) {
        $got = Get-PetState -Snapshot $c.s -Now $now
        Check ($c.n + ' → ' + $c.e) ($got -eq $c.e) ('實際=' + $got)
    }

    Write-Host ''
    Write-Host '== 4. 數字驗證 ==' -ForegroundColor Cyan
    Check '時段：早上 8 點' ((Get-TimeSection 8) -eq 'morning')
    Check '時段：中午 12 點' ((Get-TimeSection 12) -eq 'noon')
    Check '時段：下午 3 點沒有特別時段' ((Get-TimeSection 15) -eq '')
    Check '時段：晚上 8 點' ((Get-TimeSection 20) -eq 'evening')
    Check '時段：半夜 2 點' ((Get-TimeSection 2) -eq 'late')
    $fakeStartup = Join-Path $testHome 'startup'
    [void](New-Item -ItemType Directory -Path $fakeStartup -Force)
    Set-Autostart -Enable $true -PetScript (Join-Path $PSScriptRoot 'pet.ps1') -StartupDir $fakeStartup
    Check '開機自動出現：可以建立捷徑' (Test-Autostart $fakeStartup)
    Set-Autostart -Enable $false -PetScript (Join-Path $PSScriptRoot 'pet.ps1') -StartupDir $fakeStartup
    Check '開機自動出現：可以取消' (-not (Test-Autostart $fakeStartup))
    $talk = Read-TalkLines (Join-Path $PSScriptRoot 'talk.txt')
    Check 'talk.txt：讀得到通用語錄' ($talk.ContainsKey('general') -and $talk['general'].Count -ge 5)
    $okStates = $true
    foreach ($st in @('happy', 'working', 'worried', 'limited', 'long-chat', 'unknown')) { if (-not $talk.ContainsKey($st)) { $okStates = $false } }
    Check 'talk.txt：每種狀態都有台詞' $okStates
    $l1 = Get-ChatLine -Talk $talk -State 'happy' -Last ''
    $l2 = Get-ChatLine -Talk $talk -State 'happy' -Last $l1
    Check '自動說話：不會連續說同一句' ($l1 -and $l2 -and $l1 -ne $l2) ($l1 + ' / ' + $l2)
    Check '自動說話：沒有 talk.txt 也有台詞' ((Get-ChatLine -Talk @{} -State 'happy' -Last '') -eq (Get-StateLine 'happy'))
    $af = Join-Path $testHome 'atomic-test.json'
    Write-AtomicText -Path $af -Text 'first'
    Write-AtomicText -Path $af -Text 'second'
    Check '寫檔：可以覆蓋已經存在的檔案' ((Read-Utf8Text $af) -eq 'second')
    Update-PetSettings @{ a = 1 }
    Update-PetSettings @{ b = 2 }
    $ps = Read-PetSettings
    Check '設定檔：連續更新兩次都保留' ($ps['a'] -eq 1 -and $ps['b'] -eq 2)
    Check '字串 "abc" 不收' ($null -eq (ConvertTo-Percent 'abc'))
    Check '-1 不收' ($null -eq (ConvertTo-Percent -1))
    Check '100.1 不收' ($null -eq (ConvertTo-Percent 100.1))
    Check 'NaN 不收' ($null -eq (ConvertTo-Percent ([double]::NaN)))
    Check '0 收' ((ConvertTo-Percent 0) -eq 0)
    Check '100 收' ((ConvertTo-Percent 100) -eq 100)
    $card = Format-Card -Snapshot (New-TestSnap 99 10 5 -FiveExpired) -Now $now
    Check '泡泡卡：過了重置時間顯示「等待下一次採樣」' ($card -like '*等待下一次採樣*') $card
    $rows = @(Get-CardRows -Snapshot (New-TestSnap 87 $null 30) -Now $now)
    Check '圖形卡：有 3 列' ($rows.Count -eq 3) ('列數=' + $rows.Count)
    Check '圖形卡：5 小時 87' ((Near $rows[0].Percent 87) -and $rows[0].Note -like '剩 13%*') ($rows[0].Note)
    Check '圖形卡：7 天缺 → 未提供、不是 0%' ($null -eq $rows[1].Percent -and $rows[1].Note -eq '未提供')
    Check '圖形卡：對話 30' ((Near $rows[2].Percent 30) -and $rows[2].IsContext)
    Check '條的顏色：5h 80 是深橘' ((Get-LevelColor 80 $false) -eq '#EC6A2C')
    Check '條的顏色：對話 70 是紅' ((Get-LevelColor 70 $true) -eq '#D8452F')
} catch {
    $script:Fail++
    Write-Host ('測試中途出錯：' + $_.Exception.Message + ' 第' + $_.InvocationInfo.ScriptLineNumber + '行') -ForegroundColor Red
} finally {
    Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\CC_PET_HOME -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ('結果：通過 ' + $script:Pass + ' 項，失敗 ' + $script:Fail + ' 項') -ForegroundColor $(if ($script:Fail -eq 0) { 'Green' } else { 'Red' })
if ($script:Fail -gt 0) { exit 1 } else { exit 0 }
