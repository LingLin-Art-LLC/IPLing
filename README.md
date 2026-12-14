# IPLing

An IP and networking instrument written in [Ling](../ling), drawn in the Ling
Design System that [LINGSYS](../LingApps/ling-sys) uses: line work on black,
seven semantic hues, crosshatch as the only fill. Every page has its own voice.

```
ling run main.ling          # the instrument (Windows; LingOS with what its kernel offers)
ling run ipling.ling        # the original 3D atlas, documented further down
```

Run it from this folder.

## Pages

Use keys `1`–`9`, click a page, or press `TAB` to cycle. Click a field to type into it,
then press Enter to run. Esc leaves the field.

| Page | What it shows | Where the data comes from |
|---|---|---|
| OVERVIEW | receive/send dials, a small latency map, TCP state ring, counts, throughput, a live feed of opened and closed flows | `collector.ps1` |
| MAP | the latency-space map. Distance is the minimum ping (log rings, 1 to 400 ms). Bearing is the sector of the registry that issued the address. Click a host for its card, then PING / TRACE / DNS / WHOIS it | netstat, .NET Ping |
| CONNS | every TCP connection, sortable by column. Bars per process and the listening ports | `netstat -ano` |
| PING | ICMP twice a second: RTT trace with losses in red, sonar, min/avg/max/jitter/TTL, a histogram, the last 60 probes | `ping.ps1` |
| TRACE | hop ladder (three probes per hop on a log axis, the jump between hops), hops named by reverse DNS, and the path drawn as a chain. Click a hop to WHOIS it | `trace.ps1` |
| DNS | A / AAAA / CNAME / MX / NS / TXT / SOA / CAA (PTR for an address). A record graph, query times, and answers with TTL bars. You can name a resolver | `dns.ps1` |
| WHOIS | port 43: IANA, then the registry, then a domain's registrar. A holder card, where the block sits in IPv4 space and in its /8, and the raw answer | `whois.ps1` |
| PACKETS | without capture: TCP / UDP / ICMP / retransmit rates. With **START CAPTURE . ADMIN**: every IPv4 packet with protocol mix, packets per second, a layer-by-layer view and a hex dump of the first 64 bytes | `capture.ps1` |
| IFACE | each interface (address, gateway, DNS, MAC, link, totals, traffic) and the ARP neighbours. Click a neighbour to ping it | collector |

The collector rewrites `netcache/net.txt` about once a second. It uses
`netstat -ano` and .NET counters only, because the CIM cmdlets take seconds and
the text tools print in the system language. Every helper script exits by itself
once `app.beat` goes stale.

**Packet capture** uses a raw socket in receive-all mode (`SIO_RCVALL`), and
Windows allows that only for an administrator. So `capture.ps1` runs only after you
press the button and accept the UAC prompt. It sees IPv4 on the interface that
carries the default route. It keeps the newest 240 packets in `netcache/pkt.txt`,
with only the first 64 bytes of each. It stops on STOP, when the app quits, or
after 12 s without a heartbeat.

**Nothing asks a service where an address is.** The map uses measured pings
and a built-in first-octet registry table. DNS and WHOIS contact resolvers and
registries only when you ask, on their own pages.

## Sound

The active page chooses the paradigm. The other pages' voices drop to a whisper.

| Page | Paradigm |
|---|---|
| OVERVIEW | clockwork: tick-tock paced by live connections over a root-and-fifth drone that follows throughput |
| MAP | constellation: a pentatonic chime per new host (the note comes from its registry), soft pops as traffic lands at home, a sine drone that sinks with the mean distance |
| CONNS | loom: a tick for each flow that opens, a tock for each that closes, a low reed underneath |
| PING | sonar: each reply a sine pitched by its round trip, a thud when a probe is lost, a tick as the arm passes twelve |
| TRACE | descent: each hop a chime one step down the scale, the drone deepening with the path |
| DNS | chimes: one per answer, staggered, the note chosen by record type |
| WHOIS | bells: one per registry asked, a chord when the answer is in |
| PACKETS | rain: pops at the packet rate; captured SYNs tick, FINs and RSTs tock |
| IFACE | choir: one sine voice per interface, pitched by its traffic |

CONTROLS has SOUND, and VOL from 0 to 6 (the `-` and `=` keys too). SPD sets motion, TXT sets the script.

## LingOS

`Ling.toml` packages the same `main.ling` for LingOS (x86-64 and the Pi). The
kernel gives apps their network settings (`os_net_get`), byte counters
(`os_info net_rx/net_tx`) and its own step-by-step path test (`os_net_test`:
ARP to the gateway, TCP, DNS, HTTPS). So there, OVERVIEW and IFACE are live, and
PING, TRACE, DNS, WHOIS and IFACE offer **RUN THE TEST**. The kernel does not
list sockets or hand frames to apps, so the map shows only home and CONNS stays
empty. English text falls back to the kernel's 8x8 font, and arcs are drawn from
lines, as in LINGSYS.

