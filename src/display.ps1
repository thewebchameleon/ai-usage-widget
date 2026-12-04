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
    @{ Name=$name; Row=$row; SignedOut=$null; Discard=$false; AccountAction=$null; AccountProcess=$null; AccountMessage=$null
       Status=$row.FindName('Status'); Cells=$cells; Sample=$null; Error=$null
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
        $enabled = [bool]$script:Cfg["enable$($state.Name)"]
        $state.Row.Visibility = if ($enabled) { 'Visible' } else { 'Collapsed' }
        if (-not $enabled) { continue }
        $sample = $state.Sample
        $old = $sample -and ((Get-Date) - $sample.At).TotalSeconds -gt [math]::Max(300,2*$script:Cfg.usageIntervalSeconds)
        $stale = $old -or [bool]$state.Error
        if ($sample) {
            $stamp = $sample.At.ToString('HH:mm')
            if ($sample.At.Date -ne (Get-Date).Date) { $stamp = $sample.At.ToString('dd MMM HH:mm') }
            $prefix = if ($stale) { L 'Старые данные' 'Stale' } elseif ($sample.Source -eq 'Claude Desktop') { L 'Снимок' 'Snapshot' } else { L 'Обновлено' 'Updated' }
            $state.Status.Text = "$prefix $stamp"
            $state.Status.ToolTip = (@($sample.Source,$sample.At.ToString('f'),$state.Error) -ne $null) -join [Environment]::NewLine
        } elseif ($state.AccountAction) {
            $state.Status.Text = if ($state.AccountAction -eq 'Login') { L 'Вход…' 'Signing in…' } else { L 'Выход…' 'Signing out…' }
            $state.Status.ToolTip = $null
        } elseif ($state.SignedOut) {
            $state.Status.Text = L 'Вход не выполнен' 'Signed out'
            $state.Status.ToolTip = $state.Error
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
        $summary = if ($state.SignedOut -and -not $state.AccountAction) { L 'Нет входа' 'Signed out' } else { $parts -join ' / ' }
        $lines += "$($state.Name)$marker  $summary"
    }
    if ($null -eq $peak) { Set-TrayIcon '–' $Palette.dead.Drawing }
    else { Set-TrayIcon ('{0:0}' -f $peak) $Palette[(Get-Level $peak)].Drawing }
    $UI.NoProviders.Text = L 'Включите провайдера в настройках.' 'Enable a provider in Settings.'
    $UI.NoProviders.Visibility = if ($lines.Count) { 'Collapsed' } else { 'Visible' }
    $notify.Text = if ($lines.Count) { (@((L '5ч / неделя' '5h / week')) + $lines) -join [Environment]::NewLine } else { $UI.NoProviders.Text }
    Set-MascotMood @() @{session=$peak}
}

function Request-Refresh {
    foreach ($state in $script:Providers.Values) { $state.Next = [datetime]::MinValue }
}

function Reset-ProviderRead($state) {
    if ($state.Pending -and -not $state.Discard) {
        $state.Discard = $true
        [void]$state.Worker.BeginStop($null,$null)
    }
    $state.Sample = $null
    $state.Error = $null
    $state.Next = [datetime]::MinValue
}

function Confirm-ProviderLogout([string]$name) {
    if ($script:Preview) { return $false }
    $message = (L 'Выйти из {0} CLI? Это также завершит сеанс CLI в терминале Windows.' 'Sign out of {0} CLI? This signs out the CLI used by your Windows terminal as well.') -f $name
    return [Windows.MessageBox]::Show($setWin,$message,"$name CLI",'YesNo','Warning','No') -eq 'Yes'
}

function Mark-ClaudeAccountChange($state) {
    if ($state.Name -ne 'Claude') { return }
    $script:Cfg.claudeDesktopAfter = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    try { Save-Config $script:Cfg } catch { Write-WidgetLog 'account preference' $_ }
}

