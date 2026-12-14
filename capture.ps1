# ============================================================
# capture.ps1 — the packet inspector's sniffer (Windows, admin).
#   capture.ps1 -Dir <IPLing folder> [-Bind <local IPv4>]
# A raw IPv4 socket in promiscuous "receive all" mode (SIO_RCVALL)
# sees every IP packet this interface sends and receives. Each is
# decoded (IPv4 + TCP / UDP / ICMP headers) and its first 64 bytes
# kept as hex. Windows only allows this for an administrator, which
# is why IPLing starts this script through a UAC prompt.
# Every 250 ms it rewrites netcache/pkt.txt (newest 240 packets):
#   cap|state|local_ip|total|bytes|dropped
#   pk|seq|ms|dir|proto|src|sport|dst|dport|len|ttl|flags|info|hex
# Stops on netcache/cap.stop or when app.beat goes stale. Nothing
# is written anywhere else and nothing leaves the machine.
# ============================================================
param([string]$Dir = ".", [string]$Bind = "")
$ErrorActionPreference = "SilentlyContinue"
$cache = Join-Path $Dir "netcache"
New-Item -ItemType Directory -Force $cache | Out-Null
$out = Join-Path $cache "pkt.txt"
$stop = Join-Path $cache "cap.stop"
$beat = Join-Path $Dir "app.beat"
Remove-Item $stop -ErrorAction SilentlyContinue
$enc = New-Object System.Text.UTF8Encoding($false)

function Status([string]$state, [string]$ip) {
    [System.IO.File]::WriteAllText($out, "cap|$state|$ip|0|0|0`n", $enc)
}

if ($Bind -eq "") {
    $cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq "Up" } | Select-Object -First 1
    if ($cfg) { $Bind = $cfg.IPv4Address[0].IPAddress }
}
if ($Bind -eq "") { Status "no-ipv4" ""; exit 1 }

try {
    $sock = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Raw, [System.Net.Sockets.ProtocolType]::IP)
    $sock.Bind((New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Parse($Bind), 0)))
    $sock.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::IP, [System.Net.Sockets.SocketOptionName]::HeaderIncluded, $true)
    $in = [BitConverter]::GetBytes(1)
    $outb = New-Object byte[] 4
    $sock.IOControl([System.Net.Sockets.IOControlCode]::ReceiveAll, $in, $outb) | Out-Null
    $sock.ReceiveTimeout = 250
    $sock.ReceiveBufferSize = 4194304
} catch {
    Status ("denied: " + ($_.Exception.Message -replace '[\|\r\n]', ' ')) $Bind
    exit 1
}

$ring = New-Object System.Collections.Generic.Queue[string]
$buf = New-Object byte[] 65535
$seq = 0
$total = 0
$bytes = 0
$dropped = 0
$t0 = [DateTime]::UtcNow
$lastFlush = [DateTime]::UtcNow
$lastBeat = [DateTime]::UtcNow
$sb = New-Object System.Text.StringBuilder

function Hex([byte[]]$b, [int]$n) {
    $m = [Math]::Min($n, 64)
    return [BitConverter]::ToString($b, 0, $m).Replace("-", "")
}

