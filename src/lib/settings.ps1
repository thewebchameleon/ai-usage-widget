function L([string]$ru,[string]$en) { if ((Get-Lang) -eq 'ru') { return $ru }; return $en }
function Apply-Settings {
    Set-Theme; Set-Skin; Set-Scale ([double]$script:Cfg.scale)
    $win.Topmost=[bool]$script:Cfg.topmost; $win.Opacity=[double]$script:Cfg.opacity
    $UI.BtnSettings.ToolTip=L 'Настройки' 'Settings'
    $UI.BtnHide.ToolTip=L 'Скрыть в трей' 'Minimize to tray'
    $UI.BtnExit.ToolTip=L 'Выход' 'Exit'
    $UI.Mascot.ContextMenu=New-MascotMenu; $UI.Sky.ContextMenu=$UI.Mascot.ContextMenu
    Sync-Mascot
    Update-UsageDisplay
    Build-TrayMenu
    Update-Settings
}

# The Startup shortcut is the preference. Preview windows use an isolated folder.
$startupFolder = if ($script:Preview) { $script:DataRoot } else { [Environment]::GetFolderPath('Startup','DoNotVerify') }
$script:StartupLink = Join-Path $startupFolder 'AI Usage Widget.lnk'

function Set-WidgetStartup([bool]$enabled) {
    if (-not $enabled) {
        [IO.File]::Delete($script:StartupLink)
        return
    }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:StartupLink))
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($script:StartupLink)
    $shortcut.TargetPath = Join-Path ([Environment]::SystemDirectory) 'wscript.exe'
    $shortcut.Arguments = '"' + (Join-Path $script:Root 'start-widget.vbs') + '"'
    $shortcut.WorkingDirectory = $script:Root
    $shortcut.Save()
}

