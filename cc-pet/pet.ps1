# cc 桌寵本體：透明 WPF 小視窗
# 只讀本機快照（%USERPROFILE%\.cc-pet\snapshots），不連網。

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
$script:PetScriptPath = $PSCommandPath

# WPF 需要 STA；不是的話用 -STA 重開自己
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    Start-Process -FilePath (Get-Process -Id $PID).Path -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    exit 0
}

# 同一使用者只能開一個
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\cc-pet', [ref]$createdNew)
if (-not $createdNew) { exit 0 }

try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
} catch {
    Write-PetLog ('載入 WPF 失敗：' + $_.Exception.Message)
    exit 1
}

Initialize-PetHome
Write-PetLog '桌寵啟動'

$script:Sizes = @{ 'small' = 120; 'medium' = 160; 'large' = 220 }
$script:States = @('idle', 'happy', 'working', 'worried', 'limited', 'long-chat', 'unknown', 'poked')
$script:Images = @{}
foreach ($st in $script:States) {
    $p = Join-Path $PSScriptRoot ('assets\' + $st + '.png')
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.UriSource = New-Object System.Uri($p, [System.UriKind]::Absolute)
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.EndInit()
        $bmp.Freeze()
        $script:Images[$st] = $bmp
    } catch { Write-PetLog ('圖片載入失敗 ' + $p + '：' + $_.Exception.Message) }
}

# 戳的時候隨機換的貼圖：poked + 其他表情 + assets 裡任何 poke-*.png（想加新貼圖就放進去）
$script:PokePool = @('poked', 'happy', 'working', 'long-chat', 'unknown', 'idle')
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'assets') -Filter 'poke-*.png' -File -ErrorAction SilentlyContinue) {
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.UriSource = New-Object System.Uri($f.FullName, [System.UriKind]::Absolute)
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.EndInit()
        $bmp.Freeze()
        $key = 'extra:' + $f.BaseName
        $script:Images[$key] = $bmp
        $script:PokePool += $key
    } catch { Write-PetLog ('貼圖載入失敗 ' + $f.Name + '：' + $_.Exception.Message) }
}
$script:LastPoke = ''
$script:Rng = New-Object System.Random

# ---------- 設定 ----------
$cfg = Read-PetSettings
$script:SizeName = if ($cfg['size'] -and $script:Sizes.ContainsKey([string]$cfg['size'])) { [string]$cfg['size'] } else { 'medium' }
$script:Topmost = if ($null -ne $cfg['topmost']) { [bool]$cfg['topmost'] } else { $true }
$script:SavedLeft = $cfg['left']
$script:SavedBottom = $cfg['bottom']
$script:Chatter = if ($null -ne $cfg['chatter']) { [bool]$cfg['chatter'] } else { $true }
$script:BubbleFont = 20

# ---------- 視窗 ----------
function Get-WindowWidth { return [math]::Max(320, [math]::Ceiling($script:Sizes[$script:SizeName] * 1.35)) }

$win = New-Object System.Windows.Window
$win.Title = 'cc 桌寵'
$win.WindowStyle = [System.Windows.WindowStyle]::None
$win.AllowsTransparency = $true
$win.Background = [System.Windows.Media.Brushes]::Transparent
$win.ShowInTaskbar = $false
$win.Topmost = $script:Topmost
$win.ShowActivated = $false
$win.ResizeMode = [System.Windows.ResizeMode]::NoResize
$win.SizeToContent = [System.Windows.SizeToContent]::Height
$win.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
$win.Width = Get-WindowWidth
$win.Left = -32000
$win.Top = -32000

$stack = New-Object System.Windows.Controls.StackPanel
$stack.Orientation = [System.Windows.Controls.Orientation]::Vertical
$stack.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom

$bubble = New-Object System.Windows.Controls.Border
$bubble.CornerRadius = New-Object System.Windows.CornerRadius(14)
$bubble.Background = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(245, 255, 251, 243))
$bubble.BorderBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb(240, 138, 36))
$bubble.BorderThickness = New-Object System.Windows.Thickness(2)
$bubble.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10)
$bubble.Margin = New-Object System.Windows.Thickness(4, 4, 4, 4)
$bubble.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
$bubble.Visibility = [System.Windows.Visibility]::Collapsed