while ($true) {
    $n = 0
    try { $n = $sock.Receive($buf) } catch { $n = 0 }
    if ($n -ge 20) {
        $total++
        $bytes += $n
        $ver = $buf[0] -shr 4
        if ($ver -eq 4) {
            $ihl = ($buf[0] -band 15) * 4
            $plen = $buf[2] * 256 + $buf[3]
            $ttl = $buf[8]
            $pr = $buf[9]
            $src = "" + $buf[12] + "." + $buf[13] + "." + $buf[14] + "." + $buf[15]
            $dst = "" + $buf[16] + "." + $buf[17] + "." + $buf[18] + "." + $buf[19]
            $dir = "in"
            if ($src -eq $Bind) { $dir = "out" }
            $proto = "IP" + $pr; $sport = ""; $dport = ""; $flags = ""; $info = ""
            $o = $ihl
            if ($pr -eq 6 -and $n -ge $o + 20) {
                $proto = "TCP"
                $sport = $buf[$o] * 256 + $buf[$o + 1]
                $dport = $buf[$o + 2] * 256 + $buf[$o + 3]
                $sq = [uint32]$buf[$o + 4] * 16777216 + [uint32]$buf[$o + 5] * 65536 + [uint32]$buf[$o + 6] * 256 + [uint32]$buf[$o + 7]
                $ak = [uint32]$buf[$o + 8] * 16777216 + [uint32]$buf[$o + 9] * 65536 + [uint32]$buf[$o + 10] * 256 + [uint32]$buf[$o + 11]
                $doff = ($buf[$o + 12] -shr 4) * 4
                $f = $buf[$o + 13]
                if ($f -band 2) { $flags += "S" }
                if ($f -band 16) { $flags += "A" }
                if ($f -band 8) { $flags += "P" }
                if ($f -band 1) { $flags += "F" }
                if ($f -band 4) { $flags += "R" }
                if ($f -band 32) { $flags += "U" }
                $win = $buf[$o + 14] * 256 + $buf[$o + 15]
                $pay = $plen - $ihl - $doff
                if ($pay -lt 0) { $pay = 0 }
                $info = "seq $sq ack $ak win $win data $pay"
            } elseif ($pr -eq 17 -and $n -ge $o + 8) {
                $proto = "UDP"
                $sport = $buf[$o] * 256 + $buf[$o + 1]
                $dport = $buf[$o + 2] * 256 + $buf[$o + 3]
                $ul = $buf[$o + 4] * 256 + $buf[$o + 5]
                $info = "data " + ($ul - 8)
                if ($sport -eq 53 -or $dport -eq 53) { $proto = "DNS" }
                elseif ($sport -eq 443 -or $dport -eq 443) { $proto = "QUIC" }
                elseif ($sport -eq 123 -or $dport -eq 123) { $proto = "NTP" }
                elseif ($sport -eq 67 -or $dport -eq 67 -or $sport -eq 68 -or $dport -eq 68) { $proto = "DHCP" }
                elseif ($sport -eq 5353 -or $dport -eq 5353) { $proto = "MDNS" }
                elseif ($sport -eq 1900 -or $dport -eq 1900) { $proto = "SSDP" }
            } elseif ($pr -eq 1 -and $n -ge $o + 4) {
                $proto = "ICMP"
                $it = $buf[$o]; $ic = $buf[$o + 1]
                $nm = "type $it code $ic"
                if ($it -eq 0) { $nm = "echo reply" }
                if ($it -eq 8) { $nm = "echo request" }
                if ($it -eq 11) { $nm = "ttl exceeded" }
                if ($it -eq 3) { $nm = "unreachable code $ic" }
                $info = $nm
            } elseif ($pr -eq 2) { $proto = "IGMP" }
            $ms = [math]::Round(([DateTime]::UtcNow - $t0).TotalMilliseconds)
            $seq++
            $line = "pk|$seq|$ms|$dir|$proto|$src|$sport|$dst|$dport|$n|$ttl|$flags|$info|" + (Hex $buf $n)
            $ring.Enqueue($line)
            while ($ring.Count -gt 240) { [void]$ring.Dequeue(); $dropped++ }
        }
    }
    $now = [DateTime]::UtcNow
    if (($now - $lastFlush).TotalMilliseconds -ge 250) {
        $lastFlush = $now
        [void]$sb.Clear()
        [void]$sb.Append("cap|running|$Bind|$total|$bytes|$dropped`n")
        foreach ($l in $ring) { [void]$sb.Append($l).Append("`n") }
        $tmp = $out + ".tmp"
        [System.IO.File]::WriteAllText($tmp, $sb.ToString(), $enc)
        Move-Item -Force $tmp $out
    }
    if (($now - $lastBeat).TotalSeconds -ge 2) {
        $lastBeat = $now
        if (Test-Path $stop) { break }
        if (Test-Path $beat) {
            if (((Get-Date) - (Get-Item $beat).LastWriteTime).TotalSeconds -gt 12) { break }
        } else { break }
    }
}
try { $sock.Close() } catch {}
Remove-Item $stop -ErrorAction SilentlyContinue
Status "stopped" $Bind
