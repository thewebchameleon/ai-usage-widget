#requires -Version 5.1
function Get-CodexUsage {
    [CmdletBinding()]
    param([int]$TimeoutSeconds = 25)
    $ErrorActionPreference = 'Stop'
    $command = Get-Command codex.exe, codex.ps1 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) {
        $package = Get-AppxPackage -Name OpenAI.Codex -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($package) {
            $binary = Join-Path $package.InstallLocation 'app\resources\codex.exe'
            $command = Get-Command -Name $binary -ErrorAction SilentlyContinue
        }
    }
    if (-not $command) { throw 'Codex CLI not found. Install Codex and run codex login.' }
    $executable = $command.Source
    if ($executable.EndsWith('.ps1')) {
        # Prefer the npm package's native binary: PowerShell shims can consume stdin.
        $package = Join-Path (Split-Path $executable) 'node_modules\@openai\codex'
        if (Test-Path $package) {
            $native = Get-ChildItem $package -Filter codex.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($native) { $executable = $native.FullName }
        }
    }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    if ($executable.EndsWith('.exe')) {
        $info.FileName = $executable
        $info.Arguments = 'app-server'
    } else {
        $info.FileName = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $info.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $executable + '" app-server'
    }
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $info
    $started = $false
    try {
        $null = $process.Start()
        $started = $true
        # Drain stderr so diagnostic output cannot fill the pipe and block the server.
        $stderr = $process.StandardError.ReadToEndAsync()
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        function Send-Rpc($message) {
            $process.StandardInput.WriteLine(($message | ConvertTo-Json -Depth 8 -Compress))
            $process.StandardInput.Flush()
        }
        function Receive-Rpc($id) {
            while ([DateTime]::UtcNow -lt $deadline) {
                $read = $process.StandardOutput.ReadLineAsync()
                while (-not $read.Wait(100)) {
                    if ([DateTime]::UtcNow -ge $deadline) { throw "Codex request $id timed out. Check Codex login and network access." }
                }
                if ($null -eq $read.Result) { throw 'Codex app-server closed the connection.' }
                try { $message = $read.Result | ConvertFrom-Json } catch { continue }
                if ($null -ne $message.id -and $message.id -eq $id) {
                    if ($message.error) { throw $message.error.message }
                    return $message.result
                }
            }
            throw 'Codex request timed out.'
        }
        Send-Rpc @{ id = 1; method = 'initialize'; params = @{ clientInfo = @{ name = 'ai_usage_widget'; version = '0.1.0' } } }
        $initialized = Receive-Rpc 1
        Send-Rpc @{ method = 'initialized'; params = @{} }
        Send-Rpc @{ id = 2; method = 'account/rateLimits/read' }
        $usage = Receive-Rpc 2
        return $usage
    } finally {
        if ($started) {
            try { $process.StandardInput.Close() } catch {}
            if (-not $process.WaitForExit(1500)) {
                # Kill only our own process tree, including the npm shim's child.
                & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>$null | Out-Null
            }
        }
        $process.Dispose()
    }
}