$bubbleText = New-Object System.Windows.Controls.TextBlock
$bubbleText.TextWrapping = [System.Windows.TextWrapping]::Wrap
$script:Font = New-Object System.Windows.Media.FontFamily('Microsoft JhengHei UI, Microsoft JhengHei, Segoe UI')
$bubbleText.FontFamily = $script:Font
$bubbleText.FontSize = $script:BubbleFont
$bubbleText.FontWeight = [System.Windows.FontWeights]::SemiBold
$bubbleText.Foreground = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb(58, 42, 26))
$bubble.Child = $bubbleText

$img = New-Object System.Windows.Controls.Image
$img.Stretch = [System.Windows.Media.Stretch]::Uniform
$img.Height = $script:Sizes[$script:SizeName]
$img.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
[System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)

[void]$stack.Children.Add($bubble)
[void]$stack.Children.Add($img)
$win.Content = $stack

# ---------- 狀態 ----------
$script:State = 'idle'
$script:Poking = $false
$script:Snapshot = $null
$script:Ready = $false
$script:LastCleanup = [DateTime]::MinValue

function Set-Sprite {
    param([string]$Name)
    $b = $script:Images[$Name]
    if ($b) { $img.Source = $b }
}

$bubbleTimer = New-Object System.Windows.Threading.DispatcherTimer
$bubbleTimer.add_Tick({
    $bubbleTimer.Stop()
    $bubble.Visibility = [System.Windows.Visibility]::Collapsed
})

function Show-Bubble {
    param([string]$Text, [int]$Seconds = 6)
    $bubbleText.Text = $Text
    $bubbleText.MaxWidth = (Get-WindowWidth) - 44
    $bubbleText.FontSize = $script:BubbleFont
    $bubble.Child = $bubbleText
    $bubble.Visibility = [System.Windows.Visibility]::Visible
    $bubbleTimer.Stop()
    $bubbleTimer.Interval = [TimeSpan]::FromSeconds($Seconds)
    $bubbleTimer.Start()
}

function Update-Pet {
    param([switch]$Announce)
    $now = [DateTimeOffset]::Now
    try {
        if (((Get-Date) - $script:LastCleanup).TotalMinutes -gt 10) {
            $script:LastCleanup = Get-Date
            Remove-OldSnapshots
        }
        $script:Snapshot = Get-LatestSnapshot
        $new = Get-PetState -Snapshot $script:Snapshot -Now $now
    } catch {
        Write-PetLog ('更新狀態失敗：' + $_.Exception.Message)
        $new = 'unknown'
    }
    $changed = $new -ne $script:State
    $script:State = $new
    if (-not $script:Poking -and (Get-Date) -ge $script:StickerUntil) { Set-Sprite $new }
    if (($changed -or $Announce) -and -not $script:Poking) {
        $line = Get-StateLine $new
        if ($new -eq 'unknown' -and $script:Snapshot -and (($now - $script:Snapshot.ObservedAt).TotalMinutes -le 30)) {
            $line = $line + "`n（等待下一次採樣）"
        }
        Show-Bubble $line 6
    }
}

# 說話時偶爾換貼圖（大約每 3 句換一次，4 秒後換回來）
$script:StickerUntil = [DateTime]::MinValue
$stickerTimer = New-Object System.Windows.Threading.DispatcherTimer
$stickerTimer.Interval = [TimeSpan]::FromSeconds(4)
$stickerTimer.add_Tick({
    try {
        $stickerTimer.Stop()
        if (-not $script:Poking) { Set-Sprite $script:State }
    } catch { Write-PetLog ('貼圖計時器錯誤：' + $_.Exception.Message) }
})

function Invoke-RandomSticker {
    $all = @($script:States + @($script:PokePool)) | Select-Object -Unique
    $cands = @($all | Where-Object { $_ -ne $script:State -and $script:Images[$_] })
    if ($cands.Count -eq 0) { return }
    Set-Sprite (Get-RandomItem $cands $script:LastPoke)
    $script:StickerUntil = (Get-Date).AddSeconds(4)
    $stickerTimer.Stop()
    $stickerTimer.Start()
}

