# cc 桌寵本體：透明 WPF 小視窗
# 只讀本機快照（%USERPROFILE%\.cc-pet\snapshots），不連網。

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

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

# ---------- 設定 ----------
$cfg = Read-PetSettings
$script:SizeName = if ($cfg['size'] -and $script:Sizes.ContainsKey([string]$cfg['size'])) { [string]$cfg['size'] } else { 'medium' }
$script:Topmost = if ($null -ne $cfg['topmost']) { [bool]$cfg['topmost'] } else { $true }
$script:SavedLeft = $cfg['left']
$script:SavedBottom = $cfg['bottom']

# ---------- 視窗 ----------
function Get-WindowWidth { return [math]::Max(250, [math]::Ceiling($script:Sizes[$script:SizeName] * 1.35)) }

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
$bubble.CornerRadius = New-Object System.Windows.CornerRadius(12)
$bubble.Background = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(245, 255, 251, 243))
$bubble.BorderBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb(240, 138, 36))
$bubble.BorderThickness = New-Object System.Windows.Thickness(2)
$bubble.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
$bubble.Margin = New-Object System.Windows.Thickness(4, 4, 4, 4)
$bubble.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
$bubble.Visibility = [System.Windows.Visibility]::Collapsed

$bubbleText = New-Object System.Windows.Controls.TextBlock
$bubbleText.TextWrapping = [System.Windows.TextWrapping]::Wrap
$bubbleText.FontFamily = New-Object System.Windows.Media.FontFamily('Microsoft JhengHei UI, Microsoft JhengHei, Segoe UI')
$bubbleText.FontSize = 13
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
    $bubbleText.MaxWidth = (Get-WindowWidth) - 32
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
    if (-not $script:Poking) { Set-Sprite $new }
    if (($changed -or $Announce) -and -not $script:Poking) {
        $line = Get-StateLine $new
        if ($new -eq 'unknown' -and $script:Snapshot -and (($now - $script:Snapshot.ObservedAt).TotalMinutes -le 30)) {
            $line = $line + "`n（等待下一次採樣）"
        }
        Show-Bubble $line 6
    }
}

$pokeTimer = New-Object System.Windows.Threading.DispatcherTimer
$pokeTimer.Interval = [TimeSpan]::FromSeconds(3)
$pokeTimer.add_Tick({
    try {
        $pokeTimer.Stop()
        $script:Poking = $false
        Set-Sprite $script:State
    } catch { Write-PetLog ('poke 計時器錯誤：' + $_.Exception.Message) }
})

function Invoke-Poke {
    try { $script:Snapshot = Get-LatestSnapshot; $script:State = Get-PetState -Snapshot $script:Snapshot } catch { Write-PetLog ('讀取快照失敗：' + $_.Exception.Message) }
    $script:Poking = $true
    Set-Sprite 'poked'
    $card = (Get-StateLine 'poked') + "`n`n" + (Format-Card -Snapshot $script:Snapshot)
    Show-Bubble $card 10
    $pokeTimer.Stop()
    $pokeTimer.Start()
}

# ---------- 位置（記住左邊與底邊，泡泡出現時角色不會跳動） ----------
function Save-Position {
    try {
        Update-PetSettings @{ left = [math]::Round($win.Left, 1); bottom = [math]::Round($win.Top + $win.ActualHeight, 1); size = $script:SizeName; topmost = [bool]$win.Topmost }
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