# The original tabbed settings shell and controls, adapted to this widget.
$setMarkup=[xml](Convert-ThemeXaml (Get-Content (Join-Path $script:Root 'ui\settings.xaml') -Raw -Encoding UTF8))
$setWin=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $setMarkup))
Add-ThemeTo $setWin -Pattern
foreach ($n in @('SetTitle','SetHeader','SetClose','SetTabLook','SetTabWindow','SetTabData','SetScroll','SetPage','SetMore')) { $UI[$n]=$setWin.FindName($n) }
$Languages=[ordered]@{ru='Русский';en='English'}
$script:SetTab='look'
$script:SetKey=$null
$script:SettingsThemes=@{}
$UI.SetHeader.Add_MouseLeftButtonDown({ param($s,$e) if ($e.OriginalSource -ne $UI.SetClose) { $setWin.DragMove() } })
$UI.SetClose.Add_MouseLeftButtonDown({ param($s,$e) $e.Handled=$true; $setWin.Hide() })
$setWin.Add_KeyDown({ param($s,$e) if ($e.Key -eq 'Escape') { $setWin.Hide() } })
$setWin.Add_Closing({ param($s,$e) if (-not $script:Closing) { $e.Cancel=$true; $setWin.Hide() } })
foreach ($tabSpec in @(@('SetTabLook','look'),@('SetTabWindow','window'),@('SetTabData','data'))) {
    $UI[$tabSpec[0]].Tag=$tabSpec[1]
    $UI[$tabSpec[0]].Add_MouseLeftButtonDown({ param($s,$e) $e.Handled=$true; Set-SettingsTab $s.Tag })
}
$UI.SetMore.Add_MouseLeftButtonDown({
    param($s,$e) $e.Handled=$true
    if (-not (Test-Path $script:ConfigPath)) { Save-Config $script:Cfg }
    Start-Process notepad.exe -ArgumentList ('"'+$script:ConfigPath+'"')
})
function Set-Setting([string]$key,$value) {
    $script:Cfg[$key]=$value
    Save-Config $script:Cfg
    if ($key -in 'enableClaude','enableCodex') { Reset-ProviderRead $script:Providers[$key.Substring(6)] }
    Apply-Settings
}
function Set-SettingsTab([string]$tab) {
    $script:SetTab=$tab
    Update-Settings
    $UI.SetScroll.ScrollToTop()
}
function Add-SetWindowPage($p) {
    $scaleRow=New-SetStepper (T 'set.size') ('{0:N0}%' -f (100*[double]$script:Cfg.scale)) {
        param($s,$e) $e.Handled=$true
        Set-Setting 'scale' ([math]::Max(0.6,[math]::Round([double]$script:Cfg.scale-0.1,2)))
    } {
        param($s,$e) $e.Handled=$true
        Set-Setting 'scale' ([math]::Min(4.0,[math]::Round([double]$script:Cfg.scale+0.1,2)))
    }
    $script:SettingScaleMinus=$scaleRow.Children[1].Children[0]
    $script:SettingScalePlus=$scaleRow.Children[1].Children[2]
    [void]$p.Children.Add($scaleRow)
    [void]$p.Children.Add((New-SetStepper (T 'set.opacity') ('{0:N0}%' -f (100*[double]$script:Cfg.opacity)) {
        param($s,$e) $e.Handled=$true
        Set-Setting 'opacity' ([math]::Max(0.3,[math]::Round([double]$script:Cfg.opacity-0.05,2)))
    } {
        param($s,$e) $e.Handled=$true
        Set-Setting 'opacity' ([math]::Min(1.0,[math]::Round([double]$script:Cfg.opacity+0.05,2)))
    }))
    [void]$p.Children.Add((New-SetToggle 'topmost' (T 'set.topmost')))
    $startupSwitch = New-SetSwitch (T 'set.startWithWindows') ([IO.File]::Exists($script:StartupLink)) '' 'startWithWindows' {
        param($s,$e)
        $e.Handled = $true
        try {
            Set-WidgetStartup (-not [IO.File]::Exists($script:StartupLink))
        } catch {
            [void][Windows.MessageBox]::Show($setWin,$_.Exception.Message,(T 'set.startWithWindows'),'OK','Error')
        }
        Update-Settings
    }
    [void]$p.Children.Add($startupSwitch)
    [void]$p.Children.Add((New-SetHeader (T 'set.mascot')))
    foreach ($key in @('showMascot','showSky')) {
        [void]$p.Children.Add((New-SetToggle $key (T "set.$key")))
    }
}
function Add-SetDataPage($p) {
    [void]$p.Children.Add((New-SetHeader (L 'Провайдеры' 'Providers')))
    foreach ($state in $script:Providers.Values) {
        $name = $state.Name
        [void]$p.Children.Add((New-SetToggle "enable$name" $name))
        $actions = New-Object Windows.Controls.WrapPanel
        $actions.Margin = '0,0,0,8'
        if ($null -ne $state.SignedOut -and -not $state.AccountProcess) {
            $action = if ($state.SignedOut) { 'Login' } else { 'Logout' }
            $label = if ($action -eq 'Login') { (L 'Войти в {0} CLI' 'Sign in to {0} CLI') -f $name } else { (L 'Выйти из {0} CLI' 'Sign out of {0} CLI') -f $name }
            $button = New-ListChip $label $false @{Name=$name; Action=$action} {
                param($sender,$event)
                $event.Handled = $true
                Invoke-ProviderAccountAction $script:Providers[$sender.Tag.Name] $sender.Tag.Action
            }
            [void]$actions.Children.Add($button)
        }
        [void]$p.Children.Add($actions)
        if ($state.AccountAction) {
            $message = if ($state.AccountAction -eq 'Login') { L 'Завершите вход в окне CLI.' 'Complete sign-in in the CLI window.' } else { L 'Выход…' 'Signing out…' }
            [void]$p.Children.Add((New-PanelText $message))
        } elseif ($state.AccountMessage) {
            [void]$p.Children.Add((New-PanelText $state.AccountMessage))
        } elseif ($null -eq $state.SignedOut) {
            $message = if (-not $script:Cfg["enable$name"]) { L 'Включите провайдера для проверки входа.' 'Enable this provider to check sign-in.' }
                elseif ($state.Error) { L 'Не удалось проверить вход.' 'Sign-in status unavailable.' }
                else { L 'Проверка входа…' 'Checking sign-in…' }
            [void]$p.Children.Add((New-PanelText $message))
        }
    }
    [void]$p.Children.Add((New-SetHeader (L 'Обновление лимитов' 'Quota refresh')))
    $choices=New-Object Windows.Controls.WrapPanel
    foreach ($seconds in @(30,60,120,300)) {
        [void]$choices.Children.Add((New-ListChip (('{0} ' -f $seconds)+(L 'сек' 'sec')) ($script:Cfg.usageIntervalSeconds -eq $seconds) $seconds {
            param($s,$e) $e.Handled=$true
            Set-Setting 'usageIntervalSeconds' ([double]$s.Tag)
            Request-Refresh
        }))
    }
    [void]$p.Children.Add($choices)
    [void]$p.Children.Add((New-SetHeader (L 'Пороги предупреждений' 'Warning thresholds')))
    $text=(L 'Жёлтый: {0}% · красный: {1}%' 'Yellow: {0}% · red: {1}%') -f $script:Cfg.warnPercent,$script:Cfg.critPercent
    [void]$p.Children.Add((New-PanelText $text))
}
function Update-Settings {
    if (-not $setWin -or -not $setWin.IsVisible) { return }
    $setWin.Topmost=$win.Topmost
    $settingsScale = $setWin.Content.LayoutTransform.ScaleY
    $UI.SetScroll.MaxHeight=[math]::Max(120.0,[math]::Min(460.0,[Windows.SystemParameters]::WorkArea.Height / $settingsScale - 100))
    $accounts = @($script:Providers.Values | ForEach-Object { "$($_.SignedOut):$([bool]$_.Error)" }) -join '|'
    $key="$script:SetTab|$accounts|$([IO.File]::Exists($script:StartupLink))|$($script:Cfg | ConvertTo-Json -Compress)"
    if ($key -eq $script:SetKey) { return }
    $script:SetKey=$key
    $UI.SetTitle.Text=(T 'set.title')+' · AI Usage'
    $UI.SetMore.Text=L 'Остальные настройки — в config.json ↗' 'More settings in config.json ↗'
    foreach ($spec in @(@('SetTabLook','look',(T 'set.tabLook')),@('SetTabWindow','window',(T 'set.tabWindow')),@('SetTabData','data',(L 'Данные' 'Data')))) {
        $tab=$UI[$spec[0]]; $tab.Text=$spec[2]
        $active=$spec[1] -eq $script:SetTab
        $tab.Foreground=New-Brush $(if ($active) { '#FFF4F4F5' } else { '#FF6B7280' })
        if ($active) { $tab.TextDecorations=[Windows.TextDecorations]::Underline } else { $tab.TextDecorations=$null }
    }
    $UI.SetPage.Children.Clear()
    switch ($script:SetTab) {
        look { $script:SettingsThemes=@{}; Add-SetLookPage $UI.SetPage }
        window { Add-SetWindowPage $UI.SetPage }
        data { Add-SetDataPage $UI.SetPage }
    }
}
function Invoke-SettingsClick($element) {
    $event=[Windows.Input.MouseButtonEventArgs]::new([Windows.Input.Mouse]::PrimaryDevice,0,[Windows.Input.MouseButton]::Left)
    $event.RoutedEvent=[Windows.UIElement]::MouseLeftButtonDownEvent
    $element.RaiseEvent($event)
}
function Show-Settings {
    param([switch]$SmokeTest,[Nullable[double]]$SmokeScale,[string]$SmokeTheme,[string]$SmokeScreenshot)
    $setWin.Owner=$win
    $setWin.Show(); Update-Settings; $setWin.UpdateLayout()
    $area=[Windows.SystemParameters]::WorkArea
    $setWin.Left=[math]::Max($area.Left,[math]::Min($area.Right-$setWin.ActualWidth,$win.Left-$setWin.ActualWidth+10))
    $setWin.Top=[math]::Max($area.Top,[math]::Min($area.Bottom-$setWin.ActualHeight,$win.Top))
    [void]$setWin.Activate()
    if (-not $SmokeTest) { return }
    Set-SettingsTab 'look'
    foreach ($candidate in @('auto')+@($Themes.Keys)) {
        if (-not $script:SettingsThemes.ContainsKey($candidate)) { throw "Missing theme chip: $candidate" }
    }
    if ($SmokeTheme) { Invoke-SettingsClick $script:SettingsThemes[$SmokeTheme] }
    Set-SettingsTab 'window'
    if ($null -ne $SmokeScale) { Set-Setting 'scale' ([double]$SmokeScale) }
    $setWin.UpdateLayout()
    $settingsSize=$setWin.RenderSize
    $settingsOpacity=$setWin.Opacity
    $before=[double]$script:Cfg.scale
    Invoke-SettingsClick $script:SettingScaleMinus
    if ($script:Cfg.scale -ne [math]::Max(0.6,[math]::Round($before-0.1,2))) { throw 'Scale minus control failed' }
    $originalOpacity=$script:Cfg.opacity
    Set-Setting 'opacity' 0.4
    $setWin.UpdateLayout()
    if ($setWin.RenderSize -ne $settingsSize -or $setWin.Opacity -ne $settingsOpacity -or $win.Opacity -ne 0.4) {
        throw 'Settings window changed size or opacity with the widget'
    }
    Set-Setting 'opacity' $originalOpacity
    Set-Setting 'scale' $before

    $win.UpdateLayout()
    $rowY=$UI.ProviderRows.TranslatePoint([Windows.Point]::new(0,0),$win).Y
    Set-Setting 'showMascot' $false
    $win.UpdateLayout()
    if ($UI.ProviderRows.TranslatePoint([Windows.Point]::new(0,0),$win).Y -ge $rowY -or $mascotTimer.IsEnabled) {
        throw 'Hidden mascot still occupies space or runs its animation'
    }
    Set-Setting 'showMascot' $true
    $win.UpdateLayout()
    if ($UI.ProviderRows.TranslatePoint([Windows.Point]::new(0,0),$win).Y -ne $rowY) { throw 'Mascot row was not restored' }

    $startupSwitch = $UI.SetPage.Children | Where-Object Tag -eq 'startWithWindows'
    Invoke-SettingsClick $startupSwitch
    if (-not [IO.File]::Exists($script:StartupLink)) { throw 'Startup shortcut was not created' }
    $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($script:StartupLink)
    if ($shortcut.Arguments -ne ('"' + (Join-Path $script:Root 'start-widget.vbs') + '"') -or
        $shortcut.TargetPath -ne (Join-Path ([Environment]::SystemDirectory) 'wscript.exe') -or $shortcut.WorkingDirectory -ne $script:Root) {
        throw 'Startup shortcut points to the wrong launcher'
    }
    $startupSwitch = $UI.SetPage.Children | Where-Object Tag -eq 'startWithWindows'
    Invoke-SettingsClick $startupSwitch
    if ([IO.File]::Exists($script:StartupLink)) { throw 'Startup shortcut was not removed' }
    Set-SettingsTab 'data'
    Set-SettingsTab 'look'
    if ($SmokeScreenshot) { Export-SettingsPreview $SmokeScreenshot }
    $setWin.Hide()
}
function Export-SettingsPreview([string]$path) {
    $setWin.UpdateLayout()
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int][math]::Ceiling($setWin.ActualWidth),[int][math]::Ceiling($setWin.ActualHeight),96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($setWin)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create($path)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}