# ---------- 自動說話：每 5 秒換一句傲嬌語錄 ----------
$script:TalkPath = Join-Path $PSScriptRoot 'talk.txt'
$script:TalkStamp = [DateTime]::MinValue
$script:Talk = @{}
$script:LastChat = ''
$script:CardUntil = [DateTime]::MinValue

function Update-Talk {
    try {
        if (Test-Path -LiteralPath $script:TalkPath) {
            $t = (Get-Item -LiteralPath $script:TalkPath).LastWriteTime
            if ($t -ne $script:TalkStamp) {
                $script:Talk = Read-TalkLines $script:TalkPath
                $script:TalkStamp = $t
            }
        }
    } catch { Write-PetLog ('讀取 talk.txt 失敗：' + $_.Exception.Message) }
}

$chatTimer = New-Object System.Windows.Threading.DispatcherTimer
$chatTimer.Interval = [TimeSpan]::FromSeconds(5)
$chatTimer.add_Tick({
    try {
        if (-not $script:Chatter -or $script:Poking -or (Get-Date) -lt $script:CardUntil) { return }
        Update-Talk
        $line = Get-ChatLine -Talk $script:Talk -State $script:State -Last $script:LastChat -Rng $script:Rng
        if ($line) {
            $script:LastChat = $line
            Show-Bubble $line 6
            if ($script:Rng.NextDouble() -lt 0.35) { Invoke-RandomSticker }
        }
    } catch { Write-PetLog ('自動說話錯誤：' + $_.Exception.Message) }
})

$pokeTimer = New-Object System.Windows.Threading.DispatcherTimer
$pokeTimer.Interval = [TimeSpan]::FromSeconds(3)
$pokeTimer.add_Tick({
    try {
        $pokeTimer.Stop()
        $script:Poking = $false
        Set-Sprite $script:State
    } catch { Write-PetLog ('poke 計時器錯誤：' + $_.Exception.Message) }
})

function New-Brush { param([string]$Hex) return (New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))) }

function New-Text {
    param([string]$Text, [double]$Size, [string]$Color = '#3A2A1A', [switch]$Bold, [switch]$Heavy)
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text
    $t.FontFamily = $script:Font
    $t.FontSize = $Size
    $t.Foreground = New-Brush $Color
    if ($Heavy) { $t.FontWeight = [System.Windows.FontWeights]::ExtraBold }
    elseif ($Bold) { $t.FontWeight = [System.Windows.FontWeights]::Bold }
    $t.TextWrapping = [System.Windows.TextWrapping]::Wrap
    return $t
}

# 圖形版額度卡：大字百分比 + 色條 + 一行小字
function New-CardVisual {
    param([string]$Header, $Snapshot)
    $now = [DateTimeOffset]::Now
    $barW = 220
    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Width = $barW
    $hd = New-Text $Header 15 -Bold
    $hd.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    [void]$panel.Children.Add($hd)
    if ($null -eq $Snapshot) {
        [void]$panel.Children.Add((New-Text "還沒有額度資料～`n在 Claude Code 送出一則訊息就會出現" 12 '#8A7764'))
        return $panel
    }
    foreach ($r in (Get-CardRows -Snapshot $Snapshot -Now $now)) {
        $top = New-Object System.Windows.Controls.DockPanel
        $top.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
        $lb = New-Text $r.Label 14 -Bold
        $lb.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom
        if ($null -ne $r.Percent) { $pc = New-Text (Format-Pct $r.Percent) 22 -Heavy }
        else { $pc = New-Text $r.Note 15 '#9A8A78' -Bold }
        $pc.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
        [System.Windows.Controls.DockPanel]::SetDock($pc, [System.Windows.Controls.Dock]::Right)
        [void]$top.Children.Add($pc)
        [void]$top.Children.Add($lb)
        [void]$panel.Children.Add($top)

        $track = New-Object System.Windows.Controls.Border
        $track.Height = 10
        $track.CornerRadius = New-Object System.Windows.CornerRadius(5)
        $track.Background = New-Brush '#EADFCF'
        $track.Margin = New-Object System.Windows.Thickness(0, 4, 0, 2)
        if ($null -ne $r.Percent) {
            $fill = New-Object System.Windows.Controls.Border
            $fill.CornerRadius = New-Object System.Windows.CornerRadius(5)
            $fill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
            $fill.Width = [math]::Max(0, [math]::Min($barW, $barW * $r.Percent / 100))
            $fill.Background = New-Brush (Get-LevelColor $r.Percent $r.IsContext)
            $track.Child = $fill
        }
        [void]$panel.Children.Add($track)
        if ($null -ne $r.Percent -and $r.Note) { [void]$panel.Children.Add((New-Text $r.Note 12 '#8A7764')) }
    }
    $line = New-Object System.Windows.Controls.Border
    $line.BorderBrush = New-Brush '#E3D3BD'
    $line.BorderThickness = New-Object System.Windows.Thickness(0, 1, 0, 0)
    $line.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
    $line.Padding = New-Object System.Windows.Thickness(0, 4, 0, 0)
    $line.Child = New-Text (Get-CardFooter -Snapshot $Snapshot -Now $now) 12 '#8A7764'
    [void]$panel.Children.Add($line)
    return $panel
}

