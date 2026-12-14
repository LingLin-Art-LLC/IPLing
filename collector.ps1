# ============================================================
# collector.ps1 — IPLing's live feed on Windows. Every ~1.5 s it
# writes netcache/net.txt (atomically) with one record per line,
# fields split by "|":
#   if|name|desc|status|mac|link|rxB|txB|ipv4|prefix|gw|dns
#   tcp|lip|lport|rip|rport|state|pid|proc
#   lis|proto|lip|lport|pid|proc
#   rtt|ip|last|min|sent|ok|ttl
#   nb|ip|mac|state|ifname
#   tot|rx|tx|tcp|udp|listen|est
#   proto|tcp4rx|...   (protocol segment counters, see below)
# All data comes from the machine itself (CIM / .NET), so it is
# locale-independent. RTTs come from .NET Ping, a few hosts at a
# time. The script exits by itself when app.beat goes stale.
# ============================================================
param([string]$Dir = ".")
$ErrorActionPreference = "SilentlyContinue"
Set-Location $Dir
$cache = Join-Path $Dir "netcache"
New-Item -ItemType Directory -Force $cache | Out-Null
$out = Join-Path $cache "net.txt"
$beat = Join-Path $Dir "app.beat"

$procs = @{}
$procAt = [DateTime]::MinValue
$nbs = @()
$nbAt = [DateTime]::MinValue
$rtt = @{}          # ip -> @{last; min; sent; ok; ttl; at}
$pinger = New-Object System.Net.NetworkInformation.Ping
$started = Get-Date
$stateMap = @{ "ESTABLISHED" = "Established"; "TIME_WAIT" = "TimeWait"; "CLOSE_WAIT" = "CloseWait"; "SYN_SENT" = "SynSent"; "SYN_RECEIVED" = "SynReceived"; "FIN_WAIT_1" = "FinWait1"; "FIN_WAIT_2" = "FinWait2"; "LAST_ACK" = "LastAck"; "CLOSING" = "Closing"; "CLOSED" = "Closed" }
$pending = @()       # pings sent last round, read this round
$gp = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties()

function Clean([string]$s) { if ($null -eq $s) { return "" }; return ($s -replace '[\|\r\n]', ' ').Trim() }

