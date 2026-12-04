#requires -Version 5.1
function New-QuotaWindow($percent, $reset, [string]$resetLabel = '') {
    if ($null -eq $percent -or "$percent" -eq '') { return }
    $value = [double]$percent
    if ([double]::IsNaN($value) -or $value -lt 0 -or $value -gt 100) { return }
    [pscustomobject]@{ Percent = $value; Reset = $reset; ResetLabel = $resetLabel }
}

function ConvertFrom-CodexLimits($result) {
    $bucket = $result.rateLimitsByLimitId.codex
    if (-not $bucket) { $bucket = $result.rateLimits }
    $windows = @{}
    foreach ($key in 'primary','secondary') {
        $q = $bucket.$key
        if ($null -eq $q) { continue }
        $period = switch ($q.windowDurationMins) { 300 { 'Session' } 10080 { 'Week' } }
        if (-not $period) { continue }
        $reset = if ($null -ne $q.resetsAt) { [DateTimeOffset]::FromUnixTimeSeconds($q.resetsAt).LocalDateTime }
        $windows[$period] = New-QuotaWindow $q.usedPercent $reset
    }
    if (-not ($windows.Session -or $windows.Week)) { throw 'Codex returned no five-hour or weekly subscription limit.' }
    [pscustomobject]@{ Session=$windows.Session; Week=$windows.Week; At=Get-Date; Source='Codex CLI' }
}

function Get-ClaudeReset([string]$label) {
    # Decode local times only. Keep a foreign or unfamiliar zone verbatim in the UI.
    $stamp = $label.Trim().TrimEnd('.',')')
    if ($label -match '\(([^)]+)\)') {
        $zone = $Matches[1]
        $local = [TimeZoneInfo]::Local
        # Claude reports the IANA identifier; .NET Framework returns the Windows identifier.
        $localIana = try { [Windows.Globalization.Calendar,Windows.Globalization,ContentType=WindowsRuntime]::new().GetTimeZone() } catch { $null }
        if ($zone -ne $localIana -and $zone -ne $local.Id -and $zone -ne $local.StandardName -and
            -not ($zone -eq 'UTC' -and $local.BaseUtcOffset -eq [TimeSpan]::Zero)) { return }
        $stamp = ($label -replace '\s*\([^)]+\).*$', '').Trim()
    }
    if ($stamp -notmatch '^(?<month>[A-Za-z]{3})\s+(?<day>\d{1,2}),?\s+(?:at\s+)?(?<hour>\d{1,2})(?::(?<minute>\d{2}))?\s*(?<ampm>[ap]m)$') { return }
    $minute = if ($Matches.minute) { $Matches.minute } else { '00' }
    $now = Get-Date
    $text = '{0} {1} {2} {3}:{4} {5}' -f $Matches.month,$Matches.day,$now.Year,$Matches.hour,$minute,$Matches.ampm
    try {
        $date = [datetime]::ParseExact($text,'MMM d yyyy h:mm tt',[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeLocal)
        if ($date -lt $now.AddDays(-30)) { $date = $date.AddYears(1) }
        return $date
    } catch { return }
}

function ConvertFrom-ClaudeUsage([string]$text) {
    $windows = @{}
    foreach ($line in $text -split '\r?\n') {
        if ($line -notmatch '^\s*Current (?<period>session|week \(all models\))\s*:\s*(?<percent>\d+(?:\.\d+)?)%(?<tail>.*)$') { continue }
        $period = if ($Matches.period -eq 'session') { 'Session' } else { 'Week' }
        $percent = [double]::Parse($Matches.percent,[cultureinfo]::InvariantCulture)
        $tail = $Matches.tail
        $label = if ($tail -match '\bresets?\s*:?\s*(.+)$') { $Matches[1].Trim() } else { '' }
        $windows[$period] = New-QuotaWindow $percent (Get-ClaudeReset $label) $label
    }
    if (-not ($windows.Session -or $windows.Week)) { throw 'Claude CLI returned no subscription limits. Check /usage in a signed-in Claude Code session.' }
    [pscustomobject]@{ Session=$windows.Session; Week=$windows.Week; At=Get-Date; Source='Claude CLI' }
}

function Find-ClaudeCommand {
    $cmd = Get-Command claude.exe,claude.cmd,claude.ps1 -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $local = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
    if (Test-Path -LiteralPath $local) { return $local }
    $versions = Get-ChildItem (Join-Path $env:APPDATA 'Claude\claude-code') -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^\d+(\.\d+){1,3}$' } | Sort-Object { [version]$_.Name } -Descending
    foreach ($dir in $versions) {
        $exe = Get-ChildItem (Join-Path $dir.FullName '*\claude.exe') -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
}

function New-CliStartInfo([string]$executable, [string]$arguments) {
    $info = New-Object Diagnostics.ProcessStartInfo
    # All arguments are fixed by the widget. CLI installations may use npm shims.
    switch ([IO.Path]::GetExtension($executable)) {
        '.ps1' {
            $info.FileName = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
            $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $executable + '" ' + $arguments
        }
        '.cmd' {
            $info.FileName = $env:ComSpec
            $info.Arguments = '/d /s /c ""' + $executable + '" ' + $arguments + '"'
        }
        default { $info.FileName = $executable; $info.Arguments = $arguments }
    }
    $info.WorkingDirectory = $PSScriptRoot
    return $info
}

function Invoke-ClaudeRead([string]$exe, [string]$arguments) {
    $info = New-CliStartInfo $exe $arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    try {
        $out = $process.StandardOutput.ReadToEndAsync()
        $err = $process.StandardError.ReadToEndAsync()
        $process.StandardInput.Close()
        $deadline = [datetime]::UtcNow.AddSeconds(20)
        while (-not $process.WaitForExit(100)) {
            if ([datetime]::UtcNow -ge $deadline) { throw 'Claude CLI timed out.' }
        }
        return [pscustomobject]@{Code=$process.ExitCode; Text=$out.GetAwaiter().GetResult()}
    } finally {
        if (-not $process.HasExited) { & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>$null | Out-Null }
        $process.Dispose()
    }
}

. (Join-Path $PSScriptRoot 'codex.ps1')

function Read-ClaudeDesktopSample([string]$path, [string]$organization, [long]$after) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $history = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $organization -or $history.version -ne 2) { return }
    $sample = $history.samples | Where-Object { $_.t -gt 0 } | Sort-Object { [long]$_.t } -Descending | Select-Object -First 1
    if (-not $sample -or $sample.org -ne $organization -or $sample.t -le $after) { return }
    $usage = $sample.u
    $session = New-QuotaWindow $usage.fh $null
    $week = New-QuotaWindow $usage.sd $null
    if (-not ($session -or $week)) { return }
    [pscustomobject]@{ Session=$session; Week=$week; At=[DateTimeOffset]::FromUnixTimeMilliseconds($sample.t).LocalDateTime; Source='Claude Desktop' }
}

