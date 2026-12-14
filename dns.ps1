# ============================================================
# dns.ps1 — nslookup-style lookup for IPLing's DNS tab.
#   dns.ps1 -Name host-or-ip -Out file [-Server ip]
# Asks the resolver (or -Server) for A, AAAA, CNAME, MX, NS, TXT,
# SOA, CAA and SRV-less basics; for an IP, PTR. Times each query.
# Lines:
#   q|name|server
#   rec|TYPE|owner|data|ttl|section
#   time|TYPE|ms|status
#   done|count
# Resolve-DnsName is locale-free (records are objects).
# ============================================================
param([string]$Name, [string]$Out, [string]$Server = "")
$ErrorActionPreference = "SilentlyContinue"
$enc = New-Object System.Text.UTF8Encoding($false)
function W([string]$path, $lines, [bool]$fresh = $false) {
    $t = (@($lines) -join "`n") + "`n"
    if ($fresh) { [System.IO.File]::WriteAllText($path, $t, $enc) } else { [System.IO.File]::AppendAllText($path, $t, $enc) }
}
function Clean([string]$s) { if ($null -eq $s) { return "" }; return ($s -replace '[\|\r\n]', ' ').Trim() }
$srv = $Server
if ($srv -eq "") {
    $srv = (Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses.Count -gt 0 } | Select-Object -First 1).ServerAddresses[0]
}
W $Out (("q|" + $Name + "|" + $srv)) $true
$parsed = $null
$types = @("A", "AAAA", "CNAME", "MX", "NS", "TXT", "SOA", "CAA")
if ([System.Net.IPAddress]::TryParse($Name, [ref]$parsed)) { $types = @("PTR") }
$count = 0
foreach ($ty in $types) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = "ok"
    $recs = @()
    try {
        if ($Server -ne "") { $recs = @(Resolve-DnsName -Name $Name -Type $ty -Server $Server -DnsOnly -QuickTimeout -ErrorAction Stop) }
        else { $recs = @(Resolve-DnsName -Name $Name -Type $ty -DnsOnly -QuickTimeout -ErrorAction Stop) }
    } catch {
        $status = "none"
        if ("$($_.Exception.Message)" -match "timeout|timed out") { $status = "timeout" }
    }
    $sw.Stop()
    $lines = @()
    foreach ($r in $recs) {
        $t = "$($r.Type)"
        $data = ""
        switch ($t) {
            "A" { $data = $r.IPAddress }
            "AAAA" { $data = $r.IPAddress }
            "CNAME" { $data = $r.NameHost }
            "PTR" { $data = $r.NameHost }
            "NS" { $data = $r.NameHost }
            "MX" { $data = "" + $r.Preference + " " + $r.NameExchange }
            "TXT" { $data = ($r.Strings -join " ") }
            "SOA" { $data = "" + $r.PrimaryServer + " " + $r.NameAdministrator + " serial " + $r.SerialNumber }
            "CAA" { $data = "" + $r.Tag + " " + $r.Value }
            default { $data = "" + $r.NameHost + $r.IPAddress }
        }
        if ($t -eq "" -or $t -eq "0") { continue }
        # only what was asked, plus the CNAME chain that led there
        if ($t -ne $ty -and $t -ne "CNAME") { continue }
        $lines += ("rec|" + $t + "|" + (Clean $r.Name) + "|" + (Clean $data) + "|" + $r.TTL + "|" + $r.Section)
        $count++
    }
    if ($lines.Count -gt 0) { W $Out ($lines) }
    if ($recs.Count -eq 0 -and $status -eq "ok") { $status = "none" }
    W $Out (("time|" + $ty + "|" + [math]::Round($sw.Elapsed.TotalMilliseconds, 1) + "|" + $status))
}
W $Out (("done|" + $count))