function Get-RandomItem {
    param([array]$Items, [string]$Not)
    $pool = @($Items | Where-Object { $_ -ne $Not })
    if ($pool.Count -eq 0) { $pool = $Items }
    return $pool[$script:Rng.Next($pool.Count)]
}

# 戳一下：小跳一下 + 隨機換貼圖（不跟上一次、也不跟目前表情重複）+ 圖形版額度卡
function Invoke-Hop {
    try {
        $tt = New-Object System.Windows.Media.TranslateTransform
        $img.RenderTransform = $tt
        $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
        $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(450))
        foreach ($kf in @(@(0, 0), @(130, -14), @(270, 0), @(360, -4), @(450, 0))) {
            [void]$a.KeyFrames.Add((New-Object System.Windows.Media.Animation.EasingDoubleKeyFrame($kf[1], [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($kf[0])))))
        }
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $a)
    } catch { Write-PetLog ('跳動動畫錯誤：' + $_.Exception.Message) }
}

function Invoke-Poke {
    try { $script:Snapshot = Get-LatestSnapshot; $script:State = Get-PetState -Snapshot $script:Snapshot } catch { Write-PetLog ('讀取快照失敗：' + $_.Exception.Message) }
    $script:Poking = $true
    $script:CardUntil = (Get-Date).AddSeconds(10)
    $candidates = @($script:PokePool | Where-Object { $_ -ne $script:State -and $script:Images[$_] })
    if ($candidates.Count -eq 0) { $candidates = @('poked') }
    $pick = Get-RandomItem $candidates $script:LastPoke
    $script:LastPoke = $pick
    Set-Sprite $pick
    Invoke-Hop
    try {
        $bubble.Child = New-CardVisual -Header (Get-RandomItem $script:PokeLines '') -Snapshot $script:Snapshot
        $bubble.Visibility = [System.Windows.Visibility]::Visible
        $bubbleTimer.Stop()
        $bubbleTimer.Interval = [TimeSpan]::FromSeconds(10)
        $bubbleTimer.Start()
    } catch {
        Write-PetLog ('額度卡錯誤：' + $_.Exception.Message)
        Show-Bubble ((Get-StateLine 'poked') + "`n`n" + (Format-Card -Snapshot $script:Snapshot)) 10
    }
    $pokeTimer.Stop()
    $pokeTimer.Start()
}

# ---------- 位置（記住左邊與底邊，泡泡出現時角色不會跳動） ----------
function Save-Position {
    try {
        Update-PetSettings @{ left = [math]::Round($win.Left, 1); bottom = [math]::Round($win.Top + $win.ActualHeight, 1); size = $script:SizeName; topmost = [bool]$win.Topmost; chatter = [bool]$script:Chatter }
    } catch { Write-PetLog ('儲存位置失敗：' + $_.Exception.Message) }
}

