# Flatline

Flatline keeps watch over your websites and shows, at a glance, which ones are up and which are down. It covers availability only, with no analytics, incident reports or team features. It's free, you run your own copy, and it does one job.

- An overview of every website: status, how long it's been that way, 90 days of daily bars and uptime
- Heartbeats: a server or scheduled job pings Flatline, and silence or a reported failure counts as down
- Alerts by email and ntfy when something goes down and comes back, plus an optional daily summary
- Six months of history per website: when it went down, for how long and why
- A secret, read-only board link to open on a phone or leave on a spare screen
- Import and export of every website's settings as a JSON file
- Down only when it's sure: failures are ignored when Flatline's own connection is the problem

Built with Rails 8.1, SQLite and Solid Queue. No Node and no build step.

## Contents

- [Run your own Flatline](#run-your-own-flatline)
- [Behind your own web server](#behind-your-own-web-server)
- [How deploys work](#how-deploys-work)
- [Updating](#updating)
- [Resetting the password](#resetting-the-password)
- [Rolling back](#rolling-back)
- [Configuration](#configuration)
- [How checks work](#how-checks-work)
- [Heartbeats](#heartbeats)
- [Alerts](#alerts)
- [Importing and exporting websites](#importing-and-exporting-websites)
- [Development](#development)

## Run your own Flatline

You need a GitHub account, a fresh **Ubuntu 24.04 or 26.04 LTS** (or **Fedora**) server with at least 1 GB of RAM that you can reach over SSH, and a (sub)domain whose DNS you control. It takes about 20 minutes, most of it the install compiling Ruby. Every push to your fork's `main` then deploys to your server.

A server that already has a web server on it works too: follow the steps below with the changes in [Behind your own web server](#behind-your-own-web-server).

### 1. Fork this repo and turn on Actions

Fork the repository on GitHub and keep the fork **public**: the server downloads each release straight from GitHub, without credentials. GitHub turns Actions off on new forks, so open your fork's **Actions** tab and enable workflows.

### 2. Point DNS at the server and open its ports

Create an `A` record for your subdomain, for example `status.example.com`, pointing at the server's IPv4 address. Add an `AAAA` record too if the server has IPv6. Caddy needs these to get an HTTPS certificate from Let's Encrypt. If your domain has `CAA` records, one of them must allow `letsencrypt.org`.

Keep the records unproxied (*DNS only* in Cloudflare). GitHub Actions deploys over SSH to this name, and a proxy passes on only web traffic.

If your hosting provider has its own firewall in front of the server (Hetzner, AWS, DigitalOcean and others do), open ports 22, 80 and 443 there. The install only sets up the server's own firewall, and Caddy can't get a certificate while 80 and 443 are closed.

### 3. Log in to the server with an SSH key

The install turns off password logins, but only when it finds an SSH key for your user (or root), so you can't lock yourself out.

### 4. Create a deploy key on your own computer

GitHub Actions uses this key to reach the server:

```sh
ssh-keygen -t ed25519 -f flatline_deploy -N "" -C "flatline deploy"
```

You'll paste the public half (`flatline_deploy.pub`) into the install, and the private half (`flatline_deploy`) into GitHub.

### 5. Install on the server

Fresh servers don't always have `git`. If `git --version` doesn't work, install it first: `sudo apt install git` on Ubuntu, `sudo dnf install git` on Fedora. Then:

```sh
git clone https://github.com/<you>/tools-flatline-monitor.git
cd tools-flatline-monitor
sudo bin/install
```

Logged in as root, run `bin/install` without `sudo`. It asks for:

| Prompt | Answer |
|---|---|
| Domain | Only the host name, for example `status.example.com` (no `https://`) |
| Time zone | For showing times and counting days, for example `Europe/Amsterdam` |
| Owner password | At least 12 characters; only a hash of it is stored |
| Deploy key | The contents of `flatline_deploy.pub` |

If something else on the server already uses port 80 or 443, or Caddy is there with a configuration of its own, the install stops before changing anything and points to [`--no-caddy`](#behind-your-own-web-server).

Then it installs system packages, [Caddy](https://caddyserver.com) and Ruby (through [mise](https://mise.jdx.dev)); creates a `deploy` user; writes the configuration file, the Caddy config and two systemd services (`flatline-web` and `flatline-jobs`); deploys the current commit; and lets only SSH, HTTP and HTTPS through the firewall, turns off SSH passwords and turns on automatic security updates. If something fails, fix it and run it again: it only asks for what's missing.

It uses each system's own tools: `apt`, `ufw` and `unattended-upgrades` on Ubuntu; `dnf`, `firewalld` and `dnf-automatic` on Fedora. On Fedora, SELinux stays on: the install only allows Caddy to connect to the app (`httpd_can_network_connect`), and it closes the Cockpit web console that Fedora Server opens by default.

### 6. Add the deploy secrets to your fork

When it finishes, the install prints four values. Add each one in your fork under *Settings → Secrets and variables → Actions → New repository secret*:

| Secret | Value |
|---|---|
| `DEPLOY_HOST` | Your domain, for example `status.example.com`, or the server's IP address |
| `DEPLOY_USER` | `deploy` |
| `DEPLOY_KNOWN_HOSTS` | The server's host key line as printed, for example `status.example.com ssh-ed25519 AAAA…`. If `DEPLOY_HOST` is an IP address, start the line with that address instead of the domain. |
| `DEPLOY_SSH_KEY` | The private key: the whole contents of `flatline_deploy` |

### 7. Check it

Open `https://status.example.com` and sign in. Then check that deploys from GitHub work: in your fork's **Actions** tab, choose **CI**, then **Run workflow** on `main`. The deploy step ends with `Deployed <commit>`. From now on, every push to `main` deploys.

Files on the server:

```
/home/deploy/flatline/
  releases/<timestamp>/   the last 5 deploys
  current -> releases/…   the live release
  shared/storage/         SQLite database files
  shared/flatline.env     configuration and secrets
```

Logs go to the system journal: `journalctl -u flatline-web -u flatline-jobs -f`.

The JSON export under **Import & export** saves only settings (with heartbeat tokens, so keep it secret). To keep history too, back up the database. On the server, as the deploy user (`sudo -iu deploy`), run this, which is safe while Flatline runs:

```sh
sqlite3 ~/flatline/shared/storage/production.sqlite3 ".backup '/home/deploy/flatline-backup.sqlite3'"
```

## Behind your own web server

On a server where nginx, Apache, your own Caddy or a container proxy already uses ports 80 and 443, install Flatline without Caddy:

```sh
sudo bin/install --no-caddy
```

Flatline then listens on `127.0.0.1:3000`, and your web server takes the domain, HTTPS and the certificate. Caddy is never installed, configured, enabled or started. Everything else is the same as in the steps above.

That includes the firewall, which then lets through only SSH, HTTP and HTTPS. If the server has other things on it, or is already set up the way you want it, add `--no-hardening`:

```sh
sudo bin/install --no-caddy --no-hardening
```

With it the install leaves the firewall, the SSH settings and automatic updates as they are, and only sets up Flatline. It doesn't undo what an earlier run turned on. The two options are independent, so `--no-hardening` also works on its own.

Both choices are saved in the configuration file (`FLATLINE_CADDY='no'`, `FLATLINE_HARDENING='no'`), so later runs of `bin/install` follow them without the options. To change one back, run the install with `--caddy` or `--hardening`.

Your web server has to:

- forward every request for your domain to `http://127.0.0.1:3000`;
- keep the `Host` header. Flatline only answers requests for its own domain (`FLATLINE_HOST`) and refuses the rest with an empty `403`; `journalctl -u flatline-web` then shows `Blocked hosts`;
- pass the visitor's address in `X-Forwarded-For`. The sign-in page limits attempts per address, and without the header every visitor counts as one;
- serve the domain over HTTPS. Flatline treats every request as HTTPS: its cookies only work over HTTPS, and it tells browsers to always use it.

With nginx:

```nginx
server {
    listen 443 ssl;
    server_name status.example.com;
    # ssl_certificate and ssl_certificate_key: your certificate for the domain

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

With your own Caddy, copy the site block from [`config/server/Caddyfile`](config/server/Caddyfile) into your Caddyfile, with your domain in place of `FLATLINE_HOST`. With Apache, use `ProxyPass` together with `ProxyPreserveHost On`.

To check Flatline without the web server, ask it on the server: `curl -i http://127.0.0.1:3000/up` answers `200`.

**If the install set up Caddy before** and another web server has taken over since, turn Caddy off with `sudo systemctl disable --now caddy`, then run `sudo bin/install --no-caddy` once. Caddy left installed but switched on could take the ports from your web server after a reboot.

## How deploys work

Every push to `main`, and every manual run from the Actions tab, runs the tests, RuboCop, Brakeman and the dependency audits. If they pass, GitHub Actions connects to the server over SSH as the `deploy` user and runs `bin/deploy` for that commit. It fetches the commit into a new release folder, links the shared storage and configuration into it, installs gems, precompiles assets, migrates the databases, switches `current` to it and restarts both services. The worker finishes the checks it's running before it stops.

Only one deploy runs at a time. If a step fails before the switch, the live release isn't touched; if the new release doesn't answer within 30 seconds, `current` goes back to the previous one.

Without the secrets, the deploy step is skipped, so pull requests and forks without a server still get CI. On a public repo anyone can read the Actions logs; they contain no secrets, and GitHub masks the secret values.

## Updating

To get a new version of Flatline, open your fork on GitHub and choose **Sync fork → Update branch**. That updates your `main`, and the push deploys it. If no CI run starts, run it by hand as in step 7.

Deploys don't change the server's own setup: the systemd services and the Caddy config in `config/server/`. When a new version changes those, run the install again. Update its clone on the server first, because the install deploys the commit that clone is at, and an old clone would put old code live:

```sh
cd tools-flatline-monitor
git pull
sudo bin/install
```

The install remembers `--no-caddy` and `--no-hardening`, so this is the same command after either.

## Resetting the password

There's one owner password, and it lives only in the configuration file. On the server:

```sh
sudo -iu deploy
cd ~/flatline/current && RAILS_ENV=production mise exec -- bin/rails flatline:password
```

Put the line it prints into `~/flatline/shared/flatline.env`, replacing the old `FLATLINE_PASSWORD_DIGEST` line, then restart:

```sh
sudo systemctl restart flatline-web flatline-jobs
```

Changing the password signs out every existing session.

## Rolling back

On the server, as the deploy user:

```sh
~/flatline/current/bin/rollback
```

This points `current` at the previous release and restarts both services. Database migrations are not undone. The last five releases are kept, so you can go back up to four times.

## Configuration

All settings live in `/home/deploy/flatline/shared/flatline.env`, which is never committed:

| Variable | Purpose |
|---|---|
| `FLATLINE_HOST` | The (sub)domain Flatline runs on |
| `FLATLINE_PASSWORD_DIGEST` | A hash of the owner's password, from `bin/rails flatline:password` |
| `SECRET_KEY_BASE` | Rails' secret key, generated during install |
| `FLATLINE_TIME_ZONE` | Time zone for showing times and counting days, e.g. `Europe/Amsterdam` (UTC by default) |
| `FLATLINE_CADDY` | Written by the install, and read only by it: `yes` when it set up Caddy, `no` after `bin/install --no-caddy`. See [Behind your own web server](#behind-your-own-web-server). |
| `FLATLINE_HARDENING` | The same for the firewall, SSH and automatic updates: `no` after `bin/install --no-hardening`. |
| `FLATLINE_REPOSITORY_URL` | Optional. The repo linked from the `User-Agent` that checks send, so website owners can see what's visiting them. Set it to your fork's URL if you've changed how Flatline behaves; it defaults to the original repo. |
| `FLATLINE_SMTP_HOST` | Optional. The SMTP server for email alerts, e.g. `smtp.example.com`. Email alerts are on when this, `FLATLINE_ALERT_FROM` and `FLATLINE_ALERT_TO` are set. |
| `FLATLINE_SMTP_PORT` | Optional. `587` by default, which must offer STARTTLS; `465` uses TLS from the start. |
| `FLATLINE_SMTP_USERNAME`, `FLATLINE_SMTP_PASSWORD` | Optional. The SMTP login, if the server needs one. |
| `FLATLINE_ALERT_FROM` | The sender of email alerts, e.g. `'Flatline <flatline@example.com>'` (quoted: see below) |
| `FLATLINE_ALERT_TO` | Who gets email alerts. Separate several addresses with commas. |
| `FLATLINE_NTFY_URL` | Optional. Push alerts through [ntfy](https://ntfy.sh): the server and topic, e.g. `https://ntfy.sh/a-long-random-topic`. Anyone who knows a topic on ntfy.sh can read it, so make it hard to guess. |
| `FLATLINE_NTFY_TOKEN` | Optional. An ntfy access token, for a server or topic that needs one. |
| `FLATLINE_ALERT_REMINDER_HOURS` | Optional. While a check stays down, send a reminder every this many hours. Off by default. |
| `FLATLINE_DAILY_SUMMARY_AT` | Optional. Send a short daily summary at this time, e.g. `08:00`, in `FLATLINE_TIME_ZONE`. Off by default. |

The services read the file as a shell script, one `NAME='value'` per line. Put each value in single quotes, as the install script does: unquoted, a value with a space, `<`, `>`, `$` or `#` breaks the file, and both services then fail to start (the reason is in `journalctl -u flatline-web`). Check the file with `bash -n ~/flatline/shared/flatline.env` before restarting.

```sh
FLATLINE_SMTP_HOST='smtp.example.com'
FLATLINE_SMTP_PORT='465'
FLATLINE_ALERT_FROM='Flatline <flatline@example.com>'
FLATLINE_ALERT_TO='you@example.com'
```

Restart both services after changing it: `sudo systemctl restart flatline-web flatline-jobs`.

## How checks work

- Every minute, a Solid Queue job queues every website that's due. Websites are checked every 1, 5, 15 or 60 minutes.
- A check is an HTTP `GET` that follows up to 5 redirects and gives up after 30 seconds. It sends a `User-Agent` that names Flatline and links to this repo.
- **Down:** DNS failure, refused or reset connection, timeout, invalid or expired certificate, HTTP status 400 or above, or the required text missing from the page. A website counts as down after a set number of failed checks in a row (2 by default). After a failed check, Flatline checks again one minute later.
- **Expected status:** optional, for an address whose right answer isn't 2xx, like a WebSocket endpoint that answers a plain `GET` with `426 Upgrade Required`. When it's set, only that exact status is up; anything else is down (`HTTP 200, expected 426`). Required text is still looked for in that response's body. Redirects are followed as usual, unless the expected status is itself a 3xx: then the first response counts.
- **Warning:** the website took more than 5 seconds, or its certificate expires within 14 days.
- **Paused:** not checked; paused time doesn't count against uptime.
- **Connection guard:** before a failure counts, Flatline contacts Cloudflare and Google. If it can reach neither, the failure is ignored and the overview and board say Flatline is offline.
- Checks interrupted by a deploy or restart are thrown away, not counted as failures.
- The overview and board always say when the last check ran, and warn if checking has stopped.
- Every result is kept for 6 months, then deleted by a nightly job. Daily summaries keep the 90-day bars and uptime fast.

## Heartbeats

Some failures can't be seen from outside: a full disk, a stuck process behind a working web server, a backlog growing. For those, a script on the server checks itself and reports to Flatline. If the server dies, the reports stop, and that silence is the alert.

Add one with **Add heartbeat** on the overview. Choose how often it pings (every 1, 5, 15 or 60 minutes, the *period*) and a *grace*: how much longer Flatline waits before a missing ping counts (by default the same as the period). Its page shows two secret URLs:

| Request | Meaning | Answer |
|---|---|---|
| `GET` or `POST /ping/<token>` | All is well | `200`, body `ok` |
| `POST /ping/<token>/fail` with a plain-text body | Something is wrong; the body says what | `200`, body `ok` |
| Unknown or replaced token | | `404` |
| A body over 10 KB | | `413` |
| More than 1 request a second for one token | | `429` |

```sh
curl -fsS -m 10 https://status.example.com/ping/<token>
curl -fsS -m 10 --data-binary "disk 91 % full" https://status.example.com/ping/<token>/fail
```

- **Up** on a success ping. **Down** at once on a failure ping, with its body (first 500 characters, without control characters) as the reason. **Down** when no ping arrives for period + grace, with the reason `No ping for <n> minutes`.
- A new heartbeat stays **pending** until its first ping. **Paused** works as for websites.
- **Flatline's own outages don't count.** After Flatline was stopped, restarted or offline (see the connection guard), every heartbeat gets a full period + grace before a missing ping can count.
- History, bars, uptime, the board and alerts treat heartbeats like websites. The board never shows the ping URLs.
- The token is at least 128 random bits. Replace it on the heartbeat's page if it leaks; the old URLs stop working at once. Ping URLs are kept out of Flatline's log.

## Alerts

Flatline sends a message when a check goes down and when it comes back up. Set up email, [ntfy](https://ntfy.sh) or both in `flatline.env` (see [Configuration](#configuration)); every alert goes to each one that's set up.

- A check that stays down is alerted once. With `FLATLINE_ALERT_REMINDER_HOURS`, a reminder follows every that many hours while it stays down.
- A certificate with less than 14 days left is alerted once, not on every check.
- Paused and pending checks send nothing.
- Each alert gives the check's name and group, down or up, since when, the reason and a link to its page. On ntfy, down alerts have high priority.
- Alerts are sent by the job worker and retried for about five minutes. A channel that fails doesn't hold up the others; the failure shows under **Alerts** and on the overview.
- **Alerts** in the admin area shows what's set up and recent alerts, and has a **Send test alert** button.
- **Daily summary:** with `FLATLINE_DAILY_SUMMARY_AT`, a short message each day lists any check that's down or has a warning, or says all is well. If it doesn't arrive, Flatline itself is in trouble: that covers the one outage Flatline can't alert about, its own.

Flatline should run on its own server, not on one it watches, or it goes down with what it watches. Preferably with a different provider.

## Importing and exporting websites

Under **Import & export** in the admin area you can download every website's settings as a JSON file, and import such a file. Use it as a backup, to move to another server, or to add many websites at once.

```json
{
  "flatline": 1,
  "websites": [
    {
      "name": "Acme shop",
      "url": "https://shop.example.com",
      "group": "Acme",
      "interval_minutes": 5,
      "required_text": "Add to cart",
      "expected_status": null,
      "failures_before_down": 2,
      "paused": false
    },
    {
      "kind": "heartbeat",
      "name": "Backup server",
      "group": "Acme",
      "period_minutes": 60,
      "grace_minutes": 60,
      "token": "…",
      "paused": false
    }
  ]
}
```

- **The exported file is secret:** it holds every heartbeat's token, so that moving Flatline to another server keeps every ping URL working.
- Websites are matched by `url`. Ones already in Flatline get the file's settings; new ones are added and checked straight away.
- Heartbeats (`"kind": "heartbeat"`) are matched by `token`, or without one by `name` (and `group`, if given). A new heartbeat without a token gets a new one.
- Websites that aren't in the file are left alone. Importing never removes anything.
- Only `name` and `url` are needed for a new website, and only `kind` and `name` for a new heartbeat. A key that's left out keeps its current value (or the default); `null` clears `group`, `required_text` or `expected_status`.
- If any entry is invalid, nothing is imported, and the page lists what to fix.
- History, uptime and the board link aren't part of the file.

## Development

You need Ruby (see `.ruby-version`) and SQLite.

```sh
bin/setup     # installs gems, prepares the databases and starts the app
bin/dev       # starts the app with the check worker inside it
```

Open http://localhost:3000 and sign in with the password `flatline`, which works only in development when `FLATLINE_PASSWORD_DIGEST` isn't set.

```sh
bin/rails test     # tests
bin/rubocop        # style
bin/brakeman       # security scan
bin/ci             # everything CI runs
```

## License

[MIT](LICENSE)
