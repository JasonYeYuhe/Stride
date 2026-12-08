# Stride Server Deployment

Runs alongside ColorArchive on an **Azure VM** — `172.207.80.109`, Ubuntu 24.04 LTS,
SSH as `azureuser` (sudo, no password). Migrated off the DigitalOcean droplet
`143.198.85.72` on **2026-08-29**; DNS now points only at Azure. The droplet was
**destroyed on 2026-08-30**, and its copy of `stride.db` with it.

> This file said until 2026-09-26 that the droplet had been kept as a rollback target
> still holding a stale `stride.db`. The owner's ledger (`~/Documents/credits.md`,
> DigitalOcean row) records it destroyed on 08-30 after the last files were archived,
> with the account left holding no droplets, snapshots, volumes or reserved IPs; the
> DigitalOcean credit expired on 08-31, so a surviving droplet would have started billing
> the card on file in September. On 2026-09-26 the address answered ping but timed out on
> 22, 80 and 443 — the droplet had sshd and nginx open to the world, so that is not it,
> most likely another customer on a recycled IP. The one check no agent can make (the Mac
> has no `doctl` token): the DigitalOcean console's Droplets page should be empty, and the
> September invoice (due 1 October) should be $0.00. Also run
> `ssh-keygen -R 143.198.85.72` — `~/.ssh/known_hosts` still trusts three keys for an
> address someone else may now own.

```bash
ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109
```

> `IdentityAgent=none` is not optional for unattended sessions — the 1Password SSH
> agent will otherwise hang the connection forever with no prompt.

## Deploying — five steps, in this order

1. tests on the Mac, 2. diff the host, 3. rehearse on a copy of production, 4. back up,
5. rsync, restart, verify. Steps 2 and 3 are the ones that have each saved a deploy; skip
neither.

### 1. Tests

```bash
cd server && npm test && npm run typecheck     # CI runs the same two on every server change
```

### 2. ⚠️ Diff the host against the repo BEFORE you rsync

The host has held changes that were never committed. On 2026-09-09 a deploy was
one command away from reverting a live security fix: production's `index.js` was
1160 bytes larger than the repo's because someone had bound the listener to
`127.0.0.1` on 2026-07-27 and not pushed it. Overwriting it would have re-exposed
port 3002 to the internet, and with `trust proxy` set, a direct caller can forge
`X-Forwarded-For` and defeat every per-IP rate limit — including the one on the
unauthenticated magic-link endpoint, whose Resend key is shared with ColorArchive.

Always dry-run first and read the itemised output. `s` means the content differs;
`t` alone is just an mtime.

```bash
rsync -avzn --itemize-changes \
  --exclude node_modules --exclude '*.db' --exclude '*.db-shm' --exclude '*.db-wal' \
  --exclude .env --exclude test --exclude SYNC_PAUSED --exclude .DS_Store \
  -e "ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519" --rsync-path="sudo rsync" \
  server/ azureuser@172.207.80.109:/root/stride-server/
```