function Test-PointOnScreen {
    param([double]$X, [double]$Y)
    # 同時用「換算成實際像素」和「不換算」兩種方式檢查，避免 DPI 設定不同時誤判
    $pts = @()
    try {
        $src = [System.Windows.PresentationSource]::FromVisual($win)
        if ($src -and $src.CompositionTarget) {
            $m = $src.CompositionTarget.TransformToDevice
            $pts += New-Object System.Drawing.Point([int]($X * $m.M11), [int]($Y * $m.M22))
        }
    } catch { }
    $pts += New-Object System.Drawing.Point([int]$X, [int]$Y)
    foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
        foreach ($pt in $pts) { if ($scr.WorkingArea.Contains($pt)) { return $true } }
    }
    return $false
}

function Move-ToDefault {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $win.Left = $wa.Right - $win.ActualWidth - 16
    $win.Top = $wa.Bottom - $win.ActualHeight - 16
}

function Restore-Position {
    $h = $win.ActualHeight
    if ($null -ne $script:SavedLeft -and $null -ne $script:SavedBottom) {
        $left = [double]$script:SavedLeft
        $top = [double]$script:SavedBottom - $h
        # 用角色圖片的中心點檢查是否還在某個螢幕上
        $cx = $left + $win.ActualWidth / 2
        $cy = $top + $h - $img.ActualHeight / 2
        if (Test-PointOnScreen $cx $cy) {
            $win.Left = $left
            $win.Top = $top
            return
        }
        Write-PetLog '記住的位置不在任何螢幕上，移回主螢幕右下角'
    }
    Move-ToDefault
}

$win.add_SizeChanged({
    param($s, $e)
    try {
        if ($script:Ready -and $e.HeightChanged -and $e.PreviousSize.Height -gt 0) {
            $win.Top = $win.Top - ($e.NewSize.Height - $e.PreviousSize.Height)
        }
    } catch { Write-PetLog ('SizeChanged 錯誤：' + $_.Exception.Message) }
})

# ---------- 滑鼠：按住拖曳、單擊戳一下 ----------
$img.add_MouseLeftButtonDown({
    param($s, $e)
    try {
        $x0 = $win.Left; $y0 = $win.Top
        try { $win.DragMove() } catch { }
        if ([math]::Abs($win.Left - $x0) -lt 3 -and [math]::Abs($win.Top - $y0) -lt 3) { Invoke-Poke }
        else { Save-Position }
    } catch { Write-PetLog ('滑鼠事件錯誤：' + $_.Exception.Message) }
})
$bubble.add_MouseLeftButtonDown({
    param($s, $e)
    try { $win.DragMove(); Save-Position } catch { }
})

# ---------- 右鍵選單 ----------
$menu = New-Object System.Windows.Controls.ContextMenu

$miReload = New-Object System.Windows.Controls.MenuItem
$miReload.Header = '重新讀取'
$miReload.add_Click({ try { Update-Pet -Announce } catch { Write-PetLog ('重新讀取錯誤：' + $_.Exception.Message) } })

$miTop = New-Object System.Windows.Controls.MenuItem
$miTop.Header = '置頂'
$miTop.IsCheckable = $true
$miTop.IsChecked = $script:Topmost
$miTop.add_Click({ try { $win.Topmost = $miTop.IsChecked; Save-Position } catch { Write-PetLog ('置頂切換錯誤：' + $_.Exception.Message) } })

$miChat = New-Object System.Windows.Controls.MenuItem
$miChat.Header = '自動說話'
$miChat.IsCheckable = $true
$miChat.IsChecked = $script:Chatter
$miChat.add_Click({ try { $script:Chatter = $miChat.IsChecked; Save-Position } catch { Write-PetLog ('自動說話切換錯誤：' + $_.Exception.Message) } })

$miAuto = New-Object System.Windows.Controls.MenuItem
$miAuto.Header = '開機自動出現'
$miAuto.IsCheckable = $true
try { $miAuto.IsChecked = Test-Autostart } catch { $miAuto.IsChecked = $false }
$miAuto.add_Click({
    try {
        Set-Autostart -Enable $miAuto.IsChecked -PetScript $script:PetScriptPath
        Show-Bubble $(if ($miAuto.IsChecked) { '好啦…以後開機我就自動來上班。' } else { '哼，不要我自動出現就算了。' }) 5
    } catch {
        Write-PetLog ('開機自動出現設定失敗：' + $_.Exception.Message)
        $miAuto.IsChecked = $false
        Show-Bubble '設定失敗了…看一下 log.txt 吧。' 5
    }
})

