#requires -Version 5.1
[CmdletBinding()]
param([switch]$Check, [switch]$SmokeTest, [string]$Screenshot, [string]$Theme)
$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'providers.ps1')
$script:Preview = [bool]($SmokeTest -or $Screenshot)
$script:DataRoot = Join-Path $env:LOCALAPPDATA 'AI Usage Widget'
if ($script:Preview) { $script:DataRoot = Join-Path $env:TEMP "ai-usage-widget-preview-$PID" }
$script:ConfigPath = Join-Path $script:DataRoot 'config.json'
[void][IO.Directory]::CreateDirectory($script:DataRoot)
function Write-WidgetLog($context,$record) {
    $message = '{0:s} {1} {2} {3}' -f (Get-Date),$context,$record.Exception.Message,$record.InvocationInfo.PositionMessage
    Add-Content -LiteralPath (Join-Path $script:DataRoot 'widget-error.log') -Value $message -Encoding UTF8
}
. (Join-Path $PSScriptRoot 'lib\config.ps1')
if ($Check) {
    $failed = $false
    foreach ($name in 'Claude','Codex') {
        if (-not $script:Cfg["enable$name"]) { continue }
        try {
            $sample = Read-WidgetProvider $name $script:Cfg.claudeDesktopAfter
            if ($sample.SignedOut) { Write-Warning "$name CLI is signed out."; continue }
            if ($sample.UsageError) { throw $sample.UsageError }
            foreach ($key in 'Session','Week') {
                $q = $sample.$key
                [pscustomobject]@{ Provider=$name; Period=$key; UsedPercent=$q.Percent; Reset=$(if ($q.Reset) { $q.Reset } else { $q.ResetLabel }); Source=$sample.Source; SampleTime=$sample.At }
            }
        } catch { Write-Warning "$name - $($_.Exception.Message)"; $failed = $true }
    }
    if ($failed) { throw 'One or more providers are unavailable.' }
    return
}
Add-Type -AssemblyName PresentationFramework,System.Drawing,System.Windows.Forms
Add-Type -Namespace Win32 -Name IconUtil -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool DestroyIcon(System.IntPtr handle);'
$name = 'Local\ai-usage-widget'
if ($script:Preview) { $name += "-preview-$PID" }
$created = $false
$mutex = New-Object Threading.Mutex($false,$name,[ref]$created)
if (-not $created) { $mutex.Dispose(); return }
try {
    foreach ($module in @('i18n','format','theme','window','mascot-activity','mascot','skins','mascot-step',
        'weather','sky','scene','space','ocean','christmas','halloween','cyberpunk','mario','mascot-menu',
        'settings-controls','settings','tray','position')) {
        . (Join-Path $PSScriptRoot "lib\$module.ps1")
    }
    . (Join-Path $PSScriptRoot 'display.ps1')
    $script:Providers = [ordered]@{}
    foreach ($provider in 'Claude','Codex') { $script:Providers[$provider] = New-ProviderState $provider }
    $script:NextDisplay = [datetime]::MinValue
    if ($Theme) { $script:Cfg.theme = $Theme }
    if ($script:Preview) {
        foreach ($example in @(@('Claude',24,67),@('Codex',48,32))) {
            $script:Providers[$example[0]].SignedOut = $false
            $script:Providers[$example[0]].Sample = [pscustomobject]@{
                Session=New-QuotaWindow $example[1] (Get-Date).AddHours(2)
                Week=New-QuotaWindow $example[2] (Get-Date).AddDays(3)
                At=Get-Date; Source='Preview'
            }
        }
    }
    Apply-Settings
    $UI.Header.Add_MouseLeftButtonDown({ param($sender,$event)
        if ($event.OriginalSource -eq $sender -or -not $event.OriginalSource.Name) { $win.DragMove(); Save-Position }
    })
    $UI.BtnSettings.Add_MouseLeftButtonUp({ Show-Settings })
    $UI.BtnHide.Add_MouseLeftButtonUp({ $win.Hide() })
    $UI.BtnExit.Add_MouseLeftButtonUp({ $win.Close() })
    $UI.Mascot.Add_MouseLeftButtonUp({ Start-MascotClick })
    $win.Add_SourceInitialized({ Restore-Position })
    $win.Add_Closing({ $script:Closing = $true; Save-Position })
    $win.Add_Closed({ [Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
    $dispatcher = [Windows.Threading.Dispatcher]::CurrentDispatcher
    $dispatcher.Add_UnhandledException({ param($s,$e)
        Write-WidgetLog 'ui' $e
        $e.Handled = $true
        if ($script:Preview) { $script:PreviewFailed = $true; $win.Close() }
    })
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(500)
    $timer.Add_Tick({ Update-Widget })
    $win.Show()
    Update-Widget
    $timer.Start()
    if ($script:Preview) {
        if ($SmokeTest) {
            Show-Settings -SmokeTest
            . (Join-Path $script:Root 'tools\test-provider-controls.ps1')
            Test-ProviderControls
            foreach ($id in $Themes.Keys) {
                $script:Cfg.theme = $id
                Set-Theme
                $win.UpdateLayout()
                Step-Mascot
                if ($script:Scene.id) { Step-Scene }
            }
            $script:Cfg.theme = if ($Theme) { $Theme } else { 'classic' }
            Apply-Settings
            if ($UI.ProviderRows.Children.Count -ne 2 -or $script:Providers.Claude.Cells.Session.Usage.Text -ne '24%' -or
                $script:Providers.Codex.Cells.Week.Usage.Text -ne '32%' -or $notify.Text -notmatch 'Codex' -or $notify.Text -notmatch 'Claude') {
                throw 'Combined view or tray did not render the sample quotas.'
            }
            $script:Providers.Claude.Error = 'Test offline'
            Update-UsageDisplay
            if ($script:Providers.Claude.Cells.Session.Usage.Text -ne '24%' -or $script:Providers.Claude.Status.Text -notlike 'Stale*' -or
                $script:Providers.Codex.Status.Text -like 'Stale*') { throw 'Failed independent stale-state check.' }
            $script:Providers.Claude.Error = $null
            Update-UsageDisplay
        }
        $closer = New-Object Windows.Threading.DispatcherTimer
        $closer.Interval = [TimeSpan]::FromSeconds(1)
        $closer.Add_Tick({
            $closer.Stop()
            try {
                if ($Screenshot) { Export-WidgetPreview $Screenshot }
                if ($script:Mz.broken -or $script:Sky.broken -or $script:Scene.broken.Count) { throw 'A mascot or scene animation failed.' }
            } catch { Write-WidgetLog 'preview' $_; $script:PreviewFailed = $true }
            $win.Close()
        })
        $closer.Start()
    }
    [Windows.Threading.Dispatcher]::Run()
    if ($script:PreviewFailed) { throw "Preview failed. See $script:DataRoot\widget-error.log" }
} catch {
    Write-WidgetLog 'window' $_
    throw
} finally {
    if ($timer) { $timer.Stop() }
    if ($mascotTimer) { $mascotTimer.Stop() }
    foreach ($state in $script:Providers.Values) {
        if ($state.Worker) { $state.Worker.Stop(); $state.Worker.Dispose() }
        if ($state.AccountProcess) { $state.AccountProcess.Dispose() }
    }
    if ($notify) {
        $notify.Visible = $false
        if ($notify.Icon) { $notify.Icon.Dispose() }
        $notify.Dispose()
    }
    $mutex.Dispose()
}
