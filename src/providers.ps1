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

function Read-ClaudeDesktopSample([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $history = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($history.version -notin 1,2) { return }
    $sample = $history.samples | Where-Object { $_.t -gt 0 } | Sort-Object { [long]$_.t } -Descending | Select-Object -First 1
    if (-not $sample) { return }
    $usage = if ($history.version -eq 1) { $sample } else { $sample.u }
    $session = New-QuotaWindow $usage.fh $null
    $week = New-QuotaWindow $usage.sd $null
    if (-not ($session -or $week)) { return }
    [pscustomobject]@{ Session=$session; Week=$week; At=[DateTimeOffset]::FromUnixTimeMilliseconds($sample.t).LocalDateTime; Source='Claude Desktop' }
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

function Get-ClaudeSample {
    $historyPath = Join-Path $env:APPDATA 'Claude\plan-usage-history.json'
    try {
        $exe = Find-ClaudeCommand
        if (-not $exe) { throw 'Claude Code was not found on Windows.' }
        $argsText = '-p /usage --output-format text --no-session-persistence'
        $info = New-Object Diagnostics.ProcessStartInfo
        switch ([IO.Path]::GetExtension($exe)) {
            '.ps1' { $info.FileName = "$PSHOME\powershell.exe"; $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $exe + '" ' + $argsText }
            '.cmd' { $info.FileName = $env:ComSpec; $info.Arguments = '/d /s /c ""' + $exe + '" ' + $argsText + '"' }
            default { $info.FileName = $exe; $info.Arguments = $argsText }
        }
        $info.WorkingDirectory = $PSScriptRoot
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
            if (-not $process.WaitForExit(20000)) { throw 'Claude usage timed out.' }
            if ($process.ExitCode -ne 0) { throw 'Claude usage failed. Check your Claude Code sign-in.' }
            return ConvertFrom-ClaudeUsage $out.GetAwaiter().GetResult()
        } finally {
            if (-not $process.HasExited) { & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>$null | Out-Null }
            $process.Dispose()
        }
    } catch {
        $failure = $_
        $sample = Read-ClaudeDesktopSample $historyPath
        if ($sample) { return $sample }
        throw $failure
    }
}

function Read-WidgetProvider([ValidateSet('Claude','Codex')]$provider) {
    $ErrorActionPreference = 'Stop'
    if ($provider -eq 'Claude') { return Get-ClaudeSample }
    . (Join-Path $PSScriptRoot 'codex.ps1')
    ConvertFrom-CodexLimits (Get-CodexUsage)
}
