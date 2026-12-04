# Loaded only inside a sample-data smoke test. Both account actions are simulated.
function Test-ProviderControls {
    if (-not $script:Preview) { throw 'Provider controls test requires preview mode.' }
    $claude = $script:Providers.Claude
    $codex = $script:Providers.Codex
    $originalClaude = $claude.Sample
    $originalCodex = $codex.Sample
    $simulation = @{Confirm=$false; Actions=0; ExitCode=0}
    function Confirm-ProviderLogout($name) { return $simulation.Confirm }
    function Start-ProviderAccountProcess($provider,$action) {
        $simulation.Actions++
        $process = [pscustomobject]@{HasExited=$true; ExitCode=$simulation.ExitCode}
        $process | Add-Member ScriptMethod Dispose {}
        return $process
    }

    function Assert-AccountButtons($provider, $expected) {
        $actions = @($UI.SetPage.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] } |
            ForEach-Object { $_.Children } | Where-Object { $_.Tag.Name -eq $provider } | ForEach-Object { $_.Tag.Action })
        if (($actions -join ',') -ne $expected) { throw "Unexpected account actions for $provider ($actions), expected '$expected'." }
    }
    Show-Settings
    Set-SettingsTab 'data'
    Assert-AccountButtons Claude 'Logout'
    $codex.SignedOut=$null
    Update-Settings
    Assert-AccountButtons Codex ''
    $codex.SignedOut=$true
    Update-Settings
    Assert-AccountButtons Codex 'Login'
    $codex.SignedOut=$false
    Update-Settings
    Assert-AccountButtons Codex 'Logout'
    $switch = $UI.SetPage.Children | Where-Object Tag -eq 'enableClaude'
    Invoke-SettingsClick $switch
    if ($claude.Row.Visibility -ne 'Collapsed' -or $notify.Text -match 'Claude' -or $codex.Row.Visibility -ne 'Visible') {
        throw 'Disabling Claude did not independently hide its row and tray entry.'
    }
    Set-Setting enableCodex $false
    Request-Refresh
    # Exercise the production scheduler with both disabled. It must launch nothing.
    try {
        $script:Preview=$false
        Update-Widget
    } finally { $script:Preview=$true }
    if ($UI.NoProviders.Visibility -ne 'Visible' -or $claude.Worker -or $codex.Worker -or $simulation.Actions) {
        throw 'Disabling the providers should stop checks without touching their logins.'
    }
    Set-Setting enableClaude $true
    Set-Setting enableCodex $true
    $claude.Sample=$originalClaude
    $codex.Sample=$originalCodex
    Update-UsageDisplay
    $logoutButton = $UI.SetPage.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] } |
        ForEach-Object { $_.Children } | Where-Object { $_.Tag.Name -eq 'Claude' -and $_.Tag.Action -eq 'Logout' }
    Invoke-SettingsClick $logoutButton
    if ($simulation.Actions -ne 0 -or -not $claude.Sample) { throw 'Canceling sign-out changed the account.' }

    # A quota response from the old session may already be waiting on the UI thread.
    $claude.Worker=[PowerShell]::Create()
    [void]$claude.Worker.AddScript('[pscustomobject]@{At=Get-Date;Source="Old account"}')
    $claude.Pending=$claude.Worker.BeginInvoke()
    [void]$claude.Pending.AsyncWaitHandle.WaitOne(5000)
    $simulation.Confirm=$true
    Invoke-SettingsClick $logoutButton
    Update-Widget
    if ($simulation.Actions -ne 1 -or $claude.Sample -or $claude.Status.Text -ne 'Signed out' -or $claude.Cells.Session.Usage.Text -ne '—') {
        throw 'Signing out should discard old and in-flight quota data.'
    }
    Assert-AccountButtons Claude 'Login'
    Assert-AccountButtons Codex 'Logout'
    if ($codex.Cells.Session.Usage.Text -ne '48%') { throw 'Signing out changed the other provider.' }
    $simulation.ExitCode=1
    Invoke-ProviderAccountAction $claude Login
    Update-Widget
    if (-not $claude.SignedOut -or -not $claude.AccountMessage) { throw 'Canceled login lost the signed-out state.' }
    Assert-AccountButtons Claude 'Login'
    $simulation.ExitCode=0
    Invoke-ProviderAccountAction $claude Login
    Update-Widget
    if ($claude.SignedOut -or $claude.Sample -or $claude.Next -gt (Get-Date)) { throw 'New login should refresh immediately with no old usage.' }
    $claude.Sample=$originalClaude
    Assert-AccountButtons Claude 'Logout'
    $claude.AccountMessage=$null
    Update-UsageDisplay
    $setWin.Hide()
}
