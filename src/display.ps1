function Read-Layout([string]$name) {
    $markup = Convert-ThemeXaml (Get-Content (Join-Path $script:Root "ui\$name.xaml") -Raw -Encoding UTF8)
    [Windows.Markup.XamlReader]::Parse($markup)
}

function New-ProviderState([string]$name) {
    $row = Read-Layout 'provider'
    $row.FindName('ProviderTitle').Text = $name
    $cells = @{}
    foreach ($key in 'Session','Week') {
        $cell = Read-Layout 'quota'
        $cells[$key] = @{}
        foreach ($control in 'Period','Usage','Meter','Reset','Countdown') {
            $cells[$key][$control] = $cell.FindName($control)
        }
        [void]$row.FindName('Windows').Children.Add($cell)
    }
    [void]$UI.ProviderRows.Children.Add($row)
    @{ Name=$name; Status=$row.FindName('Status'); Cells=$cells; Sample=$null; Error=$null
       Worker=$null; Pending=$null; Next=[datetime]::MinValue }
}

function Show-QuotaCell($cell, $window, [string]$key) {
    $cell.Period.Text = if ($key -eq 'Week') { L 'За неделю' 'Week used' } else { L 'За 5 часов' '5 hours used' }
    $cell.Meter.Value = 0
    $cell.Countdown.Text = ''
    $cell.Reset.ToolTip = $null
    $cell.Reset.Text = ''
    if (-not $window) {
        $cell.Usage.Text = '—'
        $cell.Usage.ToolTip = L 'Лимит не предоставлен' 'No reported limit for this window'
        return
    }
    $cell.Usage.ToolTip = $null
    $cell.Usage.Text = '{0:0.#}%' -f $window.Percent
    $cell.Meter.Foreground = New-Brush $Palette[(Get-Level $window.Percent)].Wpf
    $cell.Meter.Value = $window.Percent
    if ($window.Reset) {
        $cell.Reset.Text = (L 'Сброс ' 'Resets ') + (Format-ResetClock $window.Reset)
        $span = Format-Span $window.Reset
        $cell.Countdown.Text = if ($span) { (L 'через ' 'in ') + $span } else { L 'Ожидание обновления' 'Awaiting refresh' }
        $cell.Reset.ToolTip = $window.Reset.ToString('f')
    } elseif ($window.ResetLabel) {
        $cell.Reset.Text = (L 'Сброс ' 'Resets ') + $window.ResetLabel
        $cell.Reset.ToolTip = $window.ResetLabel
    } else {
        $cell.Reset.Text = L 'Время сброса неизвестно' 'Reset unavailable'
        $cell.Reset.ToolTip = $null
    }
}

function Update-UsageDisplay {
    $lines = @()
    $peak = $null
    foreach ($state in $script:Providers.Values) {
        $sample = $state.Sample
        $old = $sample -and ((Get-Date) - $sample.At).TotalSeconds -gt [math]::Max(300,2*$script:Cfg.usageIntervalSeconds)
        $stale = $old -or [bool]$state.Error
        if ($sample) {
            $stamp = $sample.At.ToString('HH:mm')
            if ($sample.At.Date -ne (Get-Date).Date) { $stamp = $sample.At.ToString('dd MMM HH:mm') }
            $prefix = if ($stale) { L 'Старые данные' 'Stale' } elseif ($sample.Source -eq 'Claude Desktop') { L 'Снимок' 'Snapshot' } else { L 'Обновлено' 'Updated' }
            $state.Status.Text = "$prefix $stamp"
            $state.Status.ToolTip = (@($sample.Source,$sample.At.ToString('f'),$state.Error) -ne $null) -join [Environment]::NewLine
        } elseif ($state.Error) {
            $state.Status.Text = L 'Нет данных' 'Unavailable'
            $state.Status.ToolTip = $state.Error
        } else {
            $state.Status.Text = L 'Загрузка…' 'Loading…'
            $state.Status.ToolTip = $null
        }
        $parts = foreach ($key in 'Session','Week') {
            $q = $sample.$key
            Show-QuotaCell $state.Cells[$key] $q $key
            if ($q) {
                if (-not $stale -and ($null -eq $peak -or $q.Percent -gt $peak)) { $peak = $q.Percent }
                '{0:0.#}%' -f $q.Percent
            } else { '—' }
        }
        $marker = if ($stale -and $sample) { '*' } else { '' }
        $lines += "$($state.Name)$marker  $($parts -join ' / ')"
    }
    if ($null -eq $peak) { Set-TrayIcon '–' $Palette.dead.Drawing }
    else { Set-TrayIcon ('{0:0}' -f $peak) $Palette[(Get-Level $peak)].Drawing }
    $notify.Text = (@((L '5ч / неделя' '5h / week')) + $lines) -join [Environment]::NewLine
    Set-MascotMood @() @{session=$peak}
}

function Request-Refresh {
    foreach ($state in $script:Providers.Values) { $state.Next = [datetime]::MinValue }
}

function Update-Widget {
    $changed = $false
    foreach ($state in $script:Providers.Values) {
        if ($state.Pending -and $state.Pending.IsCompleted) {
            try {
                $result = $state.Worker.EndInvoke($state.Pending)
                if ($state.Worker.HadErrors) { throw $state.Worker.Streams.Error[0] }
                $new = $result[0]
                if (-not $new) { throw 'No sample returned.' }
                if ($state.Sample -and $new.At -lt $state.Sample.At) {
                    $state.Error = 'Latest available snapshot predates the displayed sample.'
                } else {
                    $state.Sample = $new
                    $state.Error = $null
                }
            } catch { $state.Error = $_.Exception.Message }
            finally {
                $state.Worker.Dispose()
                $state.Worker = $null
                $state.Pending = $null
                $state.Next = (Get-Date).AddSeconds($script:Cfg.usageIntervalSeconds)
                $changed = $true
            }
        }
        if (-not $script:Preview -and -not $state.Pending -and (Get-Date) -ge $state.Next) {
            $worker = [PowerShell]::Create()
            [void]$worker.AddScript('param($file,$provider) . $file; Read-WidgetProvider $provider').AddArgument((Join-Path $PSScriptRoot 'providers.ps1')).AddArgument($state.Name)
            $state.Worker = $worker
            $state.Pending = $worker.BeginInvoke()
        }
    }
    if ($changed -or (Get-Date) -ge $script:NextDisplay) {
        Update-UsageDisplay
        $script:NextDisplay = (Get-Date).AddSeconds(10)
    }
}

function Export-WidgetPreview([string]$path) {
    $win.UpdateLayout()
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int][math]::Ceiling($win.ActualWidth),[int][math]::Ceiling($win.ActualHeight),96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($win)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create($path)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}
