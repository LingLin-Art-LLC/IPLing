# ============================================================
# trace.ps1 — traceroute for IPLing's TRACE tab.
#   trace.ps1 -Target host -Out file [-MaxHops 30]
# Sends ICMP echoes with rising TTL (three probes a hop, timed with
# a stopwatch because .NET reports 0 ms for TTL-expired replies),
# then names each hop by reverse DNS. Lines, appended as they come:
#   dst|name|ip
#   hop|n|ip|rtt1|rtt2|rtt3|name      (rtt -1 = no answer)
#   done|hops|reached(0/1)
# or err|message
# ============================================================
param([string]$Target, [string]$Out, [int]$MaxHops = 30)
$ErrorActionPreference = "SilentlyContinue"
$ip = $null
try {
    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($Target, [ref]$parsed)) { $ip = $parsed }
    else { $ip = ([System.Net.Dns]::GetHostAddresses($Target) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1) }
    if (-not $ip) { $ip = ([System.Net.Dns]::GetHostAddresses($Target) | Select-Object -First 1) }
} catch {}
if (-not $ip) { Set-Content -Path $Out -Value "err|cannot resolve $Target" -Encoding ascii; exit 1 }
Set-Content -Path $Out -Value ("dst|" + $Target + "|" + $ip.ToString()) -Encoding ascii
$p = New-Object System.Net.NetworkInformation.Ping
$buf = New-Object byte[] 32
$reached = 0
$hop = 0
for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
    $hop = $ttl
    $opt = New-Object System.Net.NetworkInformation.PingOptions($ttl, $true)
    $addr = ""
    $rtts = @()
    $done = $false
    for ($k = 0; $k -lt 3; $k++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try { $r = $p.Send($ip, 1500, $buf, $opt) } catch { $r = $null }
        $sw.Stop()
        if ($r -and ($r.Status -eq "TtlExpired" -or $r.Status -eq "Success")) {
            if ($r.Address) { $addr = $r.Address.ToString() }
            $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
            if ($r.Status -eq "Success" -and $r.RoundtripTime -gt 0) { $ms = [double]$r.RoundtripTime }
            $rtts += $ms
            if ($r.Status -eq "Success") { $done = $true }
        } else {
            $rtts += -1
        }
    }
    $name = ""
    if ($addr -ne "") {
        try {
            $job = [System.Net.Dns]::GetHostEntryAsync($addr)
            if ($job.Wait(1200)) { $name = $job.Result.HostName; if ($name -eq $addr) { $name = "" } }
        } catch {}
    }
    Add-Content -Path $Out -Value ("hop|" + $ttl + "|" + $addr + "|" + $rtts[0] + "|" + $rtts[1] + "|" + $rtts[2] + "|" + $name) -Encoding ascii
    if ($done) { $reached = 1; break }
}
Add-Content -Path $Out -Value ("done|" + $hop + "|" + $reached) -Encoding ascii
