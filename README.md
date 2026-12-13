<p align="center">
  <img src="FunnelWeb.jpg" alt="FunnelWeb Tool Cover Art" width="100%" />
</p>

<h1 align="center">FunnelWeb</h1>

<p align="center">
  <em>A stealth web crawler and offensive-recon analyzer battery for red teamers, pentesters, and security researchers.</em>
</p>

<p align="center">
  <b>Author:</b> Fulcanelli Rosetta &nbsp;·&nbsp; <b>Browser:</b> Patchright (undetected Chromium) &nbsp;·&nbsp; <b>Python</b> 3.10+
</p>

---

> ### ⚠️ Authorized use only
> FunnelWeb is an **active** offensive tool. It crawls, downloads, and actively probes hosts for
> source-disclosure files and public cloud buckets. Run it **only** against systems you own or have
> **explicit written authorization** to test. You are responsible for staying within the scope, rules
> of engagement, and laws that apply to you. The author assumes no liability for misuse.

---

## Table of contents

- [What FunnelWeb does](#what-funnelweb-does)
- [Why it's different (the good stuff)](#why-its-different-the-good-stuff)
- [Architecture: how a run actually flows](#architecture-how-a-run-actually-flows)
- [The modules](#the-modules)
- [Install](#install)
- [Usage](#usage)
- [Output](#output)
- [Stealth &amp; OPSEC deep-dive](#stealth--opsec-deep-dive)
- [Performance &amp; tuning](#performance--tuning)
- [Resume](#resume)
- [External analyzer tools](#external-analyzer-tools)
- [Troubleshooting / FAQ](#troubleshooting--faq)
- [License](#license)

---

## What FunnelWeb does

FunnelWeb drives a **real, stealth-hardened Chromium browser** across a target, collects everything
of interest that the app exposes (documents, JavaScript, PHP, login surfaces, emails, and backend
cloud-storage connections), then runs a **battery of analyzers** over the harvested material. It ends
by writing a single, tidy Excel workbook that puts the actionable findings on the first page.

In one pass it will:

1. **Crawl** the target with a headless, anti-detection browser (adaptive rate-limiting, a worker
   pool, URL-normalized dedup, and a **resumable frontier**).
2. **Harvest** referenced JavaScript, PHP, and documents (PDF/Office/etc.) to disk, because the
   analyzers work on real files, not on the live DOM.
3. **Analyze** the harvest with retire.js, semgrep, jsluice, a regex/entropy secret scanner, login
   detection, PHP source-disclosure hunting, and cloud-bucket detection with public-access probing.
4. **Report** it all to `<domain>/<domain>_report.xlsx`: **At a Glance** (dashboard), **Findings by
   Tool** (per-analyzer sections with tallies), and **Raw Data**, plus a streamed, crash-safe
   `<domain>/report.csv` and the full harvested file tree.

It's built to be run once and hand you a deliverable, not to babysit.

---

## Why it's different (the good stuff)

**🕶️ Patchright, not vanilla Playwright.**
FunnelWeb's browser backend is [**Patchright**](https://github.com/Kaliiiiiiiiii-Vinyzu/patchright),
an *undetected* fork of Playwright. Ordinary headless automation leaks a pile of tells that modern
anti-bot stacks (Cloudflare, DataDome, PerimeterX, Akamai, etc.) fingerprint on: the
`navigator.webdriver` flag, Chrome DevTools Protocol runtime leaks, patched JS objects, telltale
launch flags, and more. Patchright ships a Chromium that strips those signals, so FunnelWeb reads far
more like a genuine browser than a scraper. For red-team recon against WAF-fronted or bot-managed
targets, that's the difference between *"got a real page"* and *"got a 403 / JS challenge / block."*
This is the **default and only** browser backend; there is no vanilla-Playwright mode.

**🪣 Backend cloud-storage discovery.**
Modern apps lean on object storage (S3, Google Cloud Storage, Azure Blob, Cloudflare R2, DigitalOcean
Spaces, Backblaze B2, Wasabi, Firebase Storage), and the bucket URLs leak into page HTML and front-end
JavaScript. FunnelWeb extracts every cloud-storage reference it sees, tags the ones tied to the target
domain, and runs a safe, unauthenticated list check on those to label each **public** or **locked**.
That turns "the app talks to some buckets" into "this bucket is world-readable, tell the client to fix
it." Probing is limited to target-linked buckets so it never hammers third-party infrastructure, and
`--no-cloud-probe` turns the active check off while still reporting what was found.

**🔀 Proxy-aware end to end, for interception, routing, and obfuscation.**
A single `--proxy` routes **both** the browser *and* the file-download engine (aiohttp) through the
same upstream. That means:
- **Interception / logging:** point it at Burp or ZAP and every request (crawl + downloads) lands in
  your proxy history for review, replay, and Repeater/Intruder follow-up.
- **Egress control / obfuscation:** route through a SOCKS/HTTP proxy, a VPN hop, or a redirector so
  the traffic doesn't leave from your box's IP. Point it at a **rotating / pool proxy** and you can
  actually spread the crawl across many exit IPs (see [Performance](#performance--tuning) for why that
  matters at higher worker counts).
- **Redteam pivoting:** chain it through your team's egress proxy so the crawl blends into
  sanctioned infrastructure.

**⚙️ An adaptive rate limiter that protects you from yourself.**
FunnelWeb doesn't just fire a fixed delay. It watches HTTP **429**s over a sliding window and, when
the target starts throttling (8 of the last 20 requests, i.e. 40%), it *escalates* a per-worker delay
up an internal ladder to a **2.0s ceiling**, holds there while emitting periodic "still hitting 429s"
warnings, and *recovers* the delay back down on a clean streak. Individual workers that eat a 429 get
their own cooldown. It **never hard-stops**; it backs off, keeps going, and finishes the run instead
of nuking your session into a hard ban mid-engagement.

**💾 A real resumable frontier.**
Long crawls (schools, big SaaS, sprawling CMS installs) routinely hit **10,000+ pages**. If a run
dies (crash, Ctrl-C, dropped VPN), FunnelWeb reloads its **frontier** (`visited` set + pending
queue) from `frontier.json` on restart and continues from where it stopped, instead of re-crawling
from the seed. Checkpoints snapshot every 250 pages.

**🧰 One tool, a whole analyzer battery.**
Instead of running the crawler, then retire.js, then jsluice, then a secret scanner, then something
for PHP, by hand, FunnelWeb wires them into a single pass and folds every result into one workbook.
Each analyzer **degrades gracefully**: if its external tool isn't installed, it logs
`not installed, skipping` and moves on. No analyzer failure kills the run.

**🔎 PHP source-disclosure hunting.**
For every referenced PHP URL, FunnelWeb probes a set of source-disclosure variants
(`.bak  ~  .phps  .txt  .old  .save  .swp  .orig  .copy  .php.bak  .inc`), the classic backup/editor
artifacts that leak raw server-side source. Anything it recovers becomes semgrep's input for static
analysis. A `.php` page that just renders to HTML has no source to analyze, so FunnelWeb fetches it
(to catch a misconfigured server leaking source) but only saves responses that actually contain PHP
source. (Toggle the variant hunt with `--php-no-hunt`.)

**🧷 Crash-safe by design.**
Findings stream to `report.csv` *during* the crawl (not just at the end), workers write to isolated
shards to avoid lock contention, and the final report is assembled from those shards even if a
post-crawl enrichment step throws. A dead run still leaves you a usable partial.

**🛑 Graceful shutdown.**
First `Ctrl-C` stops **new** crawling but lets in-flight pages finish and then runs the final stages
(harvest, analysis, report) to completion. A second `Ctrl-C` hard-aborts. You don't lose the run by
tapping the brakes.

---

## Architecture: how a run actually flows

```
                          ┌───────────────────────────────────────────────┐
   --url  ─────────────▶  │  SEED CONFIRM  (https→http probe; fail early)  │
                          └───────────────────────┬───────────────────────┘
                                                  ▼
        ┌──────────────────────────  PHASE 1: CRAWL  ──────────────────────────┐
        │  Patchright headless Chromium · N async workers · adaptive limiter    │
        │  URL-normalized dedup · frontier (visited+queue) · checkpoint @250pp   │
        │  per page: extract links, JS refs, PHP refs, emails, login signals    │
        │  findings STREAM to report.csv shards (crash-safe)                    │
        └───────────────────────────────┬──────────────────────────────────────┘
                                         ▼
        ┌──────────────────────  PHASE 2: HARVEST (aiohttp)  ───────────────────┐
        │  download referenced JS  -> js/                                       │
        │  download referenced PHP -> php/  + source-disclosure variant hunt    │
        │  download documents      -> documents/ (+ documents/cdn/)             │
        └───────────────────────────────┬──────────────────────────────────────┘
                                         ▼
        ┌──────────────────────  PHASE 3: ANALYZE (Phase B)  ───────────────────┐
        │  retire.js (vuln JS libs) · jsluice (endpoints/secrets)               │
        │  secret_scan (regex+entropy) · semgrep (PHP static) · login_detect    │
        │  cloud_harvest (bucket refs + public-access probe)                    │
        └───────────────────────────────┬──────────────────────────────────────┘
                                         ▼
        ┌──────────────────────────  REPORT  ──────────────────────────────────┐
        │  merge shards -> report.csv -> at_a_glance.write_workbook()           │
        │  <domain>_report.xlsx :  At a Glance · Findings by Tool · Raw Data     │
        └───────────────────────────────────────────────────────────────────────┘
```

**Two engines, on purpose.** The *crawl* runs on Patchright/Chromium (so it renders JS-heavy SPAs and
survives bot-management). The *downloads* run on **aiohttp**, which is lightweight, concurrent, and far
faster for pulling hundreds of asset files than driving them through the browser. They share one proxy
so your OPSEC posture is consistent across both.

**Cloud references** are collected during the crawl (from page HTML) and during harvest (from the
downloaded JS), then the target-linked ones are probed for public access in the analyze phase, with
each result written as a `Cloud Storage` row and summarized in `cloud_manifest.csv`.

---

## The modules

Ten files, all in one directory. `FunnelWeb.py` imports the rest as siblings.

| File | Role |
|------|------|
| **`FunnelWeb.py`** | The crawler + orchestrator. Owns the Patchright browser, the worker pool, the adaptive rate limiter, the frontier/checkpoint logic, and the phase sequencing. **This is the entry point.** |
| **`js_harvest.py`** | Discovers JavaScript (script `src`, inline refs) and downloads it to `js/`. Broad by design: it grabs third-party/CDN JS too, since that's where supply-chain vulns live. |
| **`php_harvest.py`** | Discovers referenced PHP, downloads it, and runs the source-disclosure **variant hunt**. Keeps only responses that are real PHP source (routed to `php/source/` for semgrep); rendered-HTML `.php` pages are not saved. |
| **`cloud_harvest.py`** | Finds backend cloud-storage connections (S3/GCS/Azure/R2/DO Spaces/Backblaze/Wasabi/Firebase) in page HTML and harvested JS, tags the ones tied to the target, and safely probes those for public access. Writes a `Cloud Storage` finding per bucket plus `cloud_manifest.csv`. |
| **`login_detect.py`** | Identifies login portals. Anchored on a **password field OR a username/email input** (not loose keyword guessing), so it flags real auth surfaces instead of every `/account` page. |
| **`jsluice_scan.py`** | Wraps [`jsluice`](https://github.com/BishopFox/jsluice) to pull endpoints and secrets out of the harvested JavaScript. |
| **`retirejs_scan.py`** | Wraps [`retire.js`](https://retirejs.github.io/retire.js/) to flag known-vulnerable JS libraries in the downloaded scripts (component, version, CVE/GHSA, advisory). |
| **`semgrep_scan.py`** | Wraps [`semgrep`](https://semgrep.dev) for static analysis over any recovered PHP source. |
| **`secret_scan.py`** | Regex + entropy secret detection over harvested files (optionally pretty-printing minified JS first via `jsbeautifier`). |
| **`at_a_glance.py`** | Builds `<domain>_report.xlsx`: the **At a Glance** dashboard, the **Findings by Tool** breakdown (per-analyzer sections + tallies), and the **Raw Data** dump. |

(A tenth helper file, `test_cloud_harvest.py`, is a self-test for the cloud detection patterns: run `python test_cloud_harvest.py`.)

---

## Install

**One command installs everything**: Python deps *and* the external analyzer tools that live in
other ecosystems (npm/go/apt), which `pip` can't reach:

```bash
./setup.sh            # pip deps + Patchright Chromium + retire (npm) + jsluice (go) + exiftool/libmagic (apt)
./setup.sh --check    # report only, shows what's present/missing, installs nothing
```

Then run with `source .venv/bin/activate && python FunnelWeb.py --url https://target`.

**Root / sudo:** the global npm install (`retire`) and the apt installs (`exiftool`, `libmagic1`)
need root. If you're not root and `sudo` exists, `setup.sh` uses it automatically; if you're already
root it runs directly; if there's no sudo at all it falls back to a user-local npm prefix for retire
(and prints the one `PATH` line to add). The slow steps (semgrep, Chromium, jsluice) announce
themselves and show output, so a long run never looks hung.

<details>
<summary>Manual install</summary>

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt      # includes patchright + semgrep
patchright install chromium          # NOT "playwright install"; FunnelWeb uses Patchright
```

**System library** (for `python-magic`): `apt install libmagic1` / `brew install libmagic`

**Non-pip analyzer tools** (install what you need; each analyzer skips gracefully if absent):

| Tool | Used by | Install | Why not pip |
|------|---------|---------|-------------|
| `retire` | retire.js scan | `sudo npm install -g retire` | npm package (Node) |
| `jsluice` | JS endpoint/secret scan | `go install github.com/BishopFox/jsluice/cmd/jsluice@latest` | Go binary |
| `exiftool` | document metadata | `apt install libimage-exiftool-perl` / `brew install exiftool` | Perl program |
| `semgrep` | PHP static analysis | *already in requirements.txt* | ✅ pip-installable |
</details>

---

## Usage

```bash
python FunnelWeb.py --url https://target.example.com
```

| Flag | Meaning |
|------|---------|
| `--url URL` | starting URL to crawl (prompted if omitted) |
| `--workers N` | concurrent crawl workers (default **10**) |
| `--rate-limit R` | base per-worker delay in seconds (default **0.3**); the adaptive limiter tightens this automatically on 429s |
| `--proxy URL` | route **all** traffic (browser + downloads) through a proxy, e.g. `http://127.0.0.1:8080` for Burp, or a SOCKS/rotating upstream |
| `--php-no-hunt` | disable PHP source-disclosure variant probing. The base PHP URL is still fetched, but saved only if it discloses source |
| `--no-cloud-probe` | detect cloud-storage connections but do not actively probe target-linked buckets for public access. Probing is on by default (one safe, unauthenticated list request per target-linked bucket) |
| `--stealth` | **max-stealth mode**: real Chrome (`channel=chrome`) in a persistent context, headed, no-viewport (the Patchright authors' recommended undetected config). By default the headed browser runs in an **invisible virtual display** (no window). Needs `patchright install chrome`, see below |
| `--show-browser` | with `--stealth`, put the real Chrome window **on screen** instead of hiding it (e.g. to watch the crawl or solve a challenge by hand). Ignored without `--stealth` |

**Through Burp (interception):**
```bash
python FunnelWeb.py --url https://target.example.com --proxy http://127.0.0.1:8080
```

**Faster on a big, tolerant target:**
```bash
python FunnelWeb.py --url https://target.example.com --workers 20 --rate-limit 0.2
```

**Stealthy / low-and-slow through a redirector:**
```bash
python FunnelWeb.py --url https://target.example.com --workers 4 --rate-limit 1.0 --proxy socks5://127.0.0.1:9050
```

---

## Output

Everything lands in a `<domain>/` directory in the working directory:

```
<domain>/report.csv              # every finding, streamed crash-safe during the crawl
<domain>/documents/              # downloaded docs (+ documents/cdn/ for CDN-hosted)
<domain>/js/                     # downloaded JavaScript (+ retire/jsluice outputs)
<domain>/php/                    # downloaded PHP (+ php/source/ for disclosed source)
<domain>/cloud_manifest.csv      # every cloud-storage reference found, with access status
<domain>/<domain>_report.xlsx    # At a Glance · Findings by Tool · Raw Data
<domain>/frontier.json           # resumable crawl state (visited + pending)
<domain>/error_YYMMDDHHMM.log    # per-run error log (timestamped; never overwritten on re-run)
```

**The workbook, three tabs:**
- **At a Glance:** the dashboard. Counts (emails, secrets, JS endpoints, documents, PHP source
  disclosed, **retire.js vuln libraries**, semgrep findings, **cloud buckets and public exposures**,
  ...) plus the high-value sections (secrets, retire.js findings, emails) so the first thing you see
  is what matters.
- **Findings by Tool:** a stacked, per-analyzer breakdown (Secret, Retire.js, Cloud Storage, JS
  Endpoint, Login Portal, PHP, semgrep, ...), each section headed with its own tally.
- **Raw Data:** the complete `report.csv`, every row, for when you want to grep the source of truth.

---

## Stealth &amp; OPSEC deep-dive

**Patchright fingerprint hardening.** The reason FunnelWeb uses Patchright rather than Playwright:
headless automation is *detectable*, and detection means blocks, JS challenges, or subtly different
(honeypot) content. Patchright neutralizes the common automation tells (`navigator.webdriver`, CDP
runtime artifacts, patched-object leaks, and give-away launch switches) so the crawl presents like a
normal Chromium user. Against Cloudflare/DataDome/Akamai-fronted targets this is frequently what gets
you a real page instead of a challenge wall.

**One proxy, both engines.** Because `--proxy` applies to the browser *and* aiohttp, there's no leak
path where your downloads bypass the proxy and go out from your real IP while the crawl goes through
Burp. Consistent egress = consistent OPSEC.

**Rotating egress for scale.** A single proxy changes *which* IP the target sees, not the fact that
it's **one** IP, so at high worker counts you'll still trip per-IP rate limits. If you need volume,
point `--proxy` at a **rotating/pool proxy** (many exit IPs). That, not raw worker count, is what lets
you crawl big targets fast without one IP soaking all the throttling.

**The limiter is an OPSEC feature.** Hammering a target into a hard block or a WAF ban is a great way
to burn your access mid-engagement. FunnelWeb's adaptive back-off is deliberately conservative: when
the target pushes back, it eases off and keeps going rather than escalating into a ban.

**Headless + no persistent profile (default).** By default FunnelWeb runs headless Chromium with an
ephemeral context, so there's nothing to clean up between targets.

**Maximum stealth mode (`--stealth`).** For hard targets (aggressive Cloudflare/DataDome/Akamai), the
Patchright authors recommend their "completely undetected" configuration, which `--stealth` switches on:
- **real Google Chrome** (`channel="chrome"`) instead of Chromium, since real users don't run Chromium
  and anti-bot systems know it;
- a **persistent browser context** (a real on-disk profile, kept at `<domain>/.chrome-profile`);
- **headed** (`headless=False`), since headless is itself a detection signal;
- **native resolution** (`no_viewport=True`), and no injected custom headers/user-agent.

Two hard requirements for `--stealth`:
1. **Install real Chrome for Patchright:** `patchright install chrome` (this is *separate* from the
   default `patchright install chromium`).
2. **A display, handled for you.** Headed Chrome needs a display, so by default `--stealth` starts its
   own **invisible virtual display (Xvfb)** and renders the browser off-screen: no window pops up, it
   never grabs your keyboard/mouse, and it works the same on your desktop *and* a headless server,
   with no need to prefix `xvfb-run` yourself. `setup.sh` installs `xvfb` + `pyvirtualdisplay` for
   this. If they're missing, `--stealth` falls back to a **visible** window with a warning. Pass
   **`--show-browser`** when you actually want to see the window (e.g. to solve a CAPTCHA by hand).
```bash
# invisible (default): no window, no focus-stealing
python FunnelWeb.py --url https://target.example.com --stealth
# visible window (to watch / interact):
python FunnelWeb.py --url https://target.example.com --stealth --show-browser
```
(Note: Patchright disables the browser Console API for stealth, which is irrelevant to FunnelWeb.)

---

## Performance &amp; tuning

**Defaults:** 10 workers, 0.3s per-worker base delay. There is **no hard cap** on `--workers`; the
practical limit is your RAM and the target's tolerance.

- **RAM:** each worker drives its own Chromium page (~50-150 MB depending on how JS-heavy the target
  is). 10 workers is comfortable anywhere; ~30-40 wants real headroom; past that you risk thrashing on
  a heavy site.
- **The target and the limiter:** more workers means more concurrent requests from the **same IP**
  (unless you're on a rotating proxy), which trips rate-limits faster; the adaptive limiter then
  tightens every worker's delay in response. So cranking workers on a throttling target buys you idle
  tabs, not speed.
- **Sweet spot:** roughly **15-30** on a decent box against a tolerant target. Beyond that, add exit
  IPs (rotating proxy), not workers.
- **`--php-no-hunt`:** the PHP variant hunt fires ~11 probes per PHP URL; disabling it is the single
  biggest speed lever on PHP-heavy targets (at the cost of source-disclosure coverage).

> **Note:** a run that "feels slow" is often the target rate-limiting you (the limiter tightening),
> not FunnelWeb being inefficient. Watch the `429` / "still hitting 429s" log lines.

---

## Resume

Interrupted runs resume automatically. Re-run with the **same `--url`** and FunnelWeb reloads
`frontier.json` (visited set + pending queue), skips what it already crawled, and continues. A
mismatched seed starts fresh. Checkpoints are written every 250 pages, so at most you lose a little
recent progress, never the whole crawl.

---

## External analyzer tools

FunnelWeb bundles the Python *wrappers*; the underlying analyzer engines are external and installed by
`setup.sh` (or manually). Each is optional: a missing tool just skips that analyzer:

| Tool | Ecosystem | Provides |
|------|-----------|----------|
| `retire` | npm (Node) | vulnerable JS library detection |
| `jsluice` | Go | endpoints + secrets from JavaScript |
| `semgrep` | pip | static analysis over recovered PHP |
| `exiftool` | apt/Perl | document metadata extraction |
| `libmagic` | system lib | content-type sniffing for `python-magic` |

(The cloud-bucket finder needs no external tool; it uses only the Python standard library plus the
`aiohttp` already required for downloads.)

---

## Troubleshooting / FAQ

**Retire.js finds nothing.** Three things must line up: `retire` on PATH, JS actually downloaded
(needs `aiohttp`/`aiofiles`), and the target actually serving a vulnerable lib. If the JS download
phase no-ops, retire has nothing to scan, so check that first. `./setup.sh --check` confirms `retire`
is installed.

**It stalls on the first page.** Usually the seed redirects somewhere out of scope, the first page has
no same-scope links to enqueue, or an early browser error. Check the per-run `error_*.log` and the seed-confirm log
line.

**"It's slow."** See [Performance](#performance--tuning), most often it's the target throttling you
(the adaptive limiter tightening), or the PHP variant hunt on a PHP-heavy target (try `--php-no-hunt`).

**`patchright: command not found` / browser won't launch.** Run `patchright install chromium` (not
`playwright install`). FunnelWeb uses Patchright's patched Chromium, not vanilla Playwright's.

**Downloads produce nothing.** `aiohttp`/`aiofiles` must be installed; the harvest phase runs on
them, separate from the browser. `pip install -r requirements.txt` covers it.

---

## License

FunnelWeb is free software, licensed under the **GNU Affero General Public License v3.0** (AGPL-3.0).
The full text is in [`LICENSE`](LICENSE). In short: you may use, study, modify, and redistribute it,
but if you distribute a modified version, or run a modified version as a network or hosted service,
you must make the corresponding source available under the same license, and you must keep the
attribution intact.

Copyright (C) 2026 Fulcanelli Rosetta.

**Author:** Fulcanelli Rosetta

---

<p align="center"><em>Built for authorized offensive security work. Stay in scope.</em></p>