## Files

    main.ling        tabs, controls, the loop
    lds.ling         the Ling Design System (shared with LINGSYS)
    util.ling        formatting, registries, ports, stored lists
    netdata.ling     collectors, jobs, parsing, LingOS sources
    charts.ling      line charts, share rings, dials, fields, buttons
    tabs_live.ling   OVERVIEW, MAP, CONNS
    tabs_tools.ling  PING, TRACE, DNS, WHOIS, PACKETS, IFACE
    sound.ling       the paradigms
    *.ps1            the Windows helpers
    netcache/        runtime files, safe to delete

---

# IPLing Atlas (the original 3D map, `ipling.ling`)

A live 3D map of every IP your machine is talking to, written in
[Ling](../ling). It draws a **fictional world laid out in latency space**: home
is at the centre, and how far away something sits is its measured ping.

![preview](preview.png)

```
ling run ipling.ling                 # JIT (default)
ling run ipling.ling --home TH       # override home country (ISO code)
ling run --interp ipling.ling        # interpreter: slower, better error messages
```

Run it from this folder (fonts load from `../ling/assets/fonts`).

## Where the data comes from (no outside lookups)

| What | Source |
|---|---|
| Remote IPs, ports, state, PID | `netstat -n -o`, every 4 s |
| Process names | `tasklist`, every 15 s |
| Distance from home | `ping`. The **minimum** RTT is the radius (log scale, rings at 1–400 ms) |
| Routes | `tracert -d`, running in the background for every host, 2 at a time, refreshed every 5 min |
| Home country | Windows time zone (`tzutil /g`), or `--home` |
| Rough direction | Built-in registry table: first octet → ARIN / RIPE / APNIC / LACNIC / AFRINIC |
| Nearby Wi-Fi (tab 3) | `netsh wlan show networks mode=bssid` + `show interfaces`, every ~5 s |

## How a host gets placed

1. **Registry prior.** The owning registry gives candidate countries, and the one
   whose expected RTT fits the measured min ping wins.
2. **Physics check.** Fibre carries a signal about 100 km per ms of RTT. If the
   ping is too fast for every registry candidate, the address is a CDN or
   anycast edge, so it's re-homed to whatever fits the latency. The detail
   panel then says `edge node: ARIN block, but 29ms is too close`.
3. **Triangulation.** With one vantage point you have two sides of each triangle
   (home→A and home→B, from ping). The third side comes from traceroute. The last
   router both paths share is where they split, so
   `d(A,B) ≈ 0.7·((rttA − rtt_split) + (rttB − rtt_split))`.
   The law of cosines turns that into the angle between A and B, and bearings
   are relaxed a few hosts per frame. The registry prior only sets overall orientation.
4. **Landmarks.** Put IPs whose location you know in `landmarks.txt`
   (`ip | lat | lon | label`). They are pinged and traced like everything else,
   but their bearing is pinned, so hosts that share routers with them get
   triangulated against a fixed point. Use unicast boxes; anycast DNS makes a
   poor landmark.

The country a host shows is whichever fictional land its final position falls on.

## The map

Seven colour-coded regions, each a slightly off version of the real one:
**Nordameria, Sudameria, Eurovia, Afrigo, Midrasia, Asyndra, Oceanthe**. There are ~120
countries with lookalike names (Amerigon, Dourmark, Frankonne, Nippora, Chynna,
Ostralia…). Each country sits where its real counterpart would be in
*milliseconds* from your home, with noisy weighted-Voronoi coastlines, so the
shapes come out warped and different from the real world.

Pillars show hosts: height is the connection count and colour is latency
(cyan <10, green <40, lime <90, yellow <160, orange <260, red 260+, pink lost).
Glowing packets ride each arc at a speed set by the ping. Hosts that time out
drift to the outer fog ring.

## Watching for new IPs (pop-ups)

IPLing keeps a baseline of everything this machine normally talks to in
`ipling_cache/baseline.txt` (one line per IP: `ip|process|port|registry`). On the
**first run it learns quietly for 90 s**. After that, any remote IP that isn't in
the baseline gets a score:

| Signal | Points |
|---|---|
| IP never seen before | +1 |
| whole /16 network never seen (public IPs) | +1 |
| program never went online before | +2 |
| program unknown (PID gone before `tasklist` saw it) | +1 |
| **inbound**: remote side connected to a port you're listening on | +2 |
| port outside the everyday set (80, 443, 53, 993, 22, ...) | +1 |
| first contact with that regional registry | +1 |

A score of **3 or more** pops up an alert: amber for "unusual" and red at 5+ for
"suspicious". Each alert shows the program, the direction, the IP, the fictional
country and the reasons. Click a pop-up to jump to that host, use its `x` to
dismiss it, or press **X** to clear them all. Flagged hosts get a pulsing red
ring on both maps. Every alert is also written to `ipling_cache/alerts.log`.
After alerting once, an IP joins the baseline. Delete `baseline.txt` to relearn
from scratch.

Connections to this machine's own addresses are ignored. Connections already
closing (PID 0) show up as `closing (TIME_WAIT)` and never count as a "new program".

