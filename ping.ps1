# ============================================================
# ping.ps1 — continuous ping for IPLing's PING tab.
#   ping.ps1 -Target host -Out file
# Resolves once, then pings every 500 ms, appending one line per
# probe:  p|seq|status|rtt_ms|ttl|bytes|unix_ms
# The first line is "dst|name|ip" (or "err|message"). Locale-free:
# .NET Ping, not ping.exe. Stops when app.beat goes stale.
# ============================================================
param([string]$Target, [string]$Out, [string]$Dir = ".")
$ErrorActionPreference = "SilentlyContinue"
$beat = Join-Path $Dir "app.beat"
$ip = $null
try {
    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($Target, [ref]$parsed)) { $ip = $parsed }
    else { $ip = ([System.Net.Dns]::GetHostAddresses($Target) | Sort-Object { $_.AddressFamily -ne 'InterNetwork' } | Select-Object -First 1) }
} catch {}
if (-not $ip) { Set-Content -Path $Out -Value "err|cannot resolve $Target" -Encoding ascii; exit 1 }
Set-Content -Path $Out -Value ("dst|" + $Target + "|" + $ip.ToString()) -Encoding ascii
$p = New-Object System.Net.NetworkInformation.Ping
$buf = New-Object byte[] 32
$opt = New-Object System.Net.NetworkInformation.PingOptions(128, $true)
$seq = 0
while ($true) {
    if ($seq % 20 -eq 0 -and (Test-Path $beat)) {
        if (((Get-Date) - (Get-Item $beat).LastWriteTime).TotalSeconds -gt 12) { break }
    }
    $seq++
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $line = ""
    try {
        $r = $p.Send($ip, 1000, $buf, $opt)
        $sw.Stop()
        $ms = [double]$r.RoundtripTime
        if ($r.Status -eq "Success" -and $ms -le 0) { $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 2) }
        $ttl = 0
        if ($r.Options) { $ttl = $r.Options.Ttl }
        $line = "p|$seq|$($r.Status)|$ms|$ttl|$($r.Buffer.Length)|" + [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    } catch {
        $line = "p|$seq|Error|-1|0|0|" + [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    }
    Add-Content -Path $Out -Value $line -Encoding ascii
    $left = 500 - $sw.ElapsedMilliseconds
    if ($left -gt 0) { Start-Sleep -Milliseconds $left }
}