function Get-ClaudeAuthStatus([string]$exe) {
    $reply = Invoke-ClaudeRead $exe 'auth status'
    $auth = $reply.Text | ConvertFrom-Json
    if ($auth.loggedIn -isnot [bool]) { throw 'Could not determine the Claude CLI sign-in status.' }
    return $auth
}

function Get-ClaudeSample([long]$desktopAfter) {
    $exe = Find-ClaudeCommand
    if (-not $exe) { throw 'Claude Code was not found on Windows.' }
    $auth = Get-ClaudeAuthStatus $exe
    if (-not $auth.loggedIn) { return [pscustomobject]@{SignedOut=$true} }
    try {
        $reply = Invoke-ClaudeRead $exe '-p /usage --output-format text --no-session-persistence'
        if ($reply.Code -ne 0) { throw 'Claude CLI could not read subscription usage.' }
        return ConvertFrom-ClaudeUsage $reply.Text
    } catch {
        $failure = $_
        # The login can change while /usage is running. Recheck before using any snapshot.
        $current = Get-ClaudeAuthStatus $exe
        if (-not $current.loggedIn) { return [pscustomobject]@{SignedOut=$true} }
        if ($current.orgId -and $current.orgId -eq $auth.orgId) {
            $path = Join-Path $env:APPDATA 'Claude\plan-usage-history.json'
            $sample = Read-ClaudeDesktopSample $path $current.orgId $desktopAfter
            if ($sample) { return $sample }
        }
        return [pscustomobject]@{SignedOut=$false; UsageError=$failure.Exception.Message}
    }
}

function Read-WidgetProvider([ValidateSet('Claude','Codex')]$provider, [long]$desktopAfter = 0) {
    $ErrorActionPreference = 'Stop'
    if ($provider -eq 'Claude') { return Get-ClaudeSample $desktopAfter }
    $usage = Get-CodexUsage
    if ($usage.SignedOut -or $usage.UsageError) { return $usage }
    try { return ConvertFrom-CodexLimits $usage }
    catch { return [pscustomobject]@{SignedOut=$false; UsageError=$_.Exception.Message} }
}

function Start-ProviderAccountProcess([ValidateSet('Claude','Codex')]$provider, [ValidateSet('Login','Logout')]$action) {
    if ($script:Preview) { throw 'Account actions are unavailable in a preview.' }
    if ($provider -eq 'Claude') {
        $exe = Find-ClaudeCommand
        if (-not $exe) { throw 'Claude Code was not found on Windows.' }
        $arguments = if ($action -eq 'Login') { 'auth login --claudeai' } else { 'auth logout' }
    } else {
        $exe = Find-CodexCommand
        $arguments = $action.ToLowerInvariant()
    }
    $info = New-CliStartInfo $exe $arguments
    # Sign-in owns a visible terminal for browser approval or a one-time code.
    $info.UseShellExecute = $true
    $info.WindowStyle = if ($action -eq 'Login') { 'Normal' } else { 'Hidden' }
    return [Diagnostics.Process]::Start($info)
}