## Programs tab

Press **2** (or **P**) for a second map that shows *who* is talking, instead of
*where*. Each program (merged across its PIDs) is a hub on an inner ring, and its
remote hosts fan out from it in its own colored sector. Their distance is the ping,
using the same latency rings as the atlas. Packets flow hub→host for outbound
connections and host→hub for inbound. The side list shows each program's
connections, hosts, average ping, an `IN` marker if it accepts inbound
connections, and an alert count. Click a program to see its PIDs, the regions it
reaches, and every remote IP with its land, ping and port.

Windows only exposes per-process *connections*, not per-process bytes, without
admin tracing (ETW). So "who is sending" here means who holds the
connections, not traffic volume.

## Wi-Fi tab

Press **3** for a radar of the Wi-Fi networks around you. Each access point
(BSSID) is a pillar: height is its signal and colour its band (orange 2.4 GHz,
cyan 5 GHz, violet 6 GHz). Distance from the centre is a rough metre estimate
from signal loss (log-distance path loss). Walls skew it, and Windows gives no
bearing, so each network gets its own sector.

Access points that share your channel (overlapping 2.4 GHz channels, or the
same 80 MHz block on 5/6 GHz) send **red arcs** at you. The title panel sums them
into an *interference* score, and the **channel crowding** chart shows how busy
each channel is, with the quietest of 1/6/11 and of the 5 GHz blocks marked `best`.

**Blocking a network.** Select it (click it or use TAB) and press **K**, or click
`block` in the list. A blocked SSID turns grey with a red X, moves to the bottom
of the list, and no longer counts toward interference or the `best` pick. Its
share appears as a grey ghost on the chart. **V** hides blocked networks
entirely. The list lives in `wifi_block.txt` (one SSID per line,
case-insensitive, `(hidden)` for nameless networks). Blocking here only changes
what IPLing counts. It can't stop the radio signal itself.

## Sound

IPLing plays the atlas as 3D positional audio through `ling-audio` (the
listener sits at the camera pivot, so the soundscape pans and fades as you
orbit and pan).

- **Additive voices.** The 8 busiest, closest hosts (the selected one always
  included) each get a voice built from 5 sine partials, placed at its pillar.
  - *Pitch* is latency on a pentatonic ladder, from about 1.7 kHz for a
    LAN-close host down to 110 Hz for a 400 ms host.
  - *Brightness*: more connections light up more partials.
  - *Timbre*: internet hosts use the harmonic series and LAN hosts odd
    harmonics only (hollow). Hosts that raised an **alert** get stretched,
    bell-like partials with a 4D wobble, so they sound out of tune.
  - Each region has its own spectral tilt, and *jitter* becomes vibrato.
  - Hosts that time out hiss from the fog ring.
- **Ticks and tocks.** Each glowing packet **ticks** at the host's pillar when it
  arrives, and **tocks** at home when the reply lands. The gap between them is
  the ping you hear. Only voiced hosts tock, so home doesn't turn into a clatter.
- **Home drone.** Home breathes a low A drone (sub-octave, fifth, and a
  detuned saw pair through a slowly sweeping filter). It swells and brightens
  with the total connection count. The selected host gets its own low drone at
  its pillar.
- **Chimes.** A host's first ping reply strikes a wind chime at its pillar. A
  new alert rings two low bells a tritone apart from the offending host.
  Selecting a host sounds a singing bowl at its pitch.
- **Binaural 3D (HRTF).** On by default, and best on headphones. Every voice
  gets interaural time delay, head shadow, pinna/elevation notches, rear
  darkening and air absorption, so you can hear above/below and front/behind,
  not just left/right. **J** switches to plain stereo panning and back.
- Selecting a host brings it forward and ducks the others. Other tabs keep
  the atlas soundscape quietly in the background.

**M** toggles sound. `--sound 0` starts muted. `--hrtf 0` starts in plain stereo.

## Controls

| Input | Action |
|---|---|
| drag / Q E / ↑ ↓ | rotate and tilt |
| right-drag / WASD | pan |
| wheel / `-` `=` | zoom (the wheel scrolls the list when over it) |
| 1 / 2 / 3 / P | Atlas / Programs / Wi-Fi tab / cycle |
| K / V | Wi-Fi tab: block or unblock the selected SSID / show or hide blocked |
| click, TAB / N / B | select a host (a program on the Programs tab) |
| X | dismiss all alert pop-ups |
| T | retrace the selected host now |
| F | fly to the selected host |
| L | labels: busy hosts / all / none |
| O | sort list: connections / nearest / region |
| M | sound on / off |
| J | binaural 3D (HRTF) / plain stereo |
| SPACE | auto-spin, R reset view, H hide help, Esc quit |

Extra flags for testing: `--select <ip>`, `--view 1` or `--view 2` (start on Programs or Wi-Fi), and `--shot <seconds>` to save a
screenshot and quit.

Logs from the background tools go to `ipling_cache/`.