function Invoke-ProviderAccountAction($state, [ValidateSet('Login','Logout')]$action) {
    if ($state.AccountProcess -or $null -eq $state.SignedOut -or ($action -eq 'Login') -ne $state.SignedOut) { return }
    if ($action -eq 'Logout' -and -not (Confirm-ProviderLogout $state.Name)) { return }
    try {
        $state.AccountProcess = Start-ProviderAccountProcess $state.Name $action
        $state.AccountAction = $action
        $state.AccountMessage = $null
        Reset-ProviderRead $state
        Mark-ClaudeAccountChange $state
    } catch { $state.AccountMessage = $_.Exception.Message }
    $script:SetKey = $null
    Update-Settings
    Update-UsageDisplay
}

function Complete-ProviderAccountAction($state) {
    $process = $state.AccountProcess
    if ($process.ExitCode -eq 0) {
        Mark-ClaudeAccountChange $state
        $state.SignedOut = $state.AccountAction -eq 'Logout'
        $state.AccountMessage = if ($state.SignedOut) { L 'Вход не выполнен' 'Signed out' } else { L 'Вход выполнен' 'Signed in' }
    } else {
        $state.AccountMessage = (L 'Действие не завершено (код {0}). Попробуйте снова.' 'Account action did not complete (exit {0}). Please try again.') -f $process.ExitCode
    }
    $process.Dispose()
    $state.AccountProcess = $null
    $state.AccountAction = $null
    $state.Next = [datetime]::MinValue
    $script:SetKey = $null
    Update-Settings
}

function Update-Widget {
    $changed = $false
    foreach ($state in $script:Providers.Values) {
        $enabled = [bool]$script:Cfg["enable$($state.Name)"]
        if ($state.AccountProcess -and $state.AccountProcess.HasExited) {
            Complete-ProviderAccountAction $state
            $changed = $true
        }
        if ($state.Pending -and $state.Pending.IsCompleted) {
            try {
                $result = $state.Worker.EndInvoke($state.Pending)
                if ($state.Discard) { continue }
                if ($state.Worker.HadErrors) { throw $state.Worker.Streams.Error[0] }
                $new = $result[0]
                if (-not $new) { throw 'No sample returned.' }
                if ($new.SignedOut -and -not $state.SignedOut) { Mark-ClaudeAccountChange $state }
                if ($state.SignedOut -ne [bool]$new.SignedOut) { $state.AccountMessage = $null }
                $state.SignedOut = [bool]$new.SignedOut
                if ($state.SignedOut) {
                    $state.Sample = $null
                    $state.Error = $null
                } else {
                    if ($new.UsageError) { $state.Error = $new.UsageError; continue }
                    if ($state.Sample -and $new.At -lt $state.Sample.At) {
                        $state.Error = 'Latest available snapshot predates the displayed sample.'
                        continue
                    }
                    $state.Sample = $new
                    $state.Error = $null
                }
            } catch {
                if (-not $state.Discard) {
                    $state.SignedOut = $null
                    $state.AccountMessage = $null
                    $state.Error = $_.Exception.Message
                }
            }
            finally {
                $state.Worker.Dispose()
                $state.Worker = $null
                $state.Pending = $null
                $state.Next = if ($state.Discard) { [datetime]::MinValue } else { (Get-Date).AddSeconds($script:Cfg.usageIntervalSeconds) }
                $state.Discard = $false
                $changed = $true
            }
        }
        if ($enabled -and -not $state.AccountProcess -and -not $script:Preview -and -not $state.Pending -and (Get-Date) -ge $state.Next) {
            $worker = [PowerShell]::Create()
            [void]$worker.AddScript('param($file,$provider,$after) . $file; Read-WidgetProvider $provider $after').AddArgument((Join-Path $PSScriptRoot 'providers.ps1')).AddArgument($state.Name).AddArgument($script:Cfg.claudeDesktopAfter)
            $state.Worker = $worker
            $state.Pending = $worker.BeginInvoke()
        }
    }
    if ($changed -and $script:SetTab -eq 'data') { Update-Settings }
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
