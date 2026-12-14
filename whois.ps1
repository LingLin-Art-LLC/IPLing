# ============================================================
# whois.ps1 â€” WHOIS for IPLing's WHOIS tab (plain TCP port 43).
#   whois.ps1 -Query ip-or-domain -Out file
# Asks whois.iana.org who holds the address or TLD, follows the
# "refer:" to that registry (ARIN, RIPE, APNIC, LACNIC, AFRINIC,
# or the TLD's registry), and for a domain follows the registry's
# "Registrar WHOIS Server" once more. Output:
#   srv|server        (one per server asked, in order)
#   txt|line          (the answer, line by line, last server's)
#   done|bytes  or  err|message
# This asks registries who holds a block; it is not used to place
# anything on the map.
# ============================================================
param([string]$Query, [string]$Out)
$ErrorActionPreference = "SilentlyContinue"
$enc = New-Object System.Text.UTF8Encoding($false)
function W([string]$path, $lines, [bool]$fresh = $false) {
    $t = (@($lines) -join "`n") + "`n"
    if ($fresh) { [System.IO.File]::WriteAllText($path, $t, $enc) } else { [System.IO.File]::AppendAllText($path, $t, $enc) }
}

function Ask([string]$server, [string]$q) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect($server, 43, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(6000)) { $c.Close(); return $null }
        $c.EndConnect($iar)
        $c.ReceiveTimeout = 8000
        $s = $c.GetStream()
        $b = [System.Text.Encoding]::ASCII.GetBytes($q + "`r`n")
        $s.Write($b, 0, $b.Length)
        $ms = New-Object System.IO.MemoryStream
        $buf = New-Object byte[] 8192
        while ($true) {
            $n = 0
            try { $n = $s.Read($buf, 0, $buf.Length) } catch { break }
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            if ($ms.Length -gt 400000) { break }
        }
        $c.Close()
        return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
    } catch { return $null }
}

function FieldOf([string]$text, [string]$key) {
    foreach ($ln in ($text -split "`n")) {
        $t = $ln.Trim()
        if ($t.ToLower().StartsWith($key.ToLower() + ":")) { return $t.Substring($key.Length + 1).Trim() }
    }
    return ""
}

$q = $Query.Trim()
$parsed = $null
$isIp = [System.Net.IPAddress]::TryParse($q, [ref]$parsed)
W $Out ("srv|whois.iana.org") $true
$iana = Ask "whois.iana.org" $q
if ($null -eq $iana) { W $Out ("err|whois.iana.org did not answer (port 43 blocked?)"); exit 1 }
$text = $iana
$ref = FieldOf $iana "refer"
if ($ref -eq "") { $ref = FieldOf $iana "whois" }
if ($ref -ne "") {
    W $Out (("srv|" + $ref))
    $qq = $q
    if ($ref -eq "whois.arin.net") { $qq = "n + " + $q }
    if ($ref -eq "whois.denic.de") { $qq = "-T dn " + $q }
    if ($ref -eq "whois.jprs.jp") { $qq = $q + "/e" }
    $ans = Ask $ref $qq
    if ($null -ne $ans -and $ans.Length -gt 0) { $text = $ans }
    # a thin registry (.com/.net) points at the registrar's own server
    if (-not $isIp) {
        $reg = FieldOf $text "Registrar WHOIS Server"
        if ($reg -ne "" -and $reg -ne $ref) {
            $reg = $reg -replace '^https?://', '' -replace '/.*$', ''
            W $Out (("srv|" + $reg))
            $ans2 = Ask $reg $q
            if ($null -ne $ans2 -and $ans2.Length -gt 40) { $text = $text + "`n" + $ans2 }
        }
    }
}
$res = New-Object System.Collections.Generic.List[string]
foreach ($ln in ($text -split "`n")) {
    $res.Add("txt|" + ($ln.TrimEnd() -replace '\|', '/'))
}
$res.Add("done|" + $text.Length)
W $Out ($res)
