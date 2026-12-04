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

$tempFile = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($tempFile,'{"version":2,"samples":[{"t":2000,"u":{"fh":0,"sd":40}},{"t":1000,"u":{"fh":60,"sd":99}}]}')
    $sample = Read-ClaudeDesktopSample $tempFile
    Assert ($sample.Session.Percent -eq 0 -and $sample.Week.Percent -eq 40 -and $sample.At.ToUniversalTime().Second -eq 2) 'Latest desktop sample and original timestamp'
    [IO.File]::WriteAllText($tempFile,'{"version":1,"samples":[{"t":2000,"fh":null,"sd":75}]}')
    $sample = Read-ClaudeDesktopSample $tempFile
    Assert ($null -eq $sample.Session -and $sample.Week.Percent -eq 75) 'Older desktop history'
} finally { [IO.File]::Delete($tempFile) }
Write-Output 'Passed provider parsing, missing-window, timestamp and fallback checks.'