`SYNC_PAUSED` is the [pause switch](#pausing-sync)'s flag file. Carried to the host it would
pause every user; and since this rsync has no `--delete`, excluding it also means a deploy
never removes a pause someone set on the host during an incident. Both excludes must be in
the dry run *and* the real run below, or the dry run is not showing you what will happen.

For every file marked `s` that you did not change yourself, diff it and port the
host's version into the repo first:

```bash
ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109 \
  'sudo cat /root/stride-server/index.js' > /tmp/prod_index.js
diff /tmp/prod_index.js server/index.js
```

### 3. Rehearse on a copy of production — must pass before the real rsync

```bash
scripts/rehearse_server.sh      # ends "✓ rehearsal passed — safe to deploy", exit 0
```

It copies the working tree's `server/` and an online `.backup` of the live `stride.db` into
`/root/rehearsal-<stamp>` on the host, boots that copy on `127.0.0.1:3199` with no `.env`
(no Sentry, no email, no APM), runs [`ops/rehearsal-checks.js`](ops/rehearsal-checks.js)
against it as the App Review demo account, prints the server log and deletes the directory.
The live process and database are never touched. The checks: `integrity_check` on the
migrated copy and the new tables present; `deletion_tombstones.habit_id` / `.entry_date` added
with every existing row NULL; `/health`; the AASA file; the demo token signs in, and the verify
and full-pull answers are `Cache-Control: no-store` with no `ETag`;
a full pull whose `totals` equal its arrays, every entry matched to a habit, every id upper
case; a 1.2.3-shaped snapshot of the real account applying with nothing skipped and bumping
no `updated_at` (which is also the LWW re-feed's negative case on real rows: the demo rows carry
millisecond stamps, so the whole-second echo is strictly older with the same values); a pull
with `ios/1.3.1(19)` serving fixed-width millisecond stamps for the same instants that
`ios/1.3.0(18)` and a header-less pull serve in whole seconds; an unknown-habit entry landing in `skipped.entries`;
an uncheck + re-check of a real demo check-in pushed as `ios/1.3.1(20)`, whose tombstone names the
row's habit and date exactly as stored, and whose deletion a `since` pull holds back from
`ios/1.3.0(19)` and header-less apps but sends to `ios/1.3.1(20)` (E2E S4, below); `cursor_expired` only
with a ≥ 1.3.1 header; a 20-day-old session sliding to 30 days; and the pause flag answering
503 then 200.

Why it is a step and not an option: the test suite's database never has the shapes an
upgraded production database has — columns added by `ALTER TABLE`, rows written by seed
scripts rather than pushes. 1.2.3's rehearsal found all 133 demo entries with a NULL
`updated_at`, which no test could have. Any `FAIL` line, or a non-zero exit: do not deploy.
Rehearse again after porting anything from step 2, because the rehearsal runs the working
tree.

### 4. Back up

```bash
sudo sqlite3 /root/stride-server/stride.db \
  ".backup /root/backups/stride-predeploy-$(date +%Y%m%d-%H%M%S).db"
```

(Kept until deleted by hand — `backup.sh`'s retention matches only the nightly files.)

### 5. Deploy, restart, verify

```bash
rsync -avz --itemize-changes \
  --exclude node_modules --exclude '*.db' --exclude '*.db-shm' --exclude '*.db-wal' \
  --exclude .env --exclude test --exclude SYNC_PAUSED --exclude .DS_Store \
  -e "ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519" --rsync-path="sudo rsync" \
  server/ azureuser@172.207.80.109:/root/stride-server/
```

then restart, and check from the Mac (the loopback check only means something from outside):

```bash
ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109 \
  'sudo pm2 restart stride-server --update-env'
curl -s -o /dev/null -w '%{http_code}\n' https://stride-api.colorarchive.me/health   # 200
curl -s -m 5 -o /dev/null -w '%{http_code}\n' http://172.207.80.109:3002/health      # 000 = loopback bind intact
curl -sI https://stride-api.colorarchive.me/.well-known/apple-app-site-association \
  | grep -iE '^HTTP|^content-type'                                                    # 200, exactly application/json
```

The AASA file (the server half of one-tap sign-in from the email link) must come back `200`
with `Content-Type: application/json` and nothing after it — no `; charset=…`, no redirect,
no auth. The app sets that header itself; what can break it is nginx, if a `location` rewrites
or redirects `/.well-known/` or adds a charset. Apple's CDN caches the file for hours, so a
bad answer outlives the fix. The rehearsal checks the app on `127.0.0.1`; only this `curl`
checks the path through nginx.

Then from the Mac, `scripts/check_demo_account.sh` should exit 0.

After a deploy that changes the pull's timestamps (1.3.1's millisecond pull, DEV-PLAN-1.3.md
M2 acceptance 7), check both forms through nginx as the demo account. The token is read from
the host and never printed; the session is signed out at the end:

```bash
DEMO_TOKEN="$(ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109 \
  'sudo grep "^DEMO_TOKEN=" /root/stride-server/.env | cut -d= -f2- | tr -d "\"\r"')"
S="$(curl -s https://stride-api.colorarchive.me/v1/auth/verify -H 'Content-Type: application/json' \
  -d "{\"token\":\"$DEMO_TOKEN\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["sessionToken"])')"
pull() { curl -s https://stride-api.colorarchive.me/v1/sync/pull -H "Authorization: Bearer $S" \
  -H "X-Stride-Client: $1" | python3 -c 'import sys,json;print(json.load(sys.stdin)["habits"][0]["updatedAt"])'; }
pull 'ios/1.3.1(19)'   # …:SS.mmmZ
pull 'ios/1.3.0(18)'   # …:SSZ
pull ''                # …:SSZ — an empty header is a legacy app, like none at all
curl -s -D - -o /dev/null https://stride-api.colorarchive.me/v1/sync/pull -H "Authorization: Bearer $S" \
  | grep -iE '^HTTP|^cache-control|^etag'   # 200 and cache-control: no-store — no etag line (E2E S9, below)
curl -s -o /dev/null -X POST https://stride-api.colorarchive.me/v1/auth/logout \
  -H "Authorization: Bearer $S" -H 'Content-Type: application/json' -d '{}'
```

After deploying the 1.3.1 server, two more checks, neither needing an account:

- **API answers are not stored** (E2E S9 URL cache, [below](#api-answers-are-never-stored-e2e-s9-url-cache)).
  Every `/v1` answer through nginx carries `Cache-Control: no-store` and no `ETag`; the legal
  pages keep their own validators:

  ```bash
  curl -sI https://stride-api.colorarchive.me/v1/auth/session | grep -iE '^HTTP|^cache-control|^etag'
  #   200, cache-control: no-store — and no etag line
  curl -sI https://stride-api.colorarchive.me/privacy | grep -iE '^HTTP|^cache-control|^etag'
  #   200, cache-control: public, max-age=0, and an etag line: static pages are unchanged
  ```

- **The tombstone migration** (E2E S4, [below](#a-deletion-and-its-same-day-replacement-e2e-s4)).
  Right after the restart the two columns exist and no row that was there before has a value:

  ```bash
  ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109 \
    "sudo sqlite3 /root/stride-server/stride.db 'PRAGMA table_info(deletion_tombstones);'" | cut -d'|' -f2 | xargs
  #   id user_id entity_type entity_id deleted_at habit_id entry_date
  ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109 \
    "sudo sqlite3 /root/stride-server/stride.db 'SELECT COUNT(*), COUNT(habit_id) FROM deletion_tombstones;'"
  #   <n>|0 — every tombstone from before the deploy keeps NULL
  ```

  From then on an entry deletion writes a tombstone that names its habit and day, and a pull
  that held a deletion back says so on its request line (`withheld=<n>`), e.g.
  `sudo pm2 logs stride-server --lines 5000 --nostream | grep -c ' withheld='`.

## Setup on the host

```bash
# Clone or copy server/ to /root/stride-server (the service runs as root)
cd /root/stride-server
npm install --production

# Create .env
cp .env.example .env
# Edit .env with real values

# Start with PM2
NODE_ENV=production pm2 start index.js --name stride-server --update-env
pm2 save
```

## Static Pages

Legal/support pages (privacy, terms, support) live in `server/docs/`.
The source of truth is `docs/` at the repo root — copy them into
`server/docs/` when they change:

```bash
cp docs/*.html server/docs/
```

The server serves these via `express.static` with `extensions: ["html"]`,
so `/privacy` resolves to `docs/privacy.html`.

## Nginx / TLS

Live vhost is `/etc/nginx/sites-enabled/stride-api`, serving
**`stride-api.colorarchive.me`** (port 80 → 301 → 443, TLS from Let's Encrypt):

```nginx
server {
    listen 80;
    listen [::]:80;
    server_name stride-api.colorarchive.me;
    location / { return 301 https://$host$request_uri; }
}
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name stride-api.colorarchive.me;
    ssl_certificate     /etc/letsencrypt/live/stride-api.colorarchive.me/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/stride-api.colorarchive.me/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    location / {
        proxy_pass http://127.0.0.1:3002;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

```bash
nginx -t && systemctl reload nginx
certbot --nginx -d stride-api.colorarchive.me   # renewal: certbot.timer (systemd), active
```

⚠️ **Migration trap, cost a day in August:** if a second reverse proxy sits in front
(the DO droplet forwarding to Azure during cutover), setting `proxy_set_header Host`
at *both* hops sends **two** `Host` headers and Azure's nginx answers `400`. Set it
at one hop only.

## DNS

`stride-api.colorarchive.me` → A record → `172.207.80.109`.
The app's base URL is compiled in at `Stride/Sources/Services/APIClient.swift`
(release) with `http://localhost:3002` for debug builds — changing the hostname
means shipping a new build, so keep the DNS name stable and move the A record instead.

### Email authentication (magic links)

Sign-in is an email or nothing, so the sending domain's DNS is part of the login path.
Resend sends as `hello@stride.colorarchive.me` (`FROM_EMAIL`), DKIM selector `resend`,
envelope sender `send.stride.colorarchive.me` (Amazon SES). Records live at Namecheap
(`colorarchive.me`). Check them with `scripts/ops/check_email_auth.sh` after any DNS change.
State on 2026-09-26:

| Mechanism | Record | Result |
|---|---|---|
| SPF | `send.stride.colorarchive.me TXT "v=spf1 include:amazonses.com ~all"` | present; relaxed-aligned with the From domain |
| Bounce MX | `send.stride.colorarchive.me MX 10 feedback-smtp.us-east-1.amazonses.com` | present |
| DKIM | `resend._domainkey.stride.colorarchive.me TXT "p=MIGf…"` | key published (aligned `d=stride.colorarchive.me`) |
| DMARC | none at `_dmarc.stride.colorarchive.me`; inherits `_dmarc.colorarchive.me "v=DMARC1; p=none;"` | present but not enforcing; no `rua`, so nobody sees reports |
| Root SPF | none on `colorarchive.me` (the root sends no mail and has no MX) | advisory |

Enough for Gmail and Yahoo to accept today (they require a DMARC record, not an enforcing
one). The recommended change touches only the Stride subdomain, where Resend is the only
sender and DKIM always aligns:
`_dmarc.stride.colorarchive.me TXT "v=DMARC1; p=quarantine; adkim=r; aspf=r; rua=mailto:<owner address>"`
(start at `p=none` with `rua` for two weeks if you want to read the reports first). The
root's `p=none` and missing SPF belong to whatever else uses `colorarchive.me`; leave them
unless you know nothing else sends as it.

#### The Resend side: DNS passing proves nothing about sending

**Fixed 2026-10-15.** Stride now sends as `hello@stride.colorarchive.me` from its own Resend team
("u-tokyo", region us-east-1), with its own `RESEND_API_KEY`, so it no longer shares a key or a
quota with ColorArchive. The return path is Resend's current CNAME setup: `send.stride` and
`rsend.stride` are CNAMEs to `send.forge.rmta.net` / `rsend.forge.rmta.net`. `check_email_auth.sh`
accepts it, as well as the older SES MX/TXT form. To rotate the key, the owner runs
`scripts/ops/set_resend_key.sh` (hidden input, test send, automatic rollback); an agent never
handles the key. The history below is why the checks exist.

On 2026-10-12 both sign-in attempts in the retained logs answered 500 with
`Resend validation_error: The stride.colorarchive.me domain is not verified`, while every
record in the table above was still present and `check_email_auth.sh` passed. What the
investigation on 2026-10-13 found:

- Stride's `RESEND_API_KEY` is the **same key as ColorArchive's** (compared by hash with
  `/root/ColorArchive/server/.env`), unchanged since at least June. That Resend account has
  exactly one domain, `colorarchive.org` (verified, region ap-northeast-1, added 2026-04-10).
  `stride.colorarchive.me` is not in it at all, so the DKIM key published above belongs to no
  domain that this key can send from.
- Resend's retained log (2026-09-15 to 10-13, 332 sends) has every send from
  `colorarchive.org` and none from Stride. In `stride.db`, none of the four non-demo accounts
  (created 2026-04-20 to 10-12) has ever synced a habit or appears in `user_clients`.
- Until `441b809` (the 1.3.1 server), a refused send still answered `{ok:true}`: the app said
  "Check your email" and nothing came, with no log line. Since then it is a 500 and a
  `request-link error:` line, which still reaches nobody until `SENTRY_DSN` is set.

So check Resend itself after any change to `RESEND_API_KEY`, `FROM_EMAIL`, the Resend
account or this DNS. In a root shell on the host (`sudo -i`: `azureuser` cannot even `cd`
into `/root`). Neither command prints the key, and each **exits 1 on failure**, with the
reason on stderr:

```bash
cd /root/stride-server
# 1. Is FROM_EMAIL's domain in the key's account, and verified? (Needs a full-access key; a
#    sending-only key answers restricted_api_key, so use 2. alone.)
node -e '
  require("dotenv").config();
  const from = (process.env.FROM_EMAIL || "").replace(/^.*@/, "").replace(/>.*$/, "").trim();
  new (require("resend").Resend)(process.env.RESEND_API_KEY).domains.list().then(({ data, error }) => {
    if (error) { console.error("cannot list domains:", error.name, error.message); process.exitCode = 1; return; }
    const d = data.data.find((x) => x.name === from);
    const line = `FROM domain ${from} -> ${d ? d.status : "NOT IN THIS RESEND ACCOUNT"}`;
    if (d && d.status === "verified") console.log(line);
    else { console.error(line); process.exitCode = 1; }
    console.log("account:", data.data.map((x) => `${x.name}=${x.status}`).join(", "));
  });'
#   FROM domain <domain> -> verified
#   (2026-10-13: "FROM domain stride.colorarchive.me -> NOT IN THIS RESEND ACCOUNT",
#    "account: colorarchive.org=verified")
# 2. Send one magic-link email through email.js itself to Resend's test sink, which accepts
#    it without delivering it anywhere (domain verification still applies).
node -e '
  require("dotenv").config();
  require("./email").sendMagicLinkEmail("delivered@resend.dev",
    { loginUrl: "https://stride-api.colorarchive.me/", expiresInMinutes: 15 })
    .then(() => console.log("sent"), (e) => { console.error("NOT sent:", e.message); process.exitCode = 1; });'
#   sent
```

`node -e` reads `.env` itself. The running process read it at its last restart, so after
editing `.env` run `sudo pm2 restart stride-server --update-env` before trusting either.

## Ports

- ColorArchive: 3001
- Stride: 3002

## Environment

`index.js` reads these (see `.env.example`):

- `NODE_ENV=production` — **required in production.** Disables dev CORS origins and
  hardens error responses. The global error handler never leaks stack traces
  regardless, but production mode is still expected.
- `PORT` — defaults to 3002.
- `FRONTEND_ORIGIN` — the origin this process answers on: CORS allowlist and the host in
  magic-link emails (default `https://stride-api.colorarchive.me`, see `origins.js`; the old
  default had no DNS record).
- `RESEND_API_KEY` — magic-link email delivery, Stride's own Resend team since 2026-10-15
  ([The Resend side](#the-resend-side-dns-passing-proves-nothing-about-sending)). Rotate it with
  `scripts/ops/set_resend_key.sh`, run by the owner.
- `FROM_EMAIL` — the magic link's sender. Its domain must be **verified in the Resend account
  that `RESEND_API_KEY` belongs to**, or every sign-in fails. The default in `email.js`
  (`hello@strideapp.me`) is not a domain in that account either; production always sets this.
- `DEMO_TOKEN` — App Review demo account login token, consumed by `seed-demo.js`.
  Mirrored into the ASC App Review sign-in fields; rotate in both places at once.
- `SENTRY_DSN` — optional for the server, which reports errors to Sentry when it is set;
  `ops/restore-drill.js` reads it too and cannot alert without it. Not set on production
  as of 2026-09-28 (no Sentry project for the server yet) — see
  [Error reporting (Sentry)](#error-reporting-sentry) for turning it on.
- `SENTRY_TRACES_SAMPLE_RATE` — **leave unset.** The default is `0`: errors only, no
  performance transactions. It used to default to `0.1` (and `.env.example` said so), which
  would have sent a transaction for one request in ten, sync included, the day the DSN went in.
  A malformed or out-of-range value also means `0`.
- Datadog APM (`dd-trace`) auto-initializes when `NODE_ENV !== test`; configure
  via the standard `DD_*` env vars (no-op without a local agent).
- Sync switches and limits, all optional and commented out in `.env.example` with their
  defaults: `SYNC_PAUSED`, `SYNC_PAUSE_FILE`, `SYNC_PAUSE_RETRY_AFTER_SECONDS` (900) — see
  [Pausing sync](#pausing-sync); `SYNC_RATE_LIMIT_PER_MIN` (60, per account),
  `SYNC_AUTH_FAILURE_LIMIT_PER_15MIN` (100, per IP, sync requests without a valid session),
  `GLOBAL_RATE_LIMIT_PER_15MIN` (100, per IP, everything except sync). None is set on
  production; the defaults are the intended values.
- `STRIDE_TEST_HOOKS` — **never set on the host.** With `NODE_ENV=test` it mounts
  `POST /__test/sweep-tombstones` (M2's swept-tombstone case) and `POST /__test/entry-date-guard`
  (switches the [entry-date guard](#entry-dates) off and on, for the day-key repair's K1–K3) for
  `scripts/sync_rehearsal.sh`; under `NODE_ENV=production` nothing is mounted even with it set,
  and a mounted route still 404s any request carrying the proxy headers the nginx block above
  sets (`X-Real-IP`, `X-Forwarded-For` — nginx adds neither by default, so keep those lines) —
  see `lib/testHooks.js` and its tests.

### Error reporting (Sentry)

What reaches Sentry once `SENTRY_DSN` is set: every 5xx through the global error handler in
`index.js`, uncaught exceptions and unhandled rejections, and every failed
`POST /auth/request-link` (tag `area=magic-link`) — the magic link is the only way to sign in,
so a broken mail provider locks out every signed-out user and must page someone. 4xx answers
are not reported. `GET /health` failures are not either (the uptime monitor below owns them;
they go to the log as `[health] database check failed: …`).

What an event actually carries (checked against a local fake ingest, 2026-09-28): the
exception with its stack, the tags (`area=magic-link`, or `route=<METHOD> <route pattern>`
such as `PUT /v1/habits/:id` on a 5xx — never an id or a query string), and at most
scrubbed breadcrumbs of outgoing http calls (URL path, method, status). It carries
**no `request` block and no `user`**: `Sentry.init` runs after express is loaded, so the SDK
never gets a per-request scope to fill them from. The same missing scope made every
console line of the whole process — other accounts' `sync user=<id>` lines included — ride
along as breadcrumbs, so console breadcrumbs are dropped entirely.

What does not reach it, by construction ([`lib/sentryScrub.js`](lib/sentryScrub.js), run on
every event, transaction and breadcrumb, with its tests in `test/api.test.js`), should any
of it ever be collected (for example if `Sentry.init` moves above `require("express")`):
request bodies (push bodies hold habit names and notes; auth bodies hold emails and
tokens), every request header except `Content-Type`, `Content-Length`, `User-Agent` and
`X-Stride-Client` (so no `Authorization`, `Cookie` or `X-Forwarded-For`), cookies, query
strings (the URL keeps its path only — `/login?token=` is a live login), the account's email
and IP (`user` would be the account id only), console lines, and anything shaped like a
64-hex token, an email address (any address `/auth/request-link` accepts, non-ASCII
included) or a `Bearer …` credential in exception messages, extra data, tags and
breadcrumbs. `sendDefaultPii` is `false`. dd-trace reports only to a local Datadog agent and
adds nothing to Sentry events.

**Turning it on (owner, once):**

1. In sentry.io (org `jason-yeyuhe`) create project **`stride-server`**, platform
   *Node.js / Express*, default alert "alert me on every new issue", email. (The apps report
   to `stride-apple`; keep the server separate so a server alert is never muted with an app
   one.) In the project's *Settings → Security & Privacy*, turn on **Prevent Storing of IP
   Addresses** and keep **Data Scrubber** and **Use Default Scrubbers** on — a second line
   behind the server's own scrubbing.
2. Add one more alert rule: *An event is captured*, filter *tag `area` equals
   `magic-link`*, action email, action interval 30 minutes. The default rule fires only when
   an issue is first seen (or regresses); a mail outage is the same issue over and over and
   must alert every time it recurs.
3. Copy the project's DSN (*Settings → Client Keys*) into the host `.env` and restart:

   ```bash
   ssh -o IdentityAgent=none -i ~/.ssh/id_ed25519 azureuser@172.207.80.109
   sudo nano /root/stride-server/.env        # SENTRY_DSN=https://…@….ingest.sentry.io/…
   sudo grep -n '^SENTRY' /root/stride-server/.env
   #   exactly one line, SENTRY_DSN=… — if SENTRY_TRACES_SAMPLE_RATE is there (copied from the
   #   old .env.example, which said 0.1), delete that line
   sudo pm2 restart stride-server --update-env
   curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3002/health   # 200
   ```

4. Send a test event through the same init options and scrubbers the server uses, in a root
   shell (`sudo -i`; `azureuser` cannot `cd` into `/root`):

   ```bash
   cd /root/stride-server && node -e '
     require("dotenv").config();
     const Sentry = require("@sentry/node");
     Sentry.init(require("./lib/sentryScrub").sentryInitOptions(process.env));
     Sentry.captureMessage("stride-server: test event", { level: "info", tags: { area: "deploy-check" } });
     Sentry.flush(10000).then((ok) => {
       if (ok) console.log("sent");
       // exit, not exitCode: the request still waiting on a stuck ingest keeps node running.
       else { console.error("NOT sent (flush timed out)"); process.exit(1); }
     });'
   ```

   It prints `sent` (a failure goes to stderr and exits 1), and within a minute the issue
   *stride-server: test event* appears in the project with `environment: production` —
   resolve it. The next 04:10 restore drill also starts sending its cron check-in (monitor
   `stride-restore-drill`, see [Restore drill](#restore-drill)); check it shows up the next
   morning.

Until the DSN is set nothing is sent anywhere: `Sentry.init` and the magic-link report are
both behind `if (process.env.SENTRY_DSN)`, and a failed request-link is only a
`request-link error:` line in the pm2 error log.

## Sync contract — what a client can be told

The full contract is the comment at the top of `routes/sync.js`; this is the operator's view:
which answers exist, and which apps can receive them. `/v1/sync/*` and the legacy `/sync/*`
behave identically.

An app identifies itself with `X-Stride-Client: ios|macos/<version>(<build>)`, e.g.
`ios/1.3.1(19)`, sent from 1.3.0 on. **No header, or one that does not parse, means a shipped
app ≤ 1.2.3**, and those are never sent anything they cannot handle: they push their whole
history on every sync, cannot split a request, and have no handler for a cursor error — for
them a 400 is as fatal as a 413 and a 409 would be an endless loop. **1.3.0 sends the header
but is in the same position** — it still pushes a full snapshot and has no `cursor_expired`
handler — so every gate below is ≥ 1.3.1, and 1.3.0 is treated exactly like the legacy apps.

| Status | `code` | Who can get it | Meaning / what the app does |
|---|---|---|---|
| 200 | — | everyone | Push: `{ok, applied, skipped, skippedReasons}`, plus `aliases` for a header ≥ 1.3.1 when there are any. Pull: arrays + `totals` + `serverTime`, plus `deletionsSince` for a header ≥ 1.3.1 whose full pull asked for it. |
| 401 | — | everyone | `{error:"Unauthorized"}` — no or expired session; sign in again. |
| 400 | `invalid_payload` | everyone | A present field is not an array, or `since` is repeated. A client bug. |
| 400 | `too_many_rows` | header ≥ 1.3.1 | Over 500 habits / 5,000 entries / 200 groups in one push; `limits` says which. Deletion lists are not capped. |
| 409 | `snapshot_required` | header ≥ 1.3.1 | Support asked this account to re-upload everything ([below](#per-account-re-upload)). One-shot. |
| 409 | `cursor_expired` | header ≥ 1.3.1 | Pull `since` older than 355 days (365 − 10 grace). The app does a full pull. |
| 413 | — | everyone | Body over 5 MB. |
| 426 | `client_update_required` | in practice apps ≤ 1.2.2 and 1.1 (no header) | A legacy-shaped push ([below](#legacy-shaped-pushes)): an entry with no `updatedAt` or a habit with no `kind`. Refused whole; nothing in it is written. |
| 426 | `client_update_required` | below 1.3.1: 1.2.3 (no header) and 1.3.0 | An entry whose date is not a real day in 2025-01-01 … UTC today + 2 ([below](#entry-dates)), e.g. a non-Gregorian device's `0008-10-15`. Refused whole; nothing in it is written. From 1.3.1 the entry alone is skipped as `invalid_value`. |
| 429 | `rate_limited` | everyone | Over 60 sync requests/min for the account, or over 100 per 15 min from one IP without a session; `Retry-After`. |
| 503 | `sync_paused` | everyone | The [pause switch](#pausing-sync) is on; `Retry-After`. |

Error bodies added in 1.3 carry a machine `code` always. With a valid header the body is
`{error:<code>, code, message:<sentence>}`; without one it is `{error:<sentence>, code}`,
because 1.2.3 prints `error` verbatim in the Settings footer — a user should read "Too many
sync requests, please try again later", not `rate_limited`. The older errors (401, the
global 429, 413) are unchanged.

**Timestamps on pull.** With a header ≥ 1.3.1, `createdAt` / `updatedAt` go out with
milliseconds in `toISOString()`'s fixed-width form (`2026-09-15T17:33:18.700Z`); to 1.3.0 and
to header-less apps, in whole seconds (`…:18Z`), because apps up to 1.2.2 parse them with a
default `ISO8601DateFormatter` that returns nil on a fraction (the demo account's "created
today" incident), and 1.2.3 / 1.3.0 were built against whole seconds. 1.3.1 needs the milliseconds: served truncated, a remote edit at :18.700
would lose on that device to its own local :18.300. Pushed stamps are stored the same way,
whatever their precision (`…:18Z` becomes `…:18.000Z`), so the edit-time comparison — a string
comparison — stays chronological across old and new apps. An older app's edit is only as
precise as its string: 1.2.3's :18.900 is stored as :18.000 and loses to 1.3.1's :18.400.

<a id="legacy-shaped-pushes"></a>**Legacy-shaped pushes (426, from 2026-10-15).** Apps ≤ 1.2.2 send entries with no
`updatedAt`, and 1.1 sends habits with no `kind`. Accepted, such an entry was stamped "now", won
every comparison, and each full snapshot from that device reverted the notes and values other
devices had written to the days it holds (a 1.1 habit also reset kind, target, unit, schedule and
group). So a push is refused with `426 client_update_required` when any row with an id is one of:
an entry whose `updatedAt` (either casing) is absent or `null` — or, without a valid header, does
not parse — or a habit with no `kind` key. The check runs before anything is written: habits,
entries, groups and all three deletion lists are left as they were. Without a header the sentence
("This version of Stride can no longer sync. Update Stride from the App Store…") is in `error`,
which those apps print in the Settings footer; every one of them pushes before it pulls inside one
`do`/`catch`, so a refused push never reaches the full-pull reconciliation that deletes local
rows. Every app from 1.2.3 on always sends
both fields (a stamp from 1.3.0+ that does not parse — only a hand-edited backup has one — keeps
the old "now" stamp instead of a refusal no update could clear). An empty, groups-only or
deletions-only push says nothing about the app and is answered as before; a 1.2.x device with
habits and no check-ins yet is accepted until its first check-in. One thing the device does lose:
those apps take their deletion queue out before pushing, so a deletion queued on one is not sent
again (the server keeps the row). Counted as `legacy_push_refused` per push and
`habit_without_kind` per habit, and logged as `[sync] push user=<id> refused legacy-shaped push:
<n> entries without updatedAt, <m> habits without kind`, with `legacyRefused=entries:<n>,habits:<m>`
on the request line.

<a id="entry-dates"></a>**Entry dates (X2 guard).** Every shipped build since 1.2.0 builds a
check-in's day key with the device's calendar and writes it with a Gregorian formatter, so on a
device whose system calendar is not Gregorian (th_TH, fa_IR, ps_AF and ar_SA default to one)
2026-10-15 is pushed as `0008-10-15` (Japanese), `2569-10-15` (Buddhist), `1448-05-04` (Islamic),
`5787-02-04` (Hebrew), `2019-02-05` (Ethiopic Amete Mihret) and so on — the full table is in
`docs/X2-non-gregorian-day-keys.md` (m4/1.4.1), section 2. The server used to store any string,
`2026-02-30` included, and hand it to every device on the account. Now an entry date must be
canonical `YYYY-MM-DD` (ASCII digits, zero-padded), a real day (a round trip through `Date.UTC`),
and within **2025-01-01 … the server's UTC today + 2 days** (UTC+14's today is at most one UTC day
ahead). The window, not a 1970–2100 range, is what catches the Ethiopic and Indian (`1948-…`)
keys. A missing date is still `missing_field`. What a refused date does depends on the app:

- **≥ 1.3.1** (valid header): that entry alone is skipped as `invalid_value`, the rest of the
  push applies. Those apps hold the row: kept on the device, never acknowledged (so their full
  pull cannot delete it), not re-sent until edited, and listed in Settings as "A value the
  server doesn't accept". An entry already dropped for another reason keeps it (`tombstoned`,
  `tombstoned_habit`, `missing_field`; the habit checks come first).
- **Below 1.3.1** — 1.2.3 (no header; ≤ 1.2.2 are already refused as legacy-shaped) and 1.3.0
  (header, but none of the 1.3.1 contract): the **whole push** is refused with `426
  client_update_required` before anything is written, with "Stride can't sync some dates on this
  device. Update Stride from the App Store to keep syncing; nothing on this device was changed."
  (in `error` without a header, in `message` for 1.3.0). A row-level skip would cost them the
  row: they read only `ok`, and their next full pull deletes every local check-in the server
  lacks. A 426 is safe for the same reason as the legacy refusal: v1.2.3 and v1.3.0
  `SyncService.sync` push then pull in one `do`/`catch`, a non-2xx throws out of the push, so the
  pull never runs and the deletion queue stays queued. Updating to 1.4.0 turns the refusal into
  held rows.

Rows already stored are **not rewritten** (only the device knows which calendar wrote a key) and
pull is not filtered. The cost: a ≤ 1.3.0 device that has already pulled such a row pushes it
back in every snapshot, and is refused until it updates. So before deploying, run X2's read-only
query on the backup:

```sql
SELECT substr(e.date,1,4) y, count(*), count(DISTINCT h.user_id) FROM habit_entries e
  JOIN habits h ON h.id=e.habit_id
  WHERE e.date<'2025-01-01' OR e.date>date('now','+2 days') OR date(e.date) IS NOT e.date
  GROUP BY y;
```

(`date(x) IS NOT x` is the "real, canonical day" half: SQLite turns `2026-02-30` into
`2026-03-02` and `2026-2-3` into NULL.)

Zero rows is the expected answer (no real account had synced before 2026-10-15). Anything else
is a non-Gregorian user whose other ≤ 1.3.0 devices will be refused; note who before deploying.
Counted as `entry_date_push_refused` per refused push and `invalid_entry_date` per refused entry
(either path); logged as `[sync] push user=<id> refused push: <n> entry dates not a real day in
2025-01-01..<ceiling>` or `[sync] push user=<id> skipped <n> entries as invalid_value: date not a
real day in …`, never a date or an id, with `dateRefused=<n>` or `badDates=<n>` on the request
line.

A device whose clock is more than two days fast (fewer in a time zone ahead of UTC) is refused
too, and how it recovers depends on the version:
- **Below 1.3.1** the whole push is refused while the day is past the ceiling, and goes through
  once the day is inside the window: those apps send their whole store on every sync.
- **From 1.3.1** the check-in stays held after the day arrives. It is sent again only once it is
  edited (a new edit stamp lifts the hold). Full resync does not send held rows, and Settings has
  no Discard for `invalid_value`. Until the edit, it stays under "A value the server doesn't
  accept" and does not reach the account's other devices. Nothing is lost: the row stays on the
  device. Lifting such holds once the date is back in the window would be a client change.

`scripts/sync_rehearsal.sh` runs this rule unmodified, so its fixtures are dated inside the
window: `Scenario.day0` is noon UTC 600 days before today (never before 2025-01-02), and no
scenario spans more than 500 days. The 3,000-entry chunk scenarios (S5, S11) use 6 habits ×
500 days instead of 3 × 1,000. A fixture dated before 2025-01-01 is held or refused like a real
one, so the old 2023 fixtures fail the gate against this server. The one exception is the day-key
repair's K1–K3, which repair rows stored before the guard: their old build's first syncs run with
the guard switched off through the test hook `POST /__test/entry-date-guard` (`lib/testHooks.js`;
test servers only), only to put those keys on the server and onto the second device, and switch
it back on before the 1.4.1 repair and every sync after it. K4 rehearses the guarded path, with
the guard on throughout: the old build's keys are held as `invalid_value` on the device, and its
1.4.1 repair re-keys them in place, lifts the holds and pushes the real days.

**Notes on a day held under two ids.** Entries conflict on (habit, day), so two devices that
checked a day before either pulled the other's hold one row under two ids. Two rules keep the note
(RELEASE-1.4.1.md, Data safety 2):
- A push from the id the row does **not** hold with a `NULL` note keeps the stored note — that
  device has none, it did not clear one; the value is still last-writer-wins. From the id the row
  holds, `NULL` clears the note (the owner removed it), and a non-`NULL` note from either id is an
  edit: the newer one wins.
- When the newer row without a note landed first, the older noted row loses the guard and would
  change nothing; instead its note is copied onto the stored row (only into a `NULL` note, only
  from a non-`NULL` one), the row's edit stamp moves one millisecond past the stored one, and it
  re-feeds. The millisecond is what stops a 1.2.3 / 1.3.0 device, which pushes its whole store
  before it pulls, from re-sending the no-note row at the stored stamp and clearing the note with
  the stored id's `NULL`; one millisecond older, that echo changes nothing and its pull takes the
  merged row. The value stays the newer edit's.

**The LWW re-feed.** A push that loses to a stored edit is still `applied`. When the stored
edit is strictly newer *and* the values differ (as an app would hold them), the push moves
the stored row's `updated_at` to now, so the losing device's next pull brings the winner even
though its cursor is past it (a slow clock stamped its edit earlier than the one it had
already pulled). Both conditions matter: every 1.3.0 snapshot echoes a 1.3.1 millisecond stamp
truncated to seconds with the same values, and must not re-feed. Counted as
`lww_refeed.<habits|entries|groups>` and shown as `refed=` on the request line.

Skipped rows are reported, never silently dropped: `skippedReasons` names why (`tombstoned`,
`tombstoned_habit`, `missing_field`, `row_error`, `not_owned`, `not_owned_habit`,
`skipped_habit`, `unknown_habit`, `invalid_value`). A shipped app ignores all of it — it decodes
only `ok` and re-sends everything next time — so the field is additive. It matters from 1.3.1,
when apps send only what changed and a silently dropped row would be a row that never syncs.

**Entry aliases.** Entries conflict on (habit, day) and the stored row keeps its id, so a day two
devices checked before either pulled the other's check-in is one row under two ids. To a header
≥ 1.3.1, a push whose applied entry landed on such a row says so: `aliases: {entries: {<sent id>:
<stored id>}}`, the key present only when there is one. The app takes the stored id as it
acknowledges. Before, it learnt it only from its next pull, so an uncheck made first queued an id
the server does not hold: the delete matched nothing and the next pull checked the day again. Older
apps still learn the id from that pull. The cost is one indexed read per entry a 1.3.1 app pushes.

**Deletions since (full pull, ≥ 1.3.1).** `GET /v1/sync/pull?deletionsSince=<ISO>` with no `since` adds `deletionsSince: {complete: true, habitIds, entryIds, groupIds}` — the account's tombstones after that time, read in the snapshot's transaction — or `{complete: false}` when the time is past the 355-day horizon or unreadable; a 1.3.1 store's first full pull after the update asks with 1.3.0's cursor, to tell a deletion elsewhere from a row the 1.3.0 server refused. Logged as `deletionsSince=<n>|incomplete`.

`invalid_value` is also an entry date outside the window, for apps ≥ 1.3.1
([entry dates](#entry-dates)); the rest of this paragraph is about numbers.
`invalid_value` (1.3.0 server) is a row with a number no app can produce, which the server used
to store and hand to every device on the account: every app up to 1.2.3 traps on `Int(value)`
at infinity or past 9.2e18 (Today crashed on every launch), and fails the decode of the whole
pull on a fractional or huge Int field. Bounds, in `routes/sync.js` `PUSH_BOUNDS`: entry `value`
and habit `targetValue` finite within ±1e9 — exactly what a 1.3.0 restore accepts
(`DataBackup.maxAmount`, negatives included), so nothing a restore brings back is refused;
habit `sortOrder` a whole number within ±1e15; group `sortOrder` finite within ±1e15;
`reminderHour` 0…23, `reminderMinute` 0…59, `timesPerWeek` 1…7, `activeDaysMask` 0…127, all
whole. Negatives are kept on purpose: no app writes one, but none traps on one either
(`String(Int(-3))` is fine, a negative ring draws nothing, a target ≤ 0 is guarded), whereas
refusing one would cost a restored habit — its entries come back `skipped_habit`, the next full
pull lacks it, and the reconciler deletes it and its check-ins on that device. Absent or `null` still means the column default. Still a 200 — one bad row
never fails a push, for any client. **What a 1.3.1 client does with it (M2): quarantine** — keep
the row locally, stop re-sending it, do not count it as delivered, and send it again only once
the user edits it (a new `updatedAt`); mark it in the sync diagnostics. The planner does not
send the entries of a held habit; an entry that does come back `skipped_habit` or
`unknown_habit` stays pending and is retried (its habit's chunk may not have landed).

Rows already stored before this check are still served on pull (pull is not filtered: a
≤ 1.3.0 app deletes whatever a full pull lacks). Before deploying, count them on the backup:

```sql
SELECT 'entry', COUNT(*) FROM habit_entries WHERE typeof(value) NOT IN ('integer','real') OR abs(value) > 1e9
UNION ALL SELECT 'habit', COUNT(*) FROM habits WHERE typeof(target_value) NOT IN ('integer','real')
  OR abs(target_value) > 1e9 OR sort_order <> CAST(sort_order AS INTEGER) OR abs(sort_order) > 1e15
  OR reminder_hour NOT BETWEEN 0 AND 23 OR reminder_hour <> CAST(reminder_hour AS INTEGER)
  OR reminder_minute NOT BETWEEN 0 AND 59 OR reminder_minute <> CAST(reminder_minute AS INTEGER)
  OR times_per_week NOT BETWEEN 1 AND 7 OR times_per_week <> CAST(times_per_week AS INTEGER)
  OR active_days_mask NOT BETWEEN 0 AND 127 OR active_days_mask <> CAST(active_days_mask AS INTEGER)
UNION ALL SELECT 'group', COUNT(*) FROM habit_groups WHERE typeof(sort_order) NOT IN ('integer','real')
  OR abs(sort_order) > 1e15;
```

All three should be 0. A non-zero count is an account whose ≤ 1.2.3 devices can already crash or
fail to pull. The whole-number checks are not redundant with the ranges: an `INTEGER` column
keeps a pushed `2.5` as REAL, it passes `BETWEEN`, and every app decodes that field as a Swift
`Int`, so one such row fails the whole pull. The `group` line is there because group
`sortOrder` was stored unchecked (`field(g,'sortOrder') || 0`, and Infinity is truthy): a
stored `inf` is served as `null`, and every app decodes a group's `sortOrder` as a
non-optional `Double` — the same whole-pull failure. Pushes can no longer change such a row
(any re-send of it reads `invalid_value`), so it stays until it is repaired by hand.

The request log line carries what an operator needs to answer "what did that device send":
`client=<header or ->`, and for sync `user=… in=… applied=… skipped=… refed=… reasons=…` or
`pull=full|since out=… withheld=…` (`refed` only when the LWW re-feed moved a row, `withheld`
only when a pull held back a replaced entry deletion, below).

### A deletion and its same-day replacement (E2E S4)

Found end to end with the real 1.3.0 (build 19). Unchecking and re-checking a day with no sync in
between deletes entry X and creates entry Y — a new id — for the same habit and day, and a 1.3.1
device pushes both. Every app below 1.3.1 applies a pull's deletions first and then matches each
pulled entry to a local record **by day**; `Habit.records` has no inverse, so the deleted X is
still in the habit's array, Y lands on it, and the save loses Y. That device shows the day
unchecked until a full pull. The server's data is right and those apps cannot be updated, so the
pull no longer sends them that combination: to a client below 1.3.1 (no header, 1.2.x, 1.3.0),
an entry deletion whose habit and day the same response carries under another id is **held
back**. The old app then day-matches its still-live X, re-IDs it to Y and takes Y's value. A
deletion with no replacement in the response is sent as before, and ≥ 1.3.1 gets every deletion,
unchanged. Why "in the same response" is enough is the comment above `replacedEntryDeletions` in
`routes/sync.js`.

**The migration.** To know a deleted entry's day once its row is gone, `deletion_tombstones` gains
two nullable `TEXT` columns, `habit_id` and `entry_date`, copied from the row a sync push (or the
REST uncheck) deletes, exactly as `habit_entries` stored them. It is **additive and idempotent**:
`db.js` adds each column with `ALTER TABLE … ADD COLUMN` only when `PRAGMA table_info` lacks it,
in the startup migration transaction on the first boot after the rsync; nothing to run by hand,
and a second boot changes nothing. No default and no backfill: every existing row keeps NULL (the
day of a row deleted before the deploy left with the row), and a tombstone that names no day is
served exactly as before: the hold-back covers deletions pushed after the deploy. A retried push
that lists a deletion again writes a second row, NULL because the entry was already gone; that
does not undo the hold-back, since an id is held back when any of its rows in the window names
the replaced day. Habit and group tombstones never fill the columns. Rolling the code back leaves
them in place, unused and harmless (the old code names its four columns in every INSERT).

## API answers are never stored (E2E S9 URL cache)

The apps' default `URLCache` kept the `/v1/auth/verify` answer — the live `sessionToken` — and
`/v1/sync/pull` bodies in `Caches/Cache.db`, and revalidated `GET /v1/auth/session` with Express's
weak `ETag` into a `304`. The apps are fixed separately; the server now says it too (`index.js`):

- every answer on `/v1/*` and on the legacy `/sync`, `/auth` and `/habits` mounts — errors, 401,
  429 and 503 included — carries `Cache-Control: no-store`, and their `If-None-Match` /
  `If-Modified-Since` are ignored, so none of them is ever a `304`;
- no `ETag` on anything `res.send` answers (`app.set("etag", false)`; Express has no per-router
  switch): the API, `/health`, `/login` and error bodies;
- `/login`, which shows a live magic-link token, is `no-store` as well;
- unchanged: the legal pages (`express.static` keeps its own `ETag`, `Last-Modified` and
  `Cache-Control: public, max-age=0`, and still answers `304`), and the AASA file, which gets no
  `Cache-Control` from us because Apple's CDN caches it by its own rules.

nginx passes these headers through unchanged; the `curl -sI` in step 5 checks that.

## Database Backups

`stride.db` is the single source of truth for **all** user data. It is gitignored
(never commit it). Four tiers are live, on two machines and two providers:

1. **On-host, daily 03:30**, root crontab → [`backup.sh`](backup.sh)
   → `/root/backups/stride-<YYYY-MM-DD>-<HHMM>.db`, integrity-checked as written,
   14-day retention on those nightly files only. Log: `/root/backups/stride-backup.log`.
   Restored and checked every night at 04:10 by the [restore drill](#restore-drill).
2. **VM → Azure Blob, every 6 h at :10** — ColorArchive's
   `/root/ColorArchive/server/scripts/sync-azure.sh` also uploads `/root/backups/stride-*.db`
   to `colorarchivestu/sqlite-backups`. The VM's managed identity can write there but not
   delete, so a compromised host cannot erase its own backups.
3. **Offsite pull to the Mac, every 6 h**, LaunchAgent
   `com.jason.doharvest.offsite-backup` → `~/Library/do-harvest-offsite/stride/`
   (gzipped, integrity-checked), plus a Google Drive copy. Shared with ColorArchive;
   script is `~/Library/do-harvest-offsite/pull-offsite.sh`, status in
   `last-run-status.txt`. The VM watches the Mac back: ColorArchive's `backup-health.cjs`
   (08:30 daily) emails if the Mac's heartbeat blob goes stale.
4. **Weekly incremental snapshot of the VM's OS disk**, made by the same Mac script — see
   [VM snapshots](#vm-snapshots). It buys rebuild speed, not data safety.

SQLite runs in WAL mode, so backups must use the online `.backup` command — do **not**
`cp` the file while the server is running, and do not judge freshness by `stride.db`'s
mtime, because writes land in `stride.db-wal` and the main file can look untouched for
weeks while the database is busy.

`backup.sh` lived only on the host until 2026-09-26 and was excluded from rsync. It is
in the repo now and deploys with everything else. The repo version differs from the host's
in three ways:

- It runs `PRAGMA integrity_check` on the file it just wrote and logs one line (the log had
  been 0 bytes since the move to Azure, so a cron that had stopped looked like success).
- It refuses to back up a missing or empty `stride.db`, and refuses a copy with no users.
  `sqlite3` on a missing path *creates* an empty database there and backs that up with
  `integrity_check: ok` — fourteen such nights would have aged out every real backup while
  the log said ok, and left an empty `stride.db` at the live path for the server to open.
- Its retention glob matches only the nightly `stride-YYYY-MM-DD-HHMM.db` files — the old
  `stride-*.db` also expired the `stride-predeploy-*` / `stride-preseed-*` rollback points
  after 14 days. Those are now kept until someone deletes them by hand; prune them once the
  release they guarded is settled.

Older backups are pruned only after tonight's passed both checks. A failed night exits 1
into the log and leaves no alert of its own: the 04:10 drill fails the next morning because
tonight's file is missing or bad, and that is what reaches Sentry.

Graceful shutdown (`SIGTERM`/`SIGINT`) checkpoints the WAL before exit, so a
PM2 `reload`/`restart` leaves the DB in a clean state.

### Scheduled jobs (root crontab)

[`ops/crontab.stride`](ops/crontab.stride) lists Stride's lines: the 03:30 backup, the
03:50 demo top-up, the 04:10 restore drill and the 08:20 second top-up, each logging to
`/root/backups/`. It is a
**fragment** — root's crontab also holds ColorArchive's jobs, and `crontab <file>` would
replace them. The block below installs the two new lines (the 03:30 one was already there)
once an rsync has put `backup.sh` and `ops/` on the host. **Done on production 2026-09-27**
(the previous crontab is saved in `/root/backups`; first runs: backup `integrity_check: ok
users: 4`, top-up 43 check-ins added and then 0, drill ok). On a rebuilt host, add the 03:30
line from the fragment too — the block only appends the 03:50 and 04:10 lines:

```bash
sudo chmod 755 /root/stride-server/backup.sh   # cron runs it directly; the .js files run via node
sudo crontab -l > ~/root-crontab.bak-$(date +%Y%m%d)
# Appends the 03:50 and 04:10 lines once; a second run changes nothing.
sudo bash -c 'crontab -l | grep -q ops/restore-drill.js ||
  (crontab -l; grep -E "^(50 3|10 4) " /root/stride-server/ops/crontab.stride) | crontab -'
sudo crontab -l | grep -c stride-server        # 3
diff <(sudo crontab -l | grep -v stride-server) <(grep -v stride-server ~/root-crontab.bak-$(date +%Y%m%d))  # no output: ColorArchive's jobs untouched
```

The 08:20 line (a second top-up after Los Angeles midnight, RELEASE-1.4.1.md Q3a) was added on
production 2026-10-20, by hand after the 03:50 line, with the crontab before and after saved as
`/root/backups/root-crontab-{before,new}-20261020-142220.txt`. On a rebuilt host, add it from the
fragment the same way (`grep -E "^20 8 "`); `grep -c stride-server` then reads 4.

Then run each once by hand, in this order, and read the output:

```bash
sudo /root/stride-server/backup.sh
#   [backup] …Z stride-<today>-<HHMM>.db 311296 bytes integrity_check: ok users: 4
sudo /usr/bin/node /root/stride-server/ops/demo-topup.js --dry-run
#   [demo-topup] …Z DRY RUN <n> check-ins added — Morning Run +k (<from>..<today>), … Journal +k (…)
#   (n is about 4 per day since the last check-in; nothing is written)
sudo /usr/bin/node /root/stride-server/ops/demo-topup.js
#   the same line without DRY RUN; run it again and it says 0 check-ins added
sudo /usr/bin/node /root/stride-server/ops/restore-drill.js --dry-run-sentry
#   [restore-drill] …Z stride-<today>-<HHMM>.db age=0.0h integrity_check: ok foreign_key_check: ok users=4 … users_before=4
#   [restore-drill] …Z dry-run: would send check-in stride-restore-drill status=ok
```

and from the Mac, `scripts/check_demo_account.sh` should now exit 0. Anything else — a
`FAIL:` line, `ERROR:`, a non-zero exit — stop and read it before leaving the cron to it.
The next morning, each log in `/root/backups/` (`stride-backup.log`,
`stride-demo-topup.log`, `stride-restore-drill.log`) should have gained one run.

### Restore drill

[`ops/restore-drill.js`](ops/restore-drill.js), daily 04:10. Copies the newest nightly
backup into a private (0700, `mkdtemp`) temp directory and requires:

- `integrity_check: ok` and an empty `foreign_key_check`;
- `users` > 0, and at least half the users of the night before — a database the server
  re-created empty is a perfectly healthy SQLite file, so without this a lost `stride.db`
  would pass. Habit and entry counts are logged, not judged (a demo re-seed legitimately
  drops hundreds of entries at once);
- a file from the most recent scheduled 03:30 UTC backup, once 20 minutes have passed. So a
  single failed backup night fails that morning's drill; a plain "younger than 26 h" rule
  let yesterday's file (24.7 h old at 04:10) pass. The rule holds at any hour, so a hand run
  needs no flag. The backup time is `BACKUP_AT` in the script — change it with the crontab.

The temp directory is deleted in every case: the copy holds every user's email. A healthy
log line:

```
[restore-drill] 2026-09-27T04:10:01.123Z stride-2026-09-27-0330.db age=0.7h integrity_check: ok foreign_key_check: ok users=4 habits=6 habit_entries=133 habit_groups=0 deletion_tombstones=0 sessions=2 users_before=4
```

On failure it sends a Sentry message and exits 1. On every run it also sends a Sentry cron
check-in (monitor `stride-restore-drill`, schedule `10 4 * * *` UTC), so a drill that stops
running at all raises an alert too. **Both need `SENTRY_DSN` in `/root/stride-server/.env`,
which production did not have on 2026-09-26** (and there was no Sentry project for the
server) — until it is set, the script logs that the failure was not sent anywhere, and only
`/root/backups/stride-restore-drill.log` knows. `--dry-run-sentry` prints what would be sent.

To drill a restore by hand from the offsite tier instead:

```bash
gunzip -c ~/Library/do-harvest-offsite/stride/stride-<date>-0330.db.gz > "$TMPDIR/check.db"
sqlite3 "$TMPDIR/check.db" "pragma integrity_check; select count(*) from users;"
rm "$TMPDIR/check.db"                          # it holds every user's email
```

### App Review demo account top-up

[`ops/demo-topup.js`](ops/demo-topup.js), daily at 03:50 and again at 08:20 UTC, after Los
Angeles midnight. **Never put `seed-demo.js` on a
timer**: it deletes the demo account's sessions and magic-link tokens and re-creates its
habits under new ids, so a scheduled run during a review signs the reviewer out and
replaces everything on their device. The top-up only adds check-ins — for each seeded
habit, from the day after its last entry through the entry-day cap (at most 30 days back),
by that habit's rule:

- a daily habit follows its 30-day pattern in order, each day at its place in a cycle fixed by
  the calendar (`patternIndex`), where `seed-demo.js` and `demo-add-habits.js` lay it down too.
  So any 30 days hold exactly the pattern's count, and only Read 30 Minutes (27) and Journal
  (25) ever reach gate 2's 25 of 30, scoring at least 0.79 wherever the cycle stands. (Until
  1.4.1 the place was picked by a hash of habit id + date, which let a weaker habit reach 25 of
  30 by luck and score 0.72-0.75, an exit 4.)
- "Stretch" (3 times a week) is checked every Monday, Wednesday and Friday, because a per-day
  hash can leave a Monday-to-Sunday week short of three and break its weekly streak;
- a count habit ("Water") is filled at its target, the only value that counts as done;
- a habit whose pattern holds fewer than 25 of 30 is never written on the day that would bring
  the 30 days ending there up to 25. In order that never happens; it only acts while the
  hash-picked days from before 1.4.1 are still in the window, the 30 days after the W8 deploy.

The entry-day cap is min(UTC today, America/Los_Angeles today), the same for all three demo
scripts (RELEASE-1.4.1.md D13): 03:50 UTC is the previous evening in the US, so a UTC date gave
every US reviewer a check-in for tomorrow. It is idempotent (a second run the same day adds
nothing), never deletes, and refuses to run if the account or its seeded habits are missing
("run seed-demo.js first"). Two rules keep it from changing what a reviewer did:

- **Un-checked stays un-checked.** An entry tombstone names the deleted row's habit and day
  (both delete paths, since the 1.3.1 server), and a habit never gets a check-in on or before
  the newest day un-checked on it — not that day, and not an earlier one the fill would read
  again because the habit's last entry moved back. Every other habit is filled as usual, so one
  un-check costs no other habit a day. (The first version skipped just its own hashed ids, and
  re-checked a day the reviewer had cleared whenever that check-in had come from `seed-demo.js`
  or the app. Until W8 the floor was account-wide, at the UTC day of the newest deletion; with
  the cap on the Los Angeles day, that left the reviewer's own day empty on all eight habits.)
  A tombstone with no habit and day is one whose DELETE removed nothing (a retry, an id the
  server never held, an entry of a habit deleted in the same push) and sets no floor;
  production had no tombstones when the 1.3.1 server shipped, so none is older than that. A
  re-seed clears the tombstones.
- **Only habits `seed-demo.js` or `demo-add-habits.js` made**, by identity: since 1.4.1 both
  give a habit the id `demoHabitId(account, name, created_at)`, which no app sends. The six
  seeded before 1.4.1 (random ids, production's) are recognised by name, age (created before the
  30-day window) and the one `created_at` that seed run gave all six, until a habit of that name
  has a demo id (after a re-seed only demo ids count). The habit must also still be what the
  script made (kind, schedule, target): one a reviewer changes is theirs from then on. Never a
  day before the habit's own creation. So a reviewer's own "Stretch", "Morning Run" or
  "Meditate" (template names) from an earlier review, or a "Journal" deleted and added back, gets
  no invented history.

Daily, not weekly: streaks count back from today with one day of grace, so two days after
the last check-in every streak is 0 — `scripts/check_demo_account.sh` exit 3. Before a
submission, run it once by hand and then the check. In a zone ahead of UTC (Tokyo), between
local midnight and the next run (12:50 JST) the newest check-in is the day before yesterday:
daily streaks read 0 and strength ends on an empty yesterday. Run the check in the
afternoon there, and under `TZ=America/Los_Angeles`.

**Adding habits to the live account:** [`ops/demo-add-habits.js`](ops/demo-add-habits.js)
(1.4.1: "Water", a count habit of 8 glasses, and "Stretch", 3 times a week, each with 90 days of
history ending on the cap and three notes). It only inserts: no session, token, tombstone or
existing row is touched, so a signed-in reviewer stays signed in and gets both habits on their
next sync. A habit whose name the account already has is left alone, and the script still exits
0. Run it once by hand, in the W8 deploy after the rehearsal, and only while no review is open:

```bash
sudo /usr/bin/node /root/stride-server/ops/demo-add-habits.js --dry-run
#   [demo-add-habits] …Z DRY RUN 2 habit(s) added — Water +84 check-ins (<first>..<cap>), Stretch +<n> check-ins (…)
sudo /usr/bin/node /root/stride-server/ops/demo-add-habits.js
#   the same without DRY RUN, plus the notes and created dates; a second run says
#   "0 habit(s) added — Water already there, left alone, Stretch already there, left alone"
```

then `sudo /usr/bin/node /root/stride-server/ops/demo-topup.js --dry-run`, which must name all
eight habits (`+k`, or `+0 (current)`); "N habit(s) not from the demo scripts left alone" should
count only the reviewers' own. If one of the original six is missing, its `created_at` is not
the one the other five share: look at the rows before re-seeding. Do the same on the production
copy in the rehearsal. Then `scripts/check_demo_account.sh` (gate 2), in the default zone and
under `TZ=America/Los_Angeles`.

Until the second night after the deploy, every day gate 2 reads was written before it, by the
hash-picked top-up, so it keeps the small chance of exit 4 it had then (8 of 900 simulated
accounts, on Morning Run, Meditate, Drink 8 Glasses or Journal at 25 of 30). That is the old
days, not a fault in the new data, and needs no re-seed. From the second night on, the guard
above and the in-order fill hold it while the hash-picked days leave the window: simulated for
900 random sets of habit ids over 40 nights after a deploy, checked six times a day, gate 2
failed twice (0.748 and 0.749, both in Tokyo before the 12:50 JST run, with hash-picked days
still in the window). From the 31st night on, a habit whose pattern holds fewer than 25 can no
longer reach 25 of 30, which leaves Read 30 Minutes and Journal, in order. If the owner wants it
certain on the deploy day, re-seed instead of adding, while no review is open.

Still re-seed with `seed-demo.js` (`cd /root/stride-server && sudo node seed-demo.js`) if the
account itself is broken (habits deleted, token rotated) — and only when no review is open. It
installs `DEMO_TOKEN` from `.env` and never prints it; without `DEMO_TOKEN` it refuses, unless
`--print-token` asks it to generate one and print it.

**The demo group (1.5.1, O18):** [`ops/demo-add-group.js`](ops/demo-add-group.js) adds the group
"Health" (#34C759) and puts Morning Run, Stretch and Water in it: one inserted group row, and each
member's `group_id` filled only while it is empty. No session, token, tombstone, check-in or other
group is touched; a missing or doubled member stops it with nothing written (exit 1); a second run
changes nothing (exit 0). Run on production on 2026-12-08 after `scripts/rehearse_o18/rehearse_o18.sh`
(a production copy) and a backup (`/root/backups/stride-pre-o18-20261208-202228.db`); then
`check_demo_account.sh` read "sections: Health 90% (3), Ungrouped 74% (5)" in both zones.
**A re-seed leaves the group empty:** `seed-demo.js` re-creates the habits ungrouped and does not
touch `habit_groups`, so the Health row survives with no members (Settings "Health 0", no Health
section on Today, no Health chip in Statistics). `check_demo_account.sh` then fails with exit 5.
Run the script again after any re-seed, while no review is open; it finds the group by name,
leaves it alone and links the three habits:

```bash
sudo /usr/bin/node /root/stride-server/ops/demo-add-group.js --dry-run
#   [demo-add-group] …Z DRY RUN 4 change(s) — group Health added (#34C759, sort order 0), Morning Run linked, …
#   after a re-seed: "DRY RUN 3 change(s) — group Health already there, left alone, Morning Run linked, …"
sudo /usr/bin/node /root/stride-server/ops/demo-add-group.js
#   a second run: "0 change(s) — group Health already there, left alone, Morning Run already in it, …"
```

### VM snapshots

The VM (`apps-prod-vm`, `apps-prod-rg`, japaneast zone 1, `Standard_B2ats_v2`) has one
64 GB Premium SSD (P6) OS disk and no data disks; about 10 GB is used. Since 2026-08-30
`pull-offsite.sh` on the Mac makes an **incremental** snapshot when the newest is over
144 h old and keeps the newest 4 (tag `created-by=pull-offsite.sh`). On 2026-09-26 there were
four: 09-05, 09-11, 09-17, 09-24. There is no Recovery Services vault.

Cost: incremental snapshots are stored as Standard HDD LRS at $0.05/GB-month of *used and
changed* data, not the 64 GB provisioned — the first holds ~10 GB (≈ $0.50/month), each
later one only the week's changes, so four stay well under $1/month, inside the student
credit.

By hand (for example before an OS upgrade):

```bash
az snapshot create -g apps-prod-rg -n "apps-prod-vm-os-$(date -u +%Y%m%d-%H%M)" \
  --source /subscriptions/fef8a4db-affc-4e72-85b4-4380b0b8d829/resourceGroups/apps-prod-rg/providers/Microsoft.Compute/disks/apps-prod-vm_OsDisk_1_97d70ac261724b69a117131d53962684 \
  --incremental true --tags created-by=manual -o table
az snapshot list -g apps-prod-rg --query "[].{name:name,created:timeCreated,incremental:incremental}" -o table
```

The weakness is the trigger, not the snapshot: they stop when the Mac sleeps. That is
already detected (`backup-health.cjs` alarms on a stale Mac heartbeat within a day), and
the data tiers above do not depend on it, so this is left as it is. Azure Backup for the VM
was considered and rejected: a $5–10/month protected-instance fee (by VM size band) plus
vault storage, for a machine whose data already sits in four independent copies. If the Mac
trigger ever becomes a problem, the cheap move is a root cron on the VM itself calling the
ARM snapshot API with the VM's managed identity (IMDS token, no `az` install) — that needs
the owner to grant the identity `Microsoft.Compute/disks/read` + `snapshots/write|read|delete`
on `apps-prod-rg` (it currently holds only Blob Backup Writer on the backups container).

### Uptime monitoring

What exists: a Datadog Synthetics API test on `/health` (`cys-6yb-3pg`, Tokyo, every
15 min, email) — too slow to see a two-minute outage — and Azure metric alert
`prod-vm-down` (VM availability, 1-min evaluation, email via action group
`apps-prod-alerts`), which sees the VM, not the app: a crashed or stopped pm2 process
leaves it green.

The fast check is a **Sentry uptime monitor** (org `jason-yeyuhe` already runs one on
colorarchive.org at a 60 s interval): URL `https://stride-api.colorarchive.me/health`,
GET, interval 1 minute, timeout 10 s, downtime threshold 2, recovery threshold 1, in the
`stride-server` project, alerting the owner by email. Stopping pm2 makes nginx answer 502
at once, so a two-minute stop fails two consecutive checks and raises exactly one alert.
Every plan includes one uptime monitor, which colorarchive.org uses, so this one is
$1/month pay-as-you-go (the plan needs a PAYG budget ≥ $1). Acceptance:

```bash
sudo pm2 stop stride-server; sleep 150; sudo pm2 start stride-server   # expect one alert, then a resolve
```

Rejected: Datadog at 1-minute frequency (≈ 43,000 runs/month, outside what the student
account is known to cover, and editing the test needs the application key that lives only
in 1Password); Azure Application Insights standard tests (5-minute minimum frequency per
location, and the recommended 3-of-5-locations rule can miss a two-minute outage);
GitHub Actions cron (5-minute floor, often delayed much longer).

## Maintenance / GC

A 6-hour timer (and one run at boot) sweeps expired sessions and magic links,
`usage_counters` and `user_clients` rows older than 400 days, and snapshot requests
answered more than 90 days ago (`db.sweepStaleData()` in `db.js`). No external cron needed.

**Deletion tombstones are kept indefinitely.** Sweeping them would let a ≤ 1.3.0 app
resurrect deleted rows: it cannot be told its cursor is too old (it has no
`cursor_expired` handler — 1.3.0 included), pulls past the swept window, and pushes the
deleted rows back with its next full snapshot. Tombstones are about 100 bytes each (an entry's
about 150 from the 1.3.1 server, which also records its habit and day). Sweeping
returns — at 365 days, `sweepStaleData({ tombstoneRetentionDays: 365 })` — only after a 426
minimum-version floor retires ≤ 1.3.0, i.e. a floor of **at least 1.3.1**, and the
[usage report](#usage-report)'s < 1.3.1 cohort is what says when that is.
(Until 2026-09-27 this section said tombstones were swept at 90 days; they were, until M0.)

The three tables M0 added — `sync_snapshot_requests`, `usage_counters`, `user_clients` —
are created on boot with `CREATE TABLE IF NOT EXISTS`; nothing to run by hand.

### Pausing sync

For a day the server cannot take the sync load, or a bad deploy that needs the fleet held
still while it is rolled back. Every `/v1/sync/*` and `/sync/*` request then answers
`503 sync_paused` with `Retry-After`, before any session lookup or body parsing. Shipped
apps show the error in Settings and retry on their next sync, as they do for any failed
sync; from 1.3.1 (DEV-PLAN-1.3.md M2) apps back off with jitter and show "sync paused". Sign-in and everything else keep
working.

```bash
sudo touch /root/stride-server/SYNC_PAUSED                     # pause, Retry-After 900 s
echo 1800 | sudo tee /root/stride-server/SYNC_PAUSED            # pause, Retry-After 1800 s
sudo rm /root/stride-server/SYNC_PAUSED                         # resume
```

Read on every request: no restart either way. `SYNC_PAUSED=1` in `.env` does the same but
needs `pm2 restart --update-env`, so prefer the file. The file is gitignored and excluded
from the deploy rsync (see step 2).

There is deliberately no global "everyone re-upload" switch: every installed app would push
its whole history in the same minute.

### Per-account re-upload

For support: an account whose server copy is missing rows the user still has on a device.
The next push or pull from that account by an app ≥ 1.3.1 gets `409 snapshot_required`, and
that device marks every local row dirty and uploads them all (the client half is M2; until a
1.3.1 build ships, a request just stays pending). Apps before 1.3.1 already push
everything on every sync and leave the request pending for a newer device.

```bash
cd /root/stride-server
sudo node ops/request-snapshot.js <email> [note]   # set it, or re-arm an answered one
sudo node ops/request-snapshot.js --list           # pending, or "answered <time> to <client>"
sudo node ops/request-snapshot.js --clear <email>  # withdraw it
```

Answered is not repaired: the 409 can be lost on the way (a timeout, the app suspended).
Check the account's rows; if the re-upload never came, run it again for the email.

### Usage report

```bash
cd /root/stride-server && sudo node ops/usage-report.js [--days N] [--db path]
```

Active accounts by client version over 7 / 28 / 56 days, the legacy (no header) and < 1.3.1
cohorts, and counter totals by UTC day: `snake_fallback.*` (the snake_case shim),
`habit_without_kind`, `legacy_push_refused` (pushes refused 426 for their shape — the ≤ 1.2.2 / 1.1
devices still trying to sync), `mount.*` (hits on the legacy `/sync`, `/auth`, `/habits` mounts),
`client.*`, and `lww_refeed.*` (the LWW re-feed — not a shim counter; it should stay small, and
one that climbs every day is a device that cannot hold the winner). It opens the database read-only and runs no migrations, so it is safe on the live
host or on a copy. The process flushes its counters hourly and on SIGTERM, so the report
trails live traffic by up to an hour. **These numbers, not a date, decide when the
snake_case shim, the legacy mounts, the 426 floor and tombstone sweeping can go.**