$miSize = New-Object System.Windows.Controls.MenuItem
$miSize.Header = '縮放'
$script:SizeItems = @{}
foreach ($pair in @(@('small', '小'), @('medium', '中'), @('large', '大'))) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $pair[1]
    $mi.Tag = $pair[0]
    $mi.IsCheckable = $true
    $mi.IsChecked = ($pair[0] -eq $script:SizeName)
    $mi.add_Click({
        param($s, $e)
        try {
            $script:SizeName = [string]$s.Tag
            foreach ($k in $script:SizeItems.Keys) { $script:SizeItems[$k].IsChecked = ($k -eq $script:SizeName) }
            $bottom = $win.Top + $win.ActualHeight
            $centerX = $win.Left + $win.ActualWidth / 2
            $script:Ready = $false
            $img.Height = $script:Sizes[$script:SizeName]
            $win.Width = Get-WindowWidth
            $win.UpdateLayout()
            $win.Left = $centerX - $win.ActualWidth / 2
            $win.Top = $bottom - $win.ActualHeight
            $script:Ready = $true
            Save-Position
        } catch { Write-PetLog ('縮放錯誤：' + $_.Exception.Message) }
    })
    $script:SizeItems[$pair[0]] = $mi
    [void]$miSize.Items.Add($mi)
}

$miExit = New-Object System.Windows.Controls.MenuItem
$miExit.Header = '結束'
$miExit.add_Click({ try { $win.Close() } catch { } })

[void]$menu.Items.Add($miReload)
[void]$menu.Items.Add($miTop)
[void]$menu.Items.Add($miChat)
[void]$menu.Items.Add($miAuto)
[void]$menu.Items.Add($miSize)
[void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$menu.Items.Add($miExit)
$win.ContextMenu = $menu

# ---------- 計時器：每 5 秒看一次快照（比要求的 30 秒更快） ----------
$tick = New-Object System.Windows.Threading.DispatcherTimer
$tick.Interval = [TimeSpan]::FromSeconds(5)
$tick.add_Tick({ try { Update-Pet } catch { Write-PetLog ('定時更新錯誤：' + $_.Exception.Message) } })

$startTimer = New-Object System.Windows.Threading.DispatcherTimer
$startTimer.Interval = [TimeSpan]::FromSeconds(3)
$startTimer.add_Tick({
    try {
        $startTimer.Stop()
        Update-Pet -Announce
        $tick.Start()
        Update-Talk
        $chatTimer.Start()
    } catch { Write-PetLog ('啟動更新錯誤：' + $_.Exception.Message) }
})

$win.add_Loaded({
    try {
        Set-Sprite 'idle'
        $win.UpdateLayout()
        Restore-Position
        $script:Ready = $true
        Show-Bubble (Get-StateLine 'idle') 4
        $startTimer.Start()
    } catch {
        Write-PetLog ('視窗初始化錯誤：' + $_.Exception.Message)
        try { Move-ToDefault; $script:Ready = $true } catch { }
    }
})

$win.add_Closing({ try { Save-Position } catch { } })

# 例外不能讓視窗閃退：記到 log、顯示 unknown
$win.Dispatcher.add_UnhandledException({
    param($s, $e)
    try {
        Write-PetLog ('未處理的錯誤：' + $e.Exception.ToString())
        $e.Handled = $true
        $script:State = 'unknown'
        if (-not $script:Poking) { Set-Sprite 'unknown' }
    } catch { }
})

Set-Sprite 'idle'
try {
    [void]$win.ShowDialog()
} catch {
    Write-PetLog ('視窗意外結束：' + $_.Exception.ToString())
} finally {
    Write-PetLog '桌寵結束'
    try { $script:Mutex.ReleaseMutex() } catch { }
    $script:Mutex.Dispose()
}