while ($true) {
    # stop when the app is gone (no heartbeat for 12 s, after a 20 s grace)
    if (((Get-Date) - $started).TotalSeconds -gt 20) {
        if (Test-Path $beat) {
            $age = ((Get-Date) - (Get-Item $beat).LastWriteTime).TotalSeconds
            if ($age -gt 12) { break }
        } else { break }
    }
    $now = Get-Date
    $lines = New-Object System.Collections.Generic.List[string]

    if (($now - $procAt).TotalSeconds -gt 5) {
        $procs = @{}
        foreach ($p in Get-Process) { $procs[[int]$p.Id] = $p.ProcessName }
        $procAt = $now
    }

    # interfaces that are up, from .NET (Get-NetIPConfiguration takes seconds)
    $rxAll = 0; $txAll = 0
    foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ("$($ni.OperationalStatus)" -ne "Up") { continue }
        if ("$($ni.NetworkInterfaceType)" -eq "Loopback") { continue }
        $rx = 0; $tx = 0
        try { $st4 = $ni.GetIPStatistics(); $rx = [double]$st4.BytesReceived; $tx = [double]$st4.BytesSent } catch {}
        $rxAll += $rx; $txAll += $tx
        $props = $ni.GetIPProperties()
        $ip = ""; $pl = ""
        foreach ($ua in $props.UnicastAddresses) {
            if ($ua.Address.AddressFamily -eq 'InterNetwork') { $ip = $ua.Address.ToString(); $pl = $ua.PrefixLength; break }
        }
        $gw = ""
        foreach ($g in $props.GatewayAddresses) {
            if ($g.Address.AddressFamily -eq 'InterNetwork') { $gw = $g.Address.ToString(); break }
        }
        $dns = (($props.DnsAddresses | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.ToString() }) -join " ")
        $mac = (($ni.GetPhysicalAddress().GetAddressBytes() | ForEach-Object { $_.ToString("X2") }) -join "-")
        $spd = [double]$ni.Speed
        $link = ""
        if ($spd -ge 1e9) { $link = "" + [math]::Round($spd / 1e9, 1) + " Gbps" } elseif ($spd -gt 0) { $link = "" + [math]::Round($spd / 1e6) + " Mbps" }
        $lines.Add("if|" + (Clean $ni.Name) + "|" + (Clean $ni.Description) + "|Up|" + $mac + "|" + $link + "|" + $rx + "|" + $tx + "|" + $ip + "|" + $pl + "|" + $gw + "|" + (Clean $dns))
    }

    # TCP connections, listeners and UDP endpoints from netstat -ano (fast; its
    # state words are not localized), states renamed to the CIM spelling
    $tcpN = 0; $estN = 0; $lisN = 0; $udpN = 0
    $remote = @{}
    foreach ($ln in (netstat -ano)) {
        $f = $ln.Trim() -split '\s+'
        if ($f.Count -lt 4) { continue }
        if ($f[0] -eq "TCP" -and $f.Count -ge 5) {
            $la = $f[1]; $ra = $f[2]; $stw = $f[3]; $ppid = [int]$f[4]
            $li = $la.LastIndexOf(':'); $ri = $ra.LastIndexOf(':')
            $lip = $la.Substring(0, $li).Trim('[', ']'); $lport = $la.Substring($li + 1)
            $rip = $ra.Substring(0, $ri).Trim('[', ']'); $rport = $ra.Substring($ri + 1)
            $pc = $rip.IndexOf('%'); if ($pc -ge 0) { $rip = $rip.Substring(0, $pc) }
            $pn = $procs[$ppid]
            if ($stw -eq "LISTENING") {
                $lisN++
                $lines.Add("lis|TCP|" + $lip + "|" + $lport + "|" + $ppid + "|" + $pn)
                continue
            }
            if ($rip -eq "0.0.0.0" -or $rip -eq "::" -or $rip.StartsWith("127.") -or $rip -eq "::1" -or $rip -eq "*") { continue }
            $state = $stateMap[$stw]; if (-not $state) { $state = $stw }
            $tcpN++
            if ($state -eq "Established") { $estN++; $remote[$rip] = 1 }
            $lines.Add("tcp|" + $lip + "|" + $lport + "|" + $rip + "|" + $rport + "|" + $state + "|" + $ppid + "|" + $pn)
        } elseif ($f[0] -eq "UDP") {
            $udpN++
            if ($udpN -le 160) {
                $la = $f[1]; $li = $la.LastIndexOf(':')
                $ppid = [int]$f[$f.Count - 1]
                $lines.Add("lis|UDP|" + $la.Substring(0, $li).Trim('[', ']') + "|" + $la.Substring($li + 1) + "|" + $ppid + "|" + $procs[$ppid])
            }
        }
    }

    # ping the remote hosts, 8 a round, least recently measured first; replies are
    # read on the next round, so a slow host never holds up the sample
    foreach ($tk in $pending) {
        $r = $rtt[$tk.ip]
        if (-not $r) { $r = @{ last = -1; min = -1; sent = 0; ok = 0; ttl = 0; at = $now }; $rtt[$tk.ip] = $r }
        $r.sent++
        $r.at = $now
        $r.last = -1
        if ($tk.task.IsCompleted -and -not $tk.task.IsFaulted) {
            $rep = $tk.task.Result
            if ($rep.Status -eq "Success") {
                $ms = [double]$rep.RoundtripTime
                $r.last = $ms; $r.ok++
                if ($r.min -lt 0 -or $ms -lt $r.min) { $r.min = $ms }
                if ($rep.Options) { $r.ttl = $rep.Options.Ttl }
            }
        }
    }
    $pending = @()
    $due = @($remote.Keys | Sort-Object { if ($rtt[$_]) { $rtt[$_].at } else { [DateTime]::MinValue } } | Select-Object -First 8)
    foreach ($ip in $due) {
        $p = New-Object System.Net.NetworkInformation.Ping
        $pending += [pscustomobject]@{ ip = $ip; task = $p.SendPingAsync($ip, 900) }
    }
    foreach ($ip in @($rtt.Keys)) {
        if (-not $remote.ContainsKey($ip) -and ($now - $rtt[$ip].at).TotalSeconds -gt 300) { $rtt.Remove($ip); continue }
        $r = $rtt[$ip]
        $lines.Add("rtt|" + $ip + "|" + $r.last + "|" + $r.min + "|" + $r.sent + "|" + $r.ok + "|" + $r.ttl)
    }

    # neighbours (ARP / NDP cache), IPv4, every 10 s
    if (($now - $nbAt).TotalSeconds -gt 15) {
        $nbs = @(Get-NetNeighbor -AddressFamily IPv4 | Where-Object { $_.State -ne "Unreachable" -and $_.State -ne "Permanent" -and $_.LinkLayerAddress -ne "00-00-00-00-00-00" -and $_.LinkLayerAddress -ne "" })
        $nbAt = $now
    }
    foreach ($n in $nbs) { $lines.Add("nb|" + $n.IPAddress + "|" + $n.LinkLayerAddress + "|" + $n.State + "|" + (Clean $n.InterfaceAlias)) }

    # protocol counters (segments / datagrams since boot)
    $ts = $gp.GetTcpIPv4Statistics()
    $us = $gp.GetUdpIPv4Statistics()
    $is = $gp.GetIcmpV4Statistics()
    $lines.Add("proto|" + $ts.SegmentsReceived + "|" + $ts.SegmentsSent + "|" + $ts.SegmentsResent + "|" + $ts.FailedConnectionAttempts + "|" + $ts.ResetConnections + "|" + $us.DatagramsReceived + "|" + $us.DatagramsSent + "|" + $us.IncomingDatagramsDiscarded + "|" + $us.IncomingDatagramsWithErrors + "|" + $is.MessagesReceived + "|" + $is.MessagesSent)

    $lines.Add("tot|" + $rxAll + "|" + $txAll + "|" + $tcpN + "|" + $udpN + "|" + $lisN + "|" + $estN)
    $lines.Add("end|" + [DateTimeOffset]::Now.ToUnixTimeMilliseconds())

    $tmp = $out + ".tmp"
    [System.IO.File]::WriteAllLines($tmp, $lines)
    Move-Item -Force $tmp $out
    Start-Sleep -Milliseconds 600
}
