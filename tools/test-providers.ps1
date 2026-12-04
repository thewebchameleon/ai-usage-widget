#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\providers.ps1')
function Assert($condition, [string]$label) { if (-not $condition) { throw $label } }

$sample = ConvertFrom-ClaudeUsage @"
Current session: 0%
Current week (all models): 42% used, resets Dec 21, 6am (Europe/Moscow)
Current week (Fable): 91% used, resets Dec 18, 4pm
"@
Assert ($sample.Session.Percent -eq 0 -and $null -eq $sample.Session.Reset) 'Zero usage without a reset'
Assert ($sample.Week.Percent -eq 42 -and $sample.Week.ResetLabel -match 'Europe/Moscow') 'All-model weekly limit and original reset zone'
$sample = ConvertFrom-ClaudeUsage 'Current session: 12.5% used, resets Dec 21 at 2:29pm'
Assert ($sample.Session.Reset.Hour -eq 14 -and $sample.Session.Reset.Minute -eq 29 -and $null -eq $sample.Week) 'Local reset and missing week'
$localZone = [Windows.Globalization.Calendar,Windows.Globalization,ContentType=WindowsRuntime]::new().GetTimeZone()
$sample = ConvertFrom-ClaudeUsage "Current session: 6% resets Dec 4, 10:40pm ($localZone)"
Assert ($sample.Session.Reset.Hour -eq 22 -and $sample.Session.Reset.Minute -eq 40 -and $sample.Session.Reset.Kind -eq 'Local') 'Local IANA zone produces a clock and countdown'
$sample = ConvertFrom-ClaudeUsage 'Current week (all models): 1% resets Dec 6, 1am (Unknown/Zone)'
Assert ($null -eq $sample.Week.Reset -and $sample.Week.ResetLabel -match 'Unknown/Zone') 'An unfamiliar zone preserves the reported clock'
$failed = $false
try { ConvertFrom-ClaudeUsage 'Estimated cost: $0.00' } catch { $failed = $true }
Assert $failed 'Cost output must not be counted as subscription usage'

$sample = ConvertFrom-CodexLimits ([pscustomobject]@{rateLimitsByLimitId=@{
    codex=@{ primary=@{windowDurationMins=10080;usedPercent=0;resetsAt=1796963585} }
    review=@{ primary=@{windowDurationMins=300;usedPercent=99} }
}})
Assert ($null -eq $sample.Session -and $sample.Week.Percent -eq 0 -and $sample.Week.Reset) 'Weekly-only Codex account with unrelated buckets'
$sample = ConvertFrom-CodexLimits ([pscustomobject]@{rateLimits=@{
    primary=@{windowDurationMins=300;usedPercent=5}
    secondary=@{windowDurationMins=10080;usedPercent=100}
}})
Assert ($sample.Session.Percent -eq 5 -and $sample.Week.Percent -eq 100) 'Legacy Codex response'

# Use fixed auth/usage responses; never change the installed CLI's account.
function Find-ClaudeCommand { 'test-claude.exe' }
function Invoke-ClaudeRead($exe,$arguments) {
    if ($arguments -eq 'auth status') { return @{Code=1;Text='{"loggedIn":false}'} }
    throw 'Signed-out Claude must not request quota or load a Desktop snapshot.'
}
Assert ((Read-WidgetProvider Claude).SignedOut) 'Signed-out Claude'
function Invoke-ClaudeRead($exe,$arguments) {
    if ($arguments -eq 'auth status') { return @{Code=0;Text='{"loggedIn":true}'} }
    return @{Code=0;Text='Current session: 31%'}
}
Assert ((Read-WidgetProvider Claude).Session.Percent -eq 31) 'Fresh Claude sample after sign-in'
function Get-CodexUsage { [pscustomobject]@{SignedOut=$true} }
Assert ((Read-WidgetProvider Codex).SignedOut) 'Signed-out Codex'
$path = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($path,'{"version":2,"samples":[{"t":2000,"org":"current","u":{"fh":0,"sd":40}}]}')
    $sample = Read-ClaudeDesktopSample $path 'current' 0
    Assert ($sample.Session.Percent -eq 0 -and $sample.Week.Percent -eq 40) 'Authenticated same-organization fallback'
    Assert ($null -eq (Read-ClaudeDesktopSample $path 'other' 0)) 'Other organization rejected'
    Assert ($null -eq (Read-ClaudeDesktopSample $path 'current' 2000)) 'Sample from before account change rejected'
} finally { [IO.File]::Delete($path) }

$checks = @{Count=0}
function Get-ClaudeAuthStatus($exe) {
    $checks.Count++
    return @{loggedIn=($checks.Count -eq 1);orgId='current'}
}
function Invoke-ClaudeRead($exe,$arguments) { throw 'Session ended while reading usage.' }
Assert ((Read-WidgetProvider Claude).SignedOut -and $checks.Count -eq 2) 'Logout during refresh blocks fallback'
Write-Output 'Passed provider parsing, sign-in status and missing-window checks.'
