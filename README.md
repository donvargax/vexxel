# vexxel

A self-hosted server for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha, for trying out and internal testing.** Do not run it where it matters: see
[Limits](#limits).

## Why

An agent writes a change in minutes. Then the change often waits: CI builds it, a pipeline ships it,
and some problems show only in production. On Kubernetes, a small app usually also gets its own
image and manifests.

Vexxel aims to take that wait out: one server you publish to, in the spirit of app servers and of
Cloudflare's V8 isolates, where many apps share one process. Making an idle app cost almost nothing
is a goal.

The aim is one server where:

- **Publishing is simple.** You send an app's source to the server, the way people once copied files
  to a host over FTP. The difference is that the server compiles and checks it first, refuses what
  doesn't build, and serves it under a hash you can roll back to. A build that passes can still
  fail when the app starts.
- **You test where it runs.** An app's code can live inside the server. You change one definition at
  a time, and a compiler that stays in memory checks the change and runs its tests there, privately,
  before you publish it.
- **Managing apps is simple, and the extras are included.** Logs, traces, counters, a dashboard,
  HTTPS and a database for each app come with the server.
- **Speed and lightness are goals.** The aim is to be as fast and as light as possible, with apps
  sharing a few threads and a waiting request leaving its thread to another.

## What works today

- `vexxel deploy` builds an app to WebAssembly on your machine and sends it to the server.
  `vexxel deploy --native` sends the source, and the server builds it and runs it as a
  [process of its own](#native-apps): the program Blood would build, listening on loopback, with the
  server in front of it. A publish, deploy or rollback whose process ends by itself before it
  listens is refused, and the version before it serves again.
- Deploy by hash, and roll back.
- [Live editing](live/README.md) with a private try, for native apps too.
- A native app's process that ends is started again at its next request, or by its
  [checks](#checks) when it has them, and its neighbours keep
  answering. Requests to one app overlap as the program itself allows.
- Request traces and counters, and a Wasm app's logs, go to an OTLP/HTTP collector, and a
  [dashboard](#the-dashboard) reads them from Devour. A native app's output goes to the server's,
  and it has no figures or traces.
- HTTPS for deploys and the dashboard, behind one shared key ([Sign in](#sign-in)).
- Each app has the root of its own hostname over HTTPS, `https://APP.localhost/`, and
  `https://APP.DOMAIN/` with a domain of yours ([hostnames](#apps-at-their-own-hostnames)). It also
  stays at `/APP/` over plain HTTP. A browser shows no warning once you have run `vexxel trust`.
  A native app is served at `/APP/` only.
- A Wasm app can keep [its own data](#an-apps-data) in SQLite. A native app opens its own database.
- Opt-in [liveness, readiness and startup checks](#checks) for each app.
- One container image holds the server, Devour and the compiler.

One compiler builds the server, checks and tries live edits, and builds each native app. It is
[a fork of Blood](https://github.com/donvargax/blood) that edits a kept source store.

Native apps can also run [inside the server's process](#apps-inside-the-servers-process), which
needs a compiler that turns waiting handlers into state machines. That way is in the code, behind
`--native`, and not in the image.

## What doesn't yet

- It isn't multi-tenant, and **apps are not isolated**: a native app is a process of the server's
  user and can read and reach everything the server can, the shared key and every app's data
  included. There is one shared key.
- A native app has no CPU or memory limit, and of `--limits` only its [checks](#checks) and deploy
  limits apply: no `slots` or `fuel_per_sec`. The [planned policy](docs/designs/app-limits.md) is not built.
- A native app has no hostname of its own and no HTTPS: a request at its hostname answers 503.
- The plain door carries one request on each connection, for every app, Wasm apps included.
- The server runs on Linux only, and the image is for x86-64 Linux ([quick start](#quick-start)).

## Where it's heading

- **Multi-tenancy,** with a micro VM.
- **Every wait pauses,** wherever it's called from, not only on worker routes.
- **Is one server the right design?** Measure the same apps as plain Blood processes and as pods,
  and publish the numbers.
- **Sign-in beyond one shared key.**

## Next

- CPU and memory requests per app.
- Certificates from Let's Encrypt for apps on a public domain.

The full list is in the [roadmap](ROADMAP.md), including the waits that can hang a worker route,
to be swept first after release.

## Quick start

The server runs on Linux only, and the image is x86-64 Linux. On Windows and macOS, use Docker with
Linux containers. We have not tried Docker on either system. The `vexxel` command is a separate
program that CI builds natively on Linux, macOS and Windows.

You need Docker, `curl` and a POSIX shell. The quick start runs a ready-built
image, named on its `image=` line, with everything in it: Blood, the native compiler and LLVM
do not need to be installed, and nothing is compiled on your machine. If Docker answers `denied`
or `not found`, you cannot read a published image there: build it yourself instead,
[from source](#from-source). Run these from a folder you can write to:

The quick start uses ports 8080 and 8081 on `127.0.0.1`. If either is taken, pick others first, for
example `export VEXXEL_PORT=18080 VEXXEL_CONTROL_PORT=18081`, and use them wherever this page names
8080 or 8081.

> [!WARNING]
> **Have a `vexxel-data` volume from an image on Blood 0.0.28? Do not start a newer image on it.**
> On Blood 0.0.29 the server exits as it starts, and live edits have to be exported with the old
> image first: [upgrade a live store](docs/upgrading.md#a-server-with-a-live-store-from-blood-0028-to-0029).

<!-- quick-start -->
```sh
port=${VEXXEL_PORT:-8080} control=${VEXXEL_CONTROL_PORT:-8081}
keep=$(mktemp -d)
image=${VEXXEL_IMAGE:-ghcr.io/donvargax/vexxel:latest}
docker run -d --name vexxel -p 127.0.0.1:$port:8080 -p 127.0.0.1:$control:8081 -v vexxel-data:/data $image
# The sample app, built into the image from examples/hello.
docker cp vexxel:/usr/share/vexxel/hello.wasm .
# At first start the server makes its shared key and its certificate. Wait until both files are
# whole, or fail if the container stops. The key stays in files.
wait_for_vexxel() {
    until docker exec vexxel sh -c 'test -s /data/vexxel/key &&
        grep -q "END CERTIFICATE" /data/vexxel/tls/ca.pem' 2>/dev/null; do
        if [ "$(docker inspect -f '{{.State.Running}}' vexxel)" != true ]; then
            echo 'vexxel stopped before it was ready: see "docker logs vexxel"' >&2
            return 1
        fi
        sleep 1
    done
}
wait_for_vexxel
docker cp vexxel:/data/vexxel/key "$keep/key"
docker cp vexxel:/data/vexxel/tls/ca.pem "$keep/ca.pem"
{ printf 'Authorization: Bearer '; cat "$keep/key"; } > "$keep/header"
curl -sS --retry 10 --retry-all-errors --cacert "$keep/ca.pem" -H @"$keep/header" \
    --data-binary @hello.wasm https://127.0.0.1:$control/control/apps/hello/deploy
echo
curl -i http://127.0.0.1:$port/hello
echo
# What Devour has stored about the app.
sleep 2
docker exec vexxel devour logs --data-dir /data/devour --service hello
# The same numbers the dashboard page shows.
curl -sS --cacert "$keep/ca.pem" -H @"$keep/header" https://127.0.0.1:$control/api/apps
echo
echo "dashboard: https://127.0.0.1:$control/ (the key is in $keep/key)"
```

The app answers `200` with the body `hi`.

### Change an app the live way

The image also holds a second way to run an app: its code is kept in a store inside the server, and
you change one definition at a time ([the live way](live/README.md)). In the same shell, import the
sample that comes with the image, deploy it, and replace one function:

<!-- live-quick-start -->
```sh
live() { curl -sS --cacert "$keep/ca.pem" -H @"$keep/header" --data-binary "$2" "https://127.0.0.1:$control/control/more/$1"; echo; }
live import '{"app":"","file":"","label":"","dir":"/usr/share/vexxel/greet"}'
live deploy '{"app":"greet","file":"","label":"","dir":""}'
curl -i http://127.0.0.1:$port/greet/ana
echo
change='{"base":"","targets":["greetcore"],"ops":[{"kind":"update","file":"greetcore/text.blood","label":"pub fn greeting","after":"","text":"pub fn greeting() -> str { \"hello there, \" }\n"}]}'
live try "$change"      # checks the change and runs the tests; publishes nothing
live publish "$change"
curl -i http://127.0.0.1:$port/greet/ana
echo
```

The app answers `hello, ana` and then `hello there, ana`. The change is kept in the data volume.
**Whoever holds the shared key can run native code in the container through the live way**, outside
the Wasm sandbox: `try` builds and runs an app's tests as ordinary programs on the server, and a
[native app](#native-apps) is a program that runs as the server's user. See
[who can do what](live/README.md#who-can-do-what).

Port 8080 serves the apps; port 8081 is the control door, where apps are deployed and rolled back
and the dashboard is. To open the dashboard, visit the address the last line prints, and paste the
contents of the key file it names. Your browser does not know the server's certificate: import
`ca.pem` from the same folder, or check the fingerprint it shows against the one in
`docker logs vexxel` before you go on. That folder holds your key: delete it when you are done.

To stop, and then to remove what was stored:

```sh
docker rm -f vexxel
docker volume rm vexxel-data
```

Arguments after the image name go to `vexxeld serve`, for example `--limits /data/limits.json`.
`image` above is the variable the quick start set.

### From source

From a checkout of this repository:

<!-- from-source -->
```sh
docker build -t vexxel:local .
export VEXXEL_IMAGE=vexxel:local
```

Then run the quick start above; it uses your image. The build takes the compiler, ready-built, from
the image that `LIVE_COMPILER` names in the [Dockerfile](Dockerfile), and runs the live way's
scenarios, failing when one does. `--build-arg LIVE_COMPILER=IMAGE` takes another image that holds a
compiler under `/opt/blood-suspend`.

### The data folder

The server and Devour run as user and group `10001`, so `/data` and everything in it must be theirs
to read and write. A new named volume, as in the quick start, needs nothing. Files you add, such as
a limits file or your own certificate and key, must be readable by that user.

A volume made by an earlier image, which ran as root, or a folder of your own mounted at `/data`,
must be handed to that user once, with the container stopped and removed (`docker rm -f vexxel`):

```sh
docker run --rm --user 0 --entrypoint chown -v vexxel-data:/data $image -R 10001:10001 /data
```

For a folder, give its absolute path in place of `vexxel-data`, both here and when you run the
server. This changes the owner of the files on your machine too, so afterwards you need `sudo` to
read or remove them there. Use a folder that holds nothing else.

## Apps at their own hostnames

An app called `todo` is at `https://todo.localhost/` as well as at `/todo/` on the plain door. At its
hostname the app has the whole address to itself, so root-relative links, redirects and calls like
`fetch("/todos")` work unchanged. The server prints the address when it starts, and `vexxel deploy`
prints the app's:

```text
vexxeld: apps at https://APP.localhost/
```

**Trust it once.** The server signs for these hostnames itself, so a browser warns until you have
run this on the computer the browser is on, with the same key and `--ca` as the other
[commands](#the-vexxel-command):

```sh
vexxel trust
```

It adds the server's authority to your own certificate stores, and says what it added, where, and the
command that undoes it. Run it again and it changes nothing. Nothing else adds it: no deploy, no
server start. You need to run it again when the server has a new authority: when you name another
domain or stop naming one, on a new data folder, or when you [renew it](#limits) after a year.

When the domain changes, the server says at start that it has a new authority and names the last one.
Your stores keep trusting that one until you take it out, with the undo command that `vexxel trust`
printed for it. On Linux that is, with the name the server gives:

```sh
certutil -D -d sql:$HOME/.pki/nssdb -n "Vexxel apps 0123456789ABCDEF"
```

| System | Where it goes | What it runs |
| --- | --- | --- |
| Linux | The store Chrome and Chromium read, `~/.pki/nssdb`, made if there is none, and each Firefox profile. `curl` and other programs do not read these: give them `DATA/hostnames/ca.pem`. | `certutil`, from `libnss3-tools` (Debian, Ubuntu) or `nss-tools` (Fedora) |
| macOS | Your login keychain. Untried. | `security` |
| Windows | Your own trusted root certificates. Untried. | `certutil` |

Tried: Chrome for Testing 159 on Linux, with a store of its own. Firefox, Safari, Edge, and every
browser on macOS and Windows are untried.

**What you trust.** The authority's certificate says, in an extension clients must obey, that it is
good for names under `localhost` and your `--domain` only, and for no IP address. Someone who copies
its key out of a backup can pass for your apps, and for anything else you run under `localhost`, but
not for another site. OpenSSL, `curl`, Chrome and Blood refused certificates we signed with such a key for
other names and addresses.

**The port** is 443. When that is taken, not permitted, or given to `--public` or `--control`, the
server uses 8443, then any free port, says so and prints the address with the port in it. When no port can be had, or the authority cannot
be read or made, the server says so and runs without hostnames. None of this stops the server or
refuses a deploy.

| Option | What it does |
| --- | --- |
| `--https HOST:PORT` | Where to listen: by default port 443 on the host of `--public`. `--https off` serves no hostnames. |
| `--https-fallback PORT` | The second port to try, 8443 by default. |
| `--domain DOMAIN` | Serves `https://APP.DOMAIN/` too. Use a domain of your own and point `*.DOMAIN` at the server. |
| `--certificate-days N` | How long a new authority lasts, and the certificates it signs: 365 by default. Apple's systems refuse more than 825. |

- An app whose name has 64 characters or ends in `-` cannot have a hostname. It deploys, the deploy
  says so, and it is at `/APP/`.
- Browsers take every name under `localhost` to be their own computer. Other programs may not: with
  `curl` it works, or use `--resolve`. From another computer use `--domain`.
- An app with a database, and a waiting request, behave as they do at `/APP/`: both doors share the
  app's limits and its [checks](#checks). An app that is not ready answers 503 at its hostname too.
- A deploy of a new name closes idle browser connections to the hostnames, which reconnect. Requests
  under way finish.

**A data folder from an earlier version** has an authority in `DATA/tls`, for the control door, with
no such restriction. It stays as it is, and signs nothing new: its private key was never stored. The
hostnames get their own authority in `DATA/hostnames`, and `vexxel trust` only ever installs that one.
If you once imported `DATA/tls/ca.pem` in a browser to read the dashboard, that is still there.

### In Docker

Publish port 443 as well, on your own machine only. In the quick start's shell, with the first
container removed:

```sh
docker rm -f vexxel
docker run -d --name vexxel -p 127.0.0.1:$port:8080 -p 127.0.0.1:$control:8081 -p 127.0.0.1:443:443 \
    -v vexxel-data:/data $image
```

If your machine's port 443 is taken, Docker refuses to start the container. Choose another port and
give the server the same one, so that the address it prints is right:

```sh
docker run -d --name vexxel -p 127.0.0.1:$port:8080 -p 127.0.0.1:$control:8081 -p 127.0.0.1:9443:9443 \
    -v vexxel-data:/data $image --https 0.0.0.0:9443
```

Without such a `-p` the hostnames cannot be reached from outside the container, and everything else works. Run
`vexxel trust` on your machine and not in the container, with the key and `ca.pem` the quick start
copied out:

```sh
vexxel trust --server https://127.0.0.1:$control --key-file "$keep/key" --ca "$keep/ca.pem"
```

## Sign in

Everything but the hosted apps needs one shared key. The server makes it at first start, keeps it
in `DATA/key` (`/data/vexxel/key` in the container) and never prints it. Whoever has it controls
the server and every app.

- **Commands and scripts** send it as `Authorization: Bearer <key>`; the `vexxel` command reads it
  from the file named by `--key-file` or `VEXXEL_KEY_FILE`.
- **A browser** gets a form at the control door's address. The cookie opens the reading pages
  only (`/`, `/apps/APP`, `/logs`, `/traces`, `/api/apps` and `/metrics`). It never authorizes
  `/control` requests. Scripts cannot read it. The browser does not send it over plain HTTP or
  from other sites, and it expires with the browser session.
- **Replace the key** with `vexxeld key --data DATA`, in the container
  `docker exec vexxel vexxeld key --data /data/vexxel`. The old key and open browser sessions stop
  working at once; the server keeps running.

The control door speaks HTTPS only (TLS 1.3). Without `--tls-cert` and `--tls-key` the server makes
a certificate authority and a certificate for `--host` at first start, keeps them in `DATA/tls`,
and prints the certificate's SHA-256 fingerprint at every start. Give clients `DATA/tls/ca.pem`
(`vexxel --ca FILE` or `VEXXEL_CA`, `curl --cacert FILE`), or compare the fingerprint. With your
own files, give the chain and an unencrypted private key; clients then check it as usual.

### From another machine

Publish the control door on an address the other machine reaches, and tell the server that
address, so the certificate it makes is for it (here `192.0.2.10`; use your own):

```sh
docker run -d --name vexxel -p 127.0.0.1:8080:8080 -p 192.0.2.10:8081:8081 -v vexxel-data:/data \
    $image --host 192.0.2.10
```

Copy `/data/vexxel/key` and `/data/vexxel/tls/ca.pem` out of the container and across to the other
machine by a way you trust, such as `scp`. Then, there:

```sh
export VEXXEL_SERVER=https://192.0.2.10:8081 VEXXEL_KEY_FILE=$PWD/key VEXXEL_CA=$PWD/ca.pem
vexxel list
```

The certificate is made once. To change `--host` on a server that already has one, remove
`DATA/tls` and restart.

## Limits

This is an internal build, and much of what the platform is meant to be is not there.

- **One key for everyone.** No accounts, roles or keys per person or agent, so nothing says who did
  what, and replacing the key cuts everyone off. Whoever holds it controls the server.
- **No limit on guesses** at the key (it is 32 random bytes).
- **The TLS is unaudited.** The server's HTTPS doors and `vexxel` use AWS-LC through Blood's
  `tls.awslc`, and nobody has audited those bindings or Blood's TLS package around them: Blood's
  documentation says not to use its TLS in production. Anyone who reaches the control port talks to
  it before the key is checked. Blood itself is pre-alpha.
- **No new traffic keys on a long connection.** `tls.awslc` leaves renewing them to the program, and
  neither Blood's HTTP library nor Vexxel does. A connection that carries millions of TLS records
  keeps its first keys.
- **A self-made certificate protects only a client that checks it** (by `ca.pem` or the
  fingerprint): one that does not can be fooled by someone who alters the traffic.
- **No certificate renewal**, and no Let's Encrypt yet. A made certificate lasts a year. To renew the
  hostnames' authority, remove `DATA/hostnames`, restart and run `vexxel trust` again.
- **A native app can read the hostnames' authority's key**, as it runs as the server's user. What
  the key can sign is [restricted](#apps-at-their-own-hostnames).
- Sign-in for a hosted app's own users is that app's business; the apps' doors are open, and the one
  with the `/APP/` paths is plain HTTP.
- The quick start publishes both ports to your own machine only. Other containers on the same
  Docker network can reach them too.
- The server and Devour run in the container as user and group 10001, not root. Native apps run as
  that same user, which can read the key and every app's data.
- One machine and one server process: no replication, failover or backup.
- The dashboard only reads: deploys and rollbacks are made with the `vexxel` command
  ([what it shows](#the-dashboard)). Devour keeps everything it stores until you remove it.
- The server runs on Linux only, and the image is x86-64 Linux ([quick start](#quick-start)).
- **The image's server always runs the live way**, so there the shared key can run native code in the
  container, not only in the sandbox ([who can do what](live/README.md#who-can-do-what)). The
  compiler stays in memory beside the server.
- **A deployed app is a small Wasm module, not an ordinary Blood program**, unless the server has
  been given a toolchain for [native apps](#native-apps), as the image's has. Native apps are far
  less contained. Read
  [what a hosted app can do](#what-a-hosted-app-can-do), [its limits](#limits-of-each-app) and the
  server's [known limits](#known-limits) before writing one.

## The vexxel command

`vexxel` deploys a folder holding a Blood app to a running Vexxel, lists what is deployed and rolls
an app back. `vexxel trust` has your browsers trust [the apps' hostnames](#apps-at-their-own-hostnames).
The folder is a Blood package with a `name` and an `entry`. `vexxel` builds it to Wasm
with the `blood` on your `PATH` (which needs LLVM's `wasm-ld` to link Wasm), and the app takes the
package's name unless you pass `--app`. It talks to the server's control door: `--server`, or
`VEXXEL_SERVER`, or `https://127.0.0.1:8081`, with the key from `--key-file` or `VEXXEL_KEY_FILE`,
trusting `--ca` or `VEXXEL_CA` (else the system's roots).

### Try it

On Linux, from the root of this repository, build both programs:

```sh
blood pkg fetch
blood build vexxeld.main -o vexxeld
blood build vexxel.main -o vexxel
```

Both link AWS-LC, so the build needs `clang`, and `blood pkg fetch` downloads a pinned, checksummed
archive of it once.

Start a server with a data folder outside the repository, and leave it running:

```sh
./vexxeld serve --data "${TMPDIR:-/tmp}/vexxel-try"
```

In another terminal, at the same root, point the command at that server's key and certificate:

```sh
export VEXXEL_KEY_FILE="${TMPDIR:-/tmp}/vexxel-try/key" VEXXEL_CA="${TMPDIR:-/tmp}/vexxel-try/tls/ca.pem"
```

Then deploy the sample, which answers `hi`. Then deploy a second
version of it, a copy changed to answer `yo`, and roll back:

```sh
./vexxel deploy examples/hello    # deployed hello <hi-id>
second=$(mktemp -d)
cp examples/hello/*.blood "$second"
sed -i.bak 's/= 104$/= 121/; s/= 105$/= 111/' "$second/main.blood"    # "hi" becomes "yo"
./vexxel deploy "$second"         # deployed hello <yo-id> (previous <hi-id>)
./vexxel list                     # hello <yo-id>, before: <hi-id>
curl http://127.0.0.1:8080/hello  # yo
./vexxel rollback hello           # rolled back hello <hi-id> (was <yo-id>)
curl http://127.0.0.1:8080/hello  # hi
```

Plain output shows the first 12 characters of an id. Rolling back needs an earlier, different
version: after a single deployment, or the same build twice, it is refused (`rollback.nothing`).

### For scripts and agents

Add `--json` to read one object from stdout, with the full ids. These continue from the commands
above, where `hello` answers `hi` again and `$second` still holds the other version:

```sh
./vexxel deploy "$second" --json
# {"schema":1,"ok":true,"app":"hello","id":"<yo-id>","previous":"<hi-id>","addresses":["https://hello.localhost/"]}
./vexxel list --json
# {"schema":1,"ok":true,"apps":[{"app":"hello","current":"<yo-id>","history":["<hi-id>","<yo-id>"]}]}
./vexxel rollback hello --json
# {"schema":1,"ok":true,"app":"hello","id":"<hi-id>","previous":"<yo-id>","addresses":["https://hello.localhost/"]}
./vexxel rollback ghost --json    # no such app: exit code 1
# {"schema":1,"ok":false,"problems":[{"rule":"app.unknown","message":"no app named ghost","fix":"Run vexxel list to see what is deployed.","exit":1}]}
```

| Exit code | Meaning |
| --- | --- |
| 0 | Done. |
| 1 | The server refused (a wrong or missing key is `key.refused`), or the build failed. |
| 75 | The server cannot be reached or is busy: try again. |
| 80 | A bad command line or folder. |
| 81 | Unknown command. |
| 82 | `blood` or `certutil` is missing, the address is not a Vexxel control door, or its certificate is not trusted (`server.certificate`). |
| 100 | An internal error. |

## Set up

You need [mise](https://mise.jdx.dev) and [Blood](https://github.com/anomalyco/blood);
`workspace.blood` pins the compiler. Building the server and the command needs `clang`, for
AWS-LC's C shim, and building apps to Wasm also needs LLVM's `wasm-ld` (the `lld` package). Then:

```sh
mise trust && mise install
mise run ci   # local checks and tests for this system
```

By default `mise run pr` runs the checks and all fake tests locally. Pull requests can select
a subset of the fake tests. Neither local task runs the separate `image` job described in
[CI](#ci).

## The server

The commands below are for Linux; see the [quick start](#quick-start) for other systems.

```sh
blood build vexxeld.main -o vexxeld
(cd examples/hello && BLOOD_CPU=-mno-simd128 blood build hello.main --target wasm32-wasip1 -o hello.wasm)
./vexxeld serve --data "${TMPDIR:-/tmp}/vexxel-server"
```

and, from another terminal:

```sh
data=${TMPDIR:-/tmp}/vexxel-server
{ printf 'Authorization: Bearer '; cat "$data/key"; } > "$data/header"
control() { curl --cacert "$data/tls/ca.pem" -H @"$data/header" "$@"; }
control --data-binary @examples/hello/hello.wasm https://127.0.0.1:8081/control/apps/hello/deploy
curl http://127.0.0.1:8080/hello/ana     # hi ana
control https://127.0.0.1:8081/control/apps
control -X POST https://127.0.0.1:8081/control/apps/hello/rollback   # refused: rollback.nothing
```

That last request is refused with `rollback.nothing`: after one deployment there is no earlier
version to go back to. [The command's example](#try-it) deploys two versions and rolls back.

`vexxeld --help` lists the options. It has three doors, each on its own address:

- **Public** (`127.0.0.1:8080`): a request for `/APP` or `/APP/PATH` runs the app. The reply carries
  `x-deployment`, the id of what served it. It is 500 when the app exits with an error, 503 when
  the server stops it (instructions, a fault) or its [checks](#checks) say it is not ready, 429 when the app is over its limits and 404 when
  no app has the name.
- **Hostnames** (`127.0.0.1:443`, HTTPS): `https://APP.localhost/PATH` runs the app as `/APP/PATH` does
  ([more](#apps-at-their-own-hostnames)).
- **Control** (`127.0.0.1:8081`, HTTPS): deploy (the module is the request's body), roll back,
  list, `GET /metrics`, [the dashboard](#the-dashboard) at `/`, `/apps/APP`, `/logs` and `/traces`,
  and its numbers at `/api/apps`. Everything but the sign-in form needs the [shared key](#sign-in).

A deploy names the module by the SHA-256 of its bytes and points the app at it; a rollback
points it back at what it served before. An app's name is 1 to 64 of `a-z`, `0-9` and `-`, not
starting with `-`. A refused act answers `{"error": RULE, "message": ...}`. The server records each
deploy and rollback for a valid name in `DATA/apps/APP/audit.log`. A refusal can leave an
audit log even when the app has never been deployed. Invalid names have no app folder.

**Which apps work under `/APP/`.** Use `/APP/` for APIs, relative links and apps configured for that
prefix. Keep the trailing slash: `/APP` reaches the app too, with no redirect, and a browser then
resolves relative links from the site's root. Root-relative assets, redirects and browser calls
like `fetch("/todos")` leave the prefix. They work at the app's
[own hostname](#apps-at-their-own-hostnames).

### What a hosted app can do

An app is a Wasm module that the server interprets in its own process. Each request starts it
afresh, and it can call only these, imported from `env` with `extern service`
([the small sample](examples/hello/main.blood) and [the whole request and
reply](examples/echo/main.blood) show how):

| Function | What it does |
| --- | --- |
| `request_read` | Reads the path after the app's name. Returns the bytes written. |
| `request_method` | Reads the method, such as `POST`. |
| `request_query` | Reads what follows `?`, as sent (not decoded). |
| `request_header` | Reads the first header of a given name, in any case. Answers 4294967295 when the request has none. |
| `request_headers` | Reads every header as `Name: value` lines ending in CRLF. `Content-Length` is the body's length. |
| `request_body` | Reads the whole body. |
| `response_status` | Sets the reply's status, 200 to 599; without it 200. Returns 1 and changes nothing for another number. An app that exits with a code other than 0 answers 500. |
| `response_header` | Adds a header to the reply; the same name may be added again, as for `Set-Cookie`. Returns 1 for a name that is empty or has a colon, or a line break in either part. |
| `respond` | Sets the reply's body. |
| `content_type` | Sets the reply's `Content-Type`, such as `text/html; charset=utf-8`. A value that cannot be a header is ignored. |
| `log_line`, `log_at` | Writes a log line, at info or at a level from 0 (debug) to 3 (error). Every line is logged whole unless `log_lines` or `log_bytes` ([limits](#limits-of-each-app)) says otherwise. |
| `span_start`, `span_end` | Opens a span inside the request's, and closes the innermost one. |
| `kv_get`, `kv_put` | A small store of the app's own. |
| `db_query`, `db_exec` | One statement on the app's own [SQLite database](#an-apps-data). |

The `request_*` calls other than `request_read` write what fits in the guest's buffer and return
the whole length, so a call with an empty buffer asks how much room to make. The server writes
`Content-Length` and `x-deployment` itself, and drops a reply's `Connection`, `Transfer-Encoding`,
`Trailer` and `Upgrade` headers, its `Content-Length`, and lines that are not valid headers.

A Wasm app is given `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE`, `OPTIONS`, `TRACE` and
`QUERY`; one that reads only the path answers each of them the same way. The reply to a `HEAD`
carries the headers and no body. No other method reaches an app: Blood's server answers `CONNECT`
and methods it does not know (with `400` or `501`) before any route.

With the sample built as in [Try it](#try-it):

```sh
./vexxel deploy examples/echo
curl -i -H 'x-name: ana' --data 'hi there' 'http://127.0.0.1:8080/echo/things?color=red'
```

It answers `201` with the headers `x-echo: POST` and two `set-cookie`, and the line
`POST path=things query=color=red name=ana body=hi there`.

The body counts against the request's `fuel`, and the guest holds it in its own memory
(`max_pages`). With the defaults the echo sample returned a body of 400,000 bytes and answered
`503 instruction limit` at 600,000.

All apps are served from one host and port, so a browser sends an app the cookies it holds for that
host, whichever app set them, and an app can set cookies the others receive.

It also gets WASI's `proc_exit` and `fd_write` (what it prints becomes log lines), and nothing
else: a deploy that imports anything more is refused.

**Blood's ordinary packages and services are not available to an app.** No `http` package, no
network, no files, no environment, no clock, no randomness, no tasks or threads, no `sql` package,
no `log` package. It cannot call another app. A reply whose app names no type is sent as
`text/plain; charset=utf-8` when it is UTF-8 with no NUL byte, and as `application/octet-stream`,
which a browser saves, when it is not. Build it with `BLOOD_CPU=-mno-simd128`: the interpreter has
no SIMD, and no floating-point arithmetic.

### An app's data

An app that imports `db_query` or `db_exec` gets one SQLite file of its own, `DATA/apps/APP/data.sqlite`.
It survives restarts, deploys and rollbacks, and no call names another app's.

**Calls.** Both take `{"sql": "...", "args": ["..."]}` and write
`{"error": "", "changes": 0, "rows": [["..."]]}` into the guest's buffer. `db_query` fills `rows`,
`db_exec` fills `changes`. Arguments and cells are strings (`NULL` is `""`, a blob is `<bytes>`).
The call returns the answer's length: when that is more than the buffer holds, the answer was cut.

**Shape.** The app's code declares its tables and answers the declaration, as JSON, on the path
`__schema` (the server asks at deploy; so can anyone, at `/APP/__schema`):

```json
{"tables": [{"name": "notes", "columns": [
    {"name": "id", "decl": "INTEGER PRIMARY KEY"},
    {"name": "text", "decl": "TEXT NOT NULL DEFAULT ''"}]}],
 "renames": [{"table": "notes", "from": "body", "to": "text"}]}
```

[testdata/noteslib](testdata/noteslib/lib.blood) and [testdata/notes3](testdata/notes3/main.blood)
are a whole example. `renames` is optional.

**A deploy** creates the tables and columns that are missing, and applies a declared rename. It
changes nothing else: it never drops anything or changes a type. Before any change to an existing
file it copies the file to `DATA/apps/APP/copies/`. A change SQLite cannot make (a required column
with no default, say) is refused with `schema.failed`, and nothing is deployed.

**A rollback** moves the code and leaves the data as it is. When the code now served cannot read
all of it (a column it declares is gone, or a rename hides values from it), the rollback still
happens. The reply and the audit log say why in `warning`, and `offered` names the newest copy that
code can read, saying so when the copy does not hold all current values. A deploy of older code
tells you the same way. `vexxel` prints both. The server never restores a copy. `DATA` is `/data/vexxel` in the container. To use a copy, stop
the server, put the copy in place of `data.sqlite` and remove `data.sqlite-wal` and `-shm`; what
was written after the copy is then gone, so keep the file you replace.

### Limits of each app

`--limits FILE` names a JSON file; what it leaves out keeps the default.

```json
{"default": {"slots": 2}, "apps": {"hello": {"fuel": 5000000, "fuel_per_sec": 20000000}}}
```

| Key | Default | Limits |
| --- | --- | --- |
| `fuel` | 20,000,000 | Instructions one request may run, host calls included. |
| `fuel_per_sec` | 100,000,000 | Instructions a second. A request let in may run its whole `fuel`; what it overspends is owed, and the app is refused until that is paid. |
| `max_pages` | 64 | Memory, in 64 KiB pages. |
| `slots` | none | Requests admitted at once. A suspended worker request holds its slot. Requests still in the public queue have no slot yet. Unlimited for each app unless you set it. A value of 0 refuses them all. For Wasm apps and apps [in the server's process](#apps-inside-the-servers-process): there a native app handles them one at a time, except on [worker routes](#requests-that-wait). The server runs 4 requests at once in all, and a waiting request holds one of the 4 except there, so without `slots` one app's requests can hold them all. |
| `kv_keys`, `kv_value`, `kv_key` | none | Keys in the store, bytes in a value, and bytes in a key. Unlimited unless you set them; `kv_keys` 0 takes no new key. |
| `log_lines`, `log_bytes` | none | A Wasm request's log lines that are logged, and bytes of each; what is over is left out. Unlimited unless you set them; `log_lines` 0 logs none. |
| `max_wasm`, `max_native_source` | none | Bytes in a module, and in a native app's packed source. Unlimited unless you set them. |
| `max_deployments` | none | Versions kept; unlimited unless set. A new version over it is refused. |

Nothing limits the size of a database, and the work SQLite does is not counted in `fuel`.

Requests to an app, deploys and `/control/more/` operations use the largest body Blood's HTTP
server can address, a little under 4 GiB. Other control routes, including rollback and login,
accept at most 4,096 bytes of body. Every door buffers the body before checking the key, so
anyone who reaches an upload route can make the server use that much memory. There is no deadline either
for a whole request to arrive or for a reply to leave, so a connection that says nothing stays
open. A door holds at most 10,000 connections and gives a TLS handshake 10 s. A request head is
at most 8 KiB with 32 header lines (Blood's defaults).

On the public door, requests waiting for one of the 4 to finish have no limit on their number. A
request whose client has gone still waits, still holds its memory and still runs, so more may be
waiting than the door has connections. A small waiting request cost about 5 KB in one measurement;
a waiting body costs its size.

On the control door of a server with the [live way](live/README.md), a `try` that finds every
runner busy waits too, with no limit on the number unless you start the server with
`--max-tries N`. N counts the tries running and waiting together, a try over it is answered 503, and
0 takes none. With `--runners 0` there is no such queue and the setting does nothing.

### Checks

An app can have checks: requests the server makes itself, to tell when the app can take traffic and
when it is stuck. An app without them is sent traffic as soon as it is deployed and is never
restarted for its health. They are for Wasm apps and native apps. They go in the `--limits` file,
for each app by name:

```json
{"checks": {"web": {
  "liveness":  {"path": "/alive", "interval_ms": 5000},
  "readiness": {"path": "/ready", "interval_ms": 1000}
}}}
```

- **`liveness`**: a native app that fails it is restarted. A Wasm app starts afresh for each request,
  so there is no copy to restart: the failure is only reported, and the app goes on answering.
- **`readiness`**: until it passes, and again after it fails, the app gets no ordinary requests.
- **`startup`**: until it passes, the other two wait and the app gets no ordinary requests. A native
  app that fails it is restarted.

A check is a `GET` of `path`, without `/APP`, with `Host: vexxel` and `User-Agent: vexxel-check`.
It passes with a status from 200 to 399, and a Wasm app must also exit with 0. A check starts a
native app that is not running. A misspelt setting stops the server from starting, with a message
that names it. The file is read when the server starts.

**While an app is not ready its callers get a 503**, with `Retry-After` in seconds:

```
{"error":"app.not-ready","message":"web is not ready: its readiness check has not passed yet"}
```

The message can also say that the app is starting, that its check is failing, or that it is
restarting and why. Requests that were already in the app go on. An app runs as one copy, so a
deploy, a rollback to another version, a restart or a crash closes it until the next copy passes.

**How a busy app is told from a stuck one:**

- A check goes ahead of the app's queue, and past its `slots` and its `fuel_per_sec`.
- Its clock starts when the app's code gets it, and counts only while the app could work on it.
  When something else had the thread, the app's own long request or a neighbour's, that whole time
  counts as one look (`look_ms`) at most.
- A check that cannot begin, or go on, because a request of the app holds the thread, or waits
  with a lock, is busy. So is one that a full worker pool turned away while the app had requests in
  progress. Busy is neither a pass nor a failure.
- An app gets one check at a time. The next waits for it, for at most its `timeout_ms` of the app's
  time, so checks do not keep each other out.
- Only `failures` in a row count.

So an app with every worker in a long request is not restarted. A check that needs what those
requests have used up, such as a connection from the app's own pool, does fail: give it a path that
needs nothing of the kind. A check on a [worker route](#requests-that-wait) takes a worker as any
request does: in an app with one worker and no room to queue, a caller of a worker route who comes
during a check gets the pool's 503. A check on an ordinary route takes none.

From outside, a long request and one that never ends look the same. `stuck_after_ms` says how long
is too long: the app is restarted once its own requests have kept the liveness check out for that
long, by a lock or a full pool, and none has ended. Without it the app is shown as busy for as long as
it lasts. A request that never gives its thread back, such as an endless loop, cannot be interrupted
at all: that app is shown as busy and is not restarted, whatever its checks say.

**A restart** ends the copy as a [crash](#native-apps) does. Requests in progress are answered 503 with
the reason, such as `the app failed its liveness check`, the app's own cleanup does not run, and what
the copy held stays in memory until the server restarts, as does any thread it started. The next
copy starts after a wait that doubles each time.

| Key | Default | What it sets |
| --- | --- | --- |
| `path` | needed | What is asked for. It starts with `/`. |
| `interval_ms` | 10,000 | From the start of one check to the start of the next. |
| `timeout_ms` | 1,000 | How long the app may work on a check. |
| `failures` | 3 | Failures in a row that restart the app or close it. As many unanswered checks of a kind may be in the app at once. |
| `passes` | 1 | Passes in a row that open the app. Not for `liveness`. |
| `look_ms` | 100 | How often the server looks at the check, so also how late it can begin or be failed. The shortest of the file sets the pace for all. |
| `restart_ms`, `restart_most_ms` | 10,000 and 300,000 | The first wait before a restart, and the longest. Not for `readiness`. |
| `steady_ms` | 600,000 | An app that ran this long starts the waits over. Not for `readiness`. |
| `stuck_after_ms` | none | See above. Only for `liveness`. |

The defaults are this project's own choices: the first four are Kubernetes' and the waits are those
after a crash. With them, a native app whose liveness check began to fail was closed 21.5 s later.
It answered again 20 s after that: the wait of 10 s, and one more interval because it is not ready in
its first second. A server with checks for two apps used about 0.5% more of one
core while idle than the same server without, and requests were no slower (one run on a shared
4-core virtual machine).

A Wasm check runs on one of the 4 request threads until the guest ends or its `fuel` is spent, about
0.07 s for a loop with the default `fuel` on that machine. A deploy waits for a check that is in the app, but not
beyond its `timeout_ms`: when only checks that had no answer in time are left, the server ends that
copy, also if the deploy is then refused.

**A native app that is [a process of its own](#native-apps)** is checked by the same rules, over
loopback, with these differences that come from seeing it only from outside:

- An app with checks is started when the server starts, before its first request. After a crash it
  waits before it starts again, 10 s and doubling up to 300 s, as an app in the server's process
  does. One without checks still starts at a request and waits for nothing.
- It is busy when it has a request it has not begun to answer and begins no other reply: the clock of
  its checks then stands still. A thread or lock of the app cannot be seen, so a check that still
  answers passes, and `stuck_after_ms` counts only while a check gets no answer or a full pool turns
  it away. One long request that holds nothing the check needs, such as a long poll, also stops the
  clock while no other reply begins.
- A restart kills the process. Requests it had not begun to answer get 503 with the reason, and
  replies already begun are cut short.
- A deploy or a rollback normally succeeds once the new process listens. A `startup` check also
  judges a process that does not listen yet. When it fails first, the server ends the process, the
  deploy or rollback is reported as done without a listener, and the check takes over the new
  version's restarts. The version before is not brought back. Without a `startup` check a process
  that never listens is left alone, and the deploy stays open. `liveness` and `readiness` begin once
  it listens.

### Native apps

**For a real app, use a native app.** The public door forwards any request to it as it came, with
the app's name taken off the path.

**Early work, on x86-64 Linux.** A server started with `--procs DIR`, as the image's is, also takes
ordinary Blood programs. It builds each from source and runs it as a process of its own. The program
is the one Blood would build, with one change: `pkg/http` listens on a free loopback port whatever
address the app names. The server keeps the public address and passes each request's bytes to the
app's process and back.

**This is not isolation.** A native app runs as the server's user and can read and reach everything
the server can: its files, the shared key, its environment, every app's data and the network.
Deploy only code you would run as the server's user.

The app may be one standalone package or a local workspace with one program in it, deployed
unchanged. Send it with `vexxel deploy path/to/app --native --app todo`, or keep it in the live
store, where it is changed, tried and published as any other app ([how](live/README.md#native-apps)).

The sample has a web app to change live (`web`) and a plain-socket program that streams (`stream`).
After the [quick start](#quick-start), in the same shell, start a server on a data volume of its own:
a live store holds one workspace, and the quick start's already holds `greet`.

The same break applies to `vexxel-procs-data` from an image on Blood 0.0.28
([upgrade a live store](docs/upgrading.md#a-server-with-a-live-store-from-blood-0028-to-0029)).

<!-- child-processes -->
```sh
docker rm -f vexxel
docker run -d --name vexxel -p 127.0.0.1:$port:8080 -p 127.0.0.1:$control:8081 -v vexxel-procs-data:/data \
    $image
# This data is new: its own key and certificate, once both files are whole.
until docker exec vexxel sh -c 'test -s /data/vexxel/key &&
    grep -q "END CERTIFICATE" /data/vexxel/tls/ca.pem' 2>/dev/null; do
    [ "$(docker inspect -f '{{.State.Running}}' vexxel)" = true ] || { docker logs vexxel; break; }
    sleep 1
done
mkdir "$keep/procs"
docker cp vexxel:/data/vexxel/key "$keep/procs/key"
docker cp vexxel:/data/vexxel/tls/ca.pem "$keep/procs/ca.pem"
{ printf 'Authorization: Bearer '; cat "$keep/procs/key"; } > "$keep/procs/header"
live() { curl -sS --cacert "$keep/procs/ca.pem" -H @"$keep/procs/header" --data-binary "$2" "https://127.0.0.1:$control/control/more/$1"; echo; }
curl -sS -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors --cacert "$keep/procs/ca.pem" \
    -H @"$keep/procs/header" https://127.0.0.1:$control/control/apps
live import '{"app":"","file":"","label":"","dir":"/usr/share/vexxel/processes"}'
live deploy '{"app":"web","file":"","label":"","dir":"","native":true}'
live deploy '{"app":"stream","file":"","label":"","dir":"","native":true}'
curl -i http://127.0.0.1:$port/web/ana     # hello, ana
echo
change='{"base":"","targets":["greeting"],"ops":[{"kind":"update","file":"greeting/lib.blood","label":"pub fn word","after":"","text":"pub fn word() -> str { \"howdy\" }\n"}]}'
live try "$change"
live publish "$change"
curl -i http://127.0.0.1:$port/web/ana     # howdy, ana, from a new process
echo
curl -i http://127.0.0.1:$port/web/crash   # 503: the app's process ends
curl -i http://127.0.0.1:$port/web/ana     # 200, from another new process
echo
curl -sSN http://127.0.0.1:$port/stream/slow/2   # "first" at once, "last" 2 s later
docker top vexxel                          # the server and the apps' processes (*.proc)
```

The first deploys build from nothing and take from several seconds to a minute or so. `x-child-pid`
in a reply names the process that answered, and `x-deployment` the version.

To stop, and then to remove what this stored:

```sh
docker rm -f vexxel
docker volume rm vexxel-procs-data
```

**What a process does.**

- It starts when a publish, a deploy or a rollback switches to its version, and its `main` sets up
  then. After a server restart it starts at the app's first request instead, or at once when the
  app has [checks](#checks), so a `main` that fails shows in a request's answer, 503. It gets no arguments, and its
  folder is `DATA/apps/APP/files`. Its standard output and standard error are the server's.
- An app has one process at a time, so a new version can take what only one process can hold, such
  as a lock on a file or a database. A publish, a deploy or a rollback builds the new version while
  the old one serves, then stops the old process and starts the new one. It normally says it
  succeeded only once the new one listens. The exception is a [`startup` check](#checks) that ends
  the new version first and takes over its restarts. Requests that arrive in between wait; none are
  refused.
- The old process is first left to finish each request it has not answered, and each reply that
  states its length. A reply that does not, such as a stream or an upgraded connection, is cut
  short. The process is then asked to stop, as below. A request that never ends holds
  up the switch.
- A version that does not build is refused (`module.invalid`) while the old process runs on,
  untouched.
- A version that builds, and whose process ends before it listens, is refused (`start.failed`), and
  the old version is started again. A first deploy that fails so leaves no app. Deploying the version
  that is served starts it again if its process has ended, and fails the same way if it cannot
  start.
- Without [checks](#checks), the server does not find out whether a process that listens also
  answers. If a new version listens and then does not serve, roll it back (`vexxel rollback`).
- Without a [`startup` check](#checks), a version that neither listens nor ends is not detected, and
  has no deadline: the publish or deploy stays open and the app's requests wait. A rollback can be
  stuck behind that open call, so do not count on it. End the new version's process (the call is then
  refused with `start.failed` and the old version starts again), or restart the server (the old
  version is still the one deployed, and starts at its next request, or at once when the app has
  checks). A live publish's change stays saved in the store either way.
- With a `startup` check, the server ends a version that has failed it, also one that does not
  listen yet. The publish, deploy or rollback is then reported as done, and the check restarts that
  version from there on. The version before is not brought back.
- One that ends is started again at the next request. A request it had not begun to answer gets
  503. A reply it had begun is cut short: the client has its status already, and can tell by the
  missing bytes only when the reply gave a length or was chunked. There is no growing delay before
  the next start, unlike an app in the server's process, unless the app has [checks](#checks).
- It ends with the server. A server stopped with `SIGTERM` or `SIGINT` asks it to stop first; one
  that dies any other way takes it along at once. Processes it starts itself are not ended.

**Stopping a process.** Before a switch, a rollback, a restart that a [check](#checks) orders and a server stop, the server
sends the process `SIGTERM` and gives it time to end by itself, so that it can save what it holds in
memory. A program takes the signal as it does anywhere: open it with `std.sys.Signals.open` before
any thread starts, serve with `http.serve_on_signals` or `run_on_signals`, and save once that
returns.

- The time is 5 seconds; `--stop-grace-seconds N` sets another, and 0 kills at once. In the image,
  options go after its name: `docker run ... $image --stop-grace-seconds 30`.
- A process that has not ended by then is killed, and the switch goes on. What it had only in
  memory is lost, so an app must still save what it cannot lose before it answers for it.
- The app's requests wait meanwhile, so a switch takes as much longer as the old process takes to
  stop. Other apps are served as usual.
- A program that takes no signals ends at once, as `SIGTERM` does by default. One that opens the
  signal and never reads it, or that takes too long, makes every switch of it take the whole time.
- A server stop asks all processes at once. `docker stop` kills a container after 10 seconds unless
  `-t` gives it longer, so with a grace near that or above it, stop with `docker stop -t`.

**What works.** Live editing, try and publish; `vexxel deploy --native` and `vexxel rollback`;
requests to one app overlap as they would without Vexxel; request and reply bytes are passed on as
they arrive, so a program that streams its reply, or reads its upload as it comes, can. An app that
serves with `http.serve` still reads a whole body first, and Blood's own limits apply to it: with its
defaults, a 1 MiB body, a minute for a request to arrive and 30 s idle. An app's `ServerConfig` can
set others. Wasm apps and their hostnames are served as before.

**What does not yet.**

- **No hostname or HTTPS for a native app**, only `/APP/` on the plain door. A deploy or a rollback
  lists no address for it and says so, and a request at its hostname answers 503. The control door
  is HTTPS as before.
- **No keep-alive** on the plain door, for any app: one request on each connection. A client that
  closes its sending side is dropped.
- **No `slots` or `fuel_per_sec`** for a native app's requests. [Checks](#checks) apply, and deploy
  limits (`max_native_source`, `max_deployments`) apply.
- No figures or traces for native apps on the dashboard or in telemetry, and no log lines in Devour.
- There is no launch or request timeout of the server's.
- An app must serve plain HTTP on one TCP socket. One that serves TLS itself does not work, and only
  one of several listeners, or of several shards, is used.
- The plain door is one thread. In an earlier experiment it used a whole core at a few thousand small
  requests a second. A Wasm app's requests pass through it too.
- **Disk:** each app keeps its compiler's database, about 210 MB for the sample `web`, so that the
  next change builds in a few seconds. Built programs of old versions are kept too.

Outside the image, make the folder from the compiler's, which the image `LIVE_COMPILER` names in the
[Dockerfile](Dockerfile) holds under `/opt/blood-suspend`, and give its absolute path. The server
needs `clang` and `setpriv`, and [the live way](live/README.md#build) shows the whole build.

#### From a server that ran native apps inside it

The same data folder is taken. When the server starts it builds each native app it serves as a
program, one after another, and opens its doors when they are done: allow some minutes for each.
Its per-app limits stop applying, its hostname answers 503, and what it prints goes to
the server's output. Its folder is its working folder for as long as its process runs.

### Apps inside the server's process

**Not in the image.** A server started with `--native DIR` builds a native app into a library and
runs it inside its own process. An app that waits then leaves its thread to another, on worker
routes. In a test, one app answers a quick request while 1,000 others sleep. In one run on six
logical CPUs of an AMD Ryzen 9 7940HS, 10,000 clients that each asked for a 3-second sleep all got
their reply. A native app here can be slower than the same app run as its own Blood process: earlier
runs on an ordinary route showed this, and the current code has not been measured.

The public door forwards `GET`, `HEAD`, `POST`, `PUT`,
`PATCH`, `DELETE` and `OPTIONS` to native apps; it answers them `405` for `TRACE` and `QUERY`,
which only [Wasm apps](#what-a-hosted-app-can-do) take. A `HEAD` response has no body. The server returns 501 for `PROPFIND`
before the app runs.

**The compiler's checks are the only separation between native apps, and between an app and the
server, and nobody has tested those checks against attacks.** An app's declared effects record what
it says it needs; they do not confine it.
Native code can reach everything the server can: its files, the shared key, its environment, every
app's data and the network. Deploy only code you would run as the server's user.

Make the compiler's folder once, then start the server with it. The compiler is
[the fork](https://github.com/donvargax/blood) at the commit that [native/suspend.pin](native/suspend.pin) names.
Building it takes about 9 GiB of memory and ten minutes, and needs a checkout of the fork at that commit
and Blood v0.0.28's toolchain. With Docker, `/opt/blood-suspend` of the fork's image is the same
folder ready-built, and takes the place of `../blood-suspend` below. `--data` and `--native` must be
absolute paths, and LLVM must stay first on the server's `PATH`:

```sh
sh native/llvm.sh "$PWD/../vexxel-llvm"   # LLVM 23.1.8: a 2 GB download
export PATH="$PWD/../vexxel-llvm/bin:$PATH"
BLOOD_SRC=/path/to/fork STOCK=$HOME/.blood/toolchains/v0.0.28 sh native/compiler.sh "$PWD/../blood-suspend"
COMPILER=$PWD/../blood-suspend sh native/build.sh "$PWD/../vexxel-native"
blood build vexxeld.main --release -o vexxeld   # the server, by the Blood that workspace.blood pins
./vexxeld serve --data "${TMPDIR:-/tmp}/vexxel-native-try" --native "$(cd ../vexxel-native && pwd)"
./vexxel deploy path/to/app --native --app todo
```

The app is a program whose `main` sets itself up and calls `http.serve`. It is not changed: the
server's `http.serve` opens no port, and hands it the requests for `/APP/...` with that prefix
removed. What `main` set up lives until the version is replaced or the server stops.
A second version and `vexxel rollback` work as for any app. A build takes some minutes; the
running version keeps answering.

- **A call that traps** (an index out of bounds, say) answers 503, and the app's next request
  starts it again. The memory the failed call held is lost until the server restarts.
- **A segfault in the app's code**, such as recursion that runs out of stack, ends that call with
  503, and the server and the other apps carry on. The instance that crashed is never entered
  again. The app answers 503 while it waits 10, 20, 40, 80, 160 and then 300 seconds; after the
  wait the next request starts a fresh copy of the same version. An instance that ran for 10
  minutes starts the waits over. A deploy or a rollback waits for nothing. An app with
  [checks](#checks) needs no request to start it again, and can be restarted for failing one.
  - What the crashed copy held stays until the server restarts: in a small app with a database,
    12 to 19 MB of memory and 3 open files each time. Restarting interrupts every app.
  - It does not undo what the app wrote into memory before the fault, or free a lock it held: a
    lock shared by the whole process stays held. A fault outside the app's code, or on a thread
    the app started itself, still ends the server.
- **An app that uses `fork`**, as one with a worker pool does, starts the compiler's own threads
  inside the server at its first `fork`: one for each CPU, as many as `BLOOD_THREADS` when it is set.
  They take two open files each and one more for the app. When the system refuses one of those files
  or threads, the compiler's runtime ends the process with status 70, which is the whole server.
  Requests do not run on these threads.
- **No limit on time or memory.** Native code uses no `fuel` and has no `max_pages` limit.
  Admission still checks `fuel_per_sec` for the app name. A zero rate refuses every request
  with 429. After switching from Wasm to native, requests can still get 429 until the name's
  Wasm debt is paid. A loop that never ends holds a shared serving thread, and four of those
  stop every app. A leak grows until the server restarts and can take the server with it.
  Restarting the server interrupts every app.
- **One request at a time, except on worker routes.** See
  [requests that wait](#requests-that-wait). `slots` counts admitted requests, including
  suspended workers. An ordinary request can wait in the queue before the server checks
  `slots`. Requests and replies have no size limit of their own.
  `max_native_source`, `slots` and `max_deployments` apply.
- The Blood compiler refuses a source file over 16 MiB.
- **Three ways of serving.** `http.serve`; `http.listen_on` with one direct `http.serve_on`; and
  `http.BoundServer.bind` with `run` or `run_on_signals`. None of them opens the port the app
  names. `listen_on` gives any listener the app opens, for HTTP or not, a loopback port of the
  system's choosing, so nothing reaches one of another protocol.
  - With `serve_on` and `BoundServer`, `on_tick` and the `Ticker` never run, the app's own signal
    watcher and `ServerHandle.reload` are not looked at, and `serve_on`'s options do nothing.
  - With `BoundServer`, event streams and upgrades answer 501. A pulled body is collected whole,
    so one that never ends never answers. The app's own `ServerConfig` limits still apply.
- **Cleanup after a task scope may not run.** When a version that serves inside a `scope`, as one
  with a worker pool does, is replaced, what follows the scope, `defer`s included, is often
  skipped, and the server's log says `blood blame: caller std.tasks.pool_scope_exit`. The new
  version and the other apps carry on. What must be kept has to be written as requests are served.
- **One serving loop.** A deploy refuses a serving call inside a `fork`, and says so. Apps with
  several serving loops are not supported.
- **Do not deploy an app that listens any other way:** `serve_with`, `serve_on_signals`,
  `run_tls`, `run_unix`, their `_on_signals` forms, `serve_exchange` or `std.sys.Net` itself. The
  deploy succeeds, the app opens a real port inside the server, its first request through Vexxel
  takes a serving thread for good, and the server no longer stops on `SIGTERM`.
- An app gets no command-line arguments, and has no program file of its own to start again.
- Relative paths are the app's folder, `DATA/apps/APP/files`, only while `main` sets up: open the
  database there. Its files are not copied before a deploy, and a rollback leaves them as they are.
- A SQLite database that `main` opens by a relative name, with `sql.sqlite.Open` or `bsqlite`, keeps
  that folder for as long as the app runs. This covers database paths only. A database first opened
  while a request is served is not covered: a relative name there is looked up in `/`, not in the
  app's folder.
- **If writes fail after a restart, on 0.4.0 or 0.5.0.** Writes answer 500 (the todo sample says
  `Error.Busy`, then `Error.Transaction`), reads answer only until the first failed write, and
  restarting does not help. The app reopened its database by its relative name outside its folder.
  Upgrade the server: when it starts it builds the app again from its stored source, and the rows in
  the database are there. If that source does not build on the new compiler, the app answers 503
  until you deploy one that does; for the todo sample that is `examples/todobackend` of the release
  you upgrade to. Writes that were answered 500 were not saved.
- The app may be one standalone package or a local workspace with one program in it, deployed
  unchanged: its `grants` apply, its `toolchain` pin is ignored, and its `.Blood` packages are the
  ones Vexxel ships.
- A `main` that fails ends the app's instance; what it failed with is not printed.
- No third-party Git dependencies, and no `ffi` in the app's `package.blood`.
- A `main` that fails to start shows at the first request, not at deploy.
- What the app logs goes to the server's standard error, not to Devour.
- A replaced version's code stays loaded until the server restarts.
- After an upgrade that changes how the server and a built app work together, the server builds each
  native app it serves again when it starts, one after another, and opens its doors when they are
  done. An older version is built again when it is rolled back to.

What may improve these is in the [roadmap](ROADMAP.md).

#### From Blood 0.0.25 to 0.0.28

This is the step from Vexxel 0.5.0. Native apps are compiled from source by the server, so after the
upgrade each one is built again when the server starts, one after another, and no door opens until
they are done: allow some minutes for each. Wasm apps are not built again. The builds need no network
for AWS-LC: the server copies the archive the image ships into its data folder's Blood cache.

The rebuild is automatic, but it compiles the source you deployed, unchanged. **Before you upgrade,
try each native app's source, with a copy of its data, on a copy of the server**, keep both, and plan
to change and deploy again. A source written for 0.0.25 often needs a change, and one that compiles
can behave differently (the constant in a pattern, below). An app that no longer compiles answers 503
until its source is changed and deployed again.

To get the compiler's reason, deploy the source to the upgraded copy (`vexxel deploy DIR --native
--app NAME`): the refusal prints it. What the server says about a build that fails as it starts is not
on its console or in `docker logs`: it goes to Devour when the server has `--devour`, as the image's
does, and is discarded otherwise.

What we met in our own apps and probes, and what Blood's notes say:

- `sql.sqlite` also needs the `.Random` capability in its `Dep`.
- A package the source names, such as `html`, must be listed in `deps`, even when another
  dependency already brings it in.
- A grant in a package's `grants` needs a `source`, such as `source: .Blood`.
- An HTTP client, or anything else that needs `tls.Tls`, has to provide a TLS layer itself, also
  when it only calls plain HTTP: add the `tls` package (capability `.Fs`) to `deps` and provide one
  layer, once, in `main`. With `tls` in `deps`, remove a grant to `["http", "tls"]`.
  - Plain HTTP only: `tls.Disabled`, which refuses every HTTPS call.
  - HTTPS: `tls.awslc.Live` with `tls.awslc.Sys`, over AWS-LC, as the server itself now uses, or
    `tls.Unaudited`, written in Blood. The first also needs `Dep { name: "tls.awslc", source:
    .Blood, allow_ffi: true, caps: [.Fs, .Random] }`, and it does not renew traffic keys by itself:
    a very long connection has to call `update_keys`. The image carries its archive for x86-64
    Linux, the one system that runs native apps, with AWS-LC's licences beside it in
    `/opt/vexxel/compiler/v1`.
  - **Neither is audited.** Blood's TLS documentation says not to use it in production, and its
    0.0.28 notes say the same of its crypto and TLS packages and their bindings, the AWS-LC ones
    included.
- **This one compiles and behaves differently.** In a struct or variant pattern (`match`, `is`,
  `let`, `catch`), `{ CONST }` now binds a new local called `CONST`, so it matches any value. Write
  `{ CONST: CONST }` to match the constant. `blood rewrite` did not change this in code we tried,
  so search your patterns by hand. This is about patterns only, not about building a value.
- `crypto.openssl` and `tls.openssl` are gone. Use `crypto.awslc` and `tls.awslc` (Blood's 0.0.28
  notes; `blood guide upgrading`).
- `log.otlp` and `log.internal` are gone. The `otel` package and `log.SpanTracker.IdGenerator` take
  their place.

**A [live store](live/README.md) can keep serving and refuse every edit.** Before you upgrade, keep
a copy of its data, check its whole workspace, `workspace.blood`'s grants included, and on a copy of
the upgraded server `try` a real change and `publish` it. A Wasm app that still answers shows
nothing about this. In a trial with 0.5.0's `live/testdata/notes`, whose grants have no `source`,
the stored `greet` kept serving, but `try` and `publish` of changes to `greet` or `notes` answered
409 `Grant needs a field source`, leaving the revision, definitions and serving IDs as they were.
`deploy` from the store failed too (500 for `greet`, 400 for `notes`). The live API
[cannot edit manifests](live/README.md#known-limits), and no supported way to migrate such a store
has been shown. If you are blocked, keep the server that works and its data.

A version built before the upgrade is built from its source again when it is rolled back to, so the
same applies to it. **`vexxel rollback` can say `rolled back` and exit 0 while the app is down**: it
warns `blood build failed` and the app answers 503. After a rollback or a redeploy, read the warning
and send the app a real request. A new version id does not show that the app is healthy.

#### Requests that wait

A native app answers a second request while its first one waits **only on worker routes**: a route
added with a `.Worker` body plan, in an app that serves with `http.BoundServer` and has a worker
pool. Vexxel runs the app's `WorkerHandler` for such a route on one of its own four serving
threads, not on the pool's, and pauses it where it waits. The pool's `max_in_flight` counts those
requests, as in Blood. Everything else is one request at a time: ordinary routes, the `Exchange`
code of a worker route (its head check and `on_send`), and apps served with `http.serve` or
`http.serve_on`.

A worker route gives up its thread while it waits for a socket or another descriptor to be ready,
in `std.tasks.sleep` (which cancelling its own scope or a parent scope from the worker pool still ends
early; no other way of cancelling is claimed), in SQLite's wait for a locked
database, and in a file sync (`fsync` or `fdatasync`), which a helper thread makes. It does so too
while it waits in `Channel.recv`, `Latch.wait` or `WaitFlag.wait_timeout`, so another request of the
app can give the signal. All of these pause also inside a closure or other function used as a value.

**The worker handler.** `BoundServer.run` and `run_on_signals` ask for the same services as in
Blood. `http.WorkerLane.FromPool` asks for one more than in Blood, `http.WorkerHandler`. A function
that provides the lane, declares its `needs` and leaves the handler out is refused:

```
rejected missing_provider: layer `http.WorkerLane.FromPool` needs `http.WorkerHandler`, which nothing provides here
```

Add `http.WorkerHandler` to that function's `needs`. A function that provides both the handler and
the lane needs no change.

**An app's own `WorkerLane` answers 501.** Vexxel runs a worker route's handler only through
`http.WorkerLane.FromPool`. An app with a lane of its own that starts its server directly in `main`
worked before this change. It now deploys with no warning and answers 501 `Not Implemented` on its
worker routes. We tried two such apps:

| The app's lane | On Blood alone | On Vexxel before | On Vexxel now |
| --- | --- | --- | --- |
| Passes each call on to `FromPool` | 201 | 201 | 501 |
| Runs nothing itself | 503 | 201 | 501 |

**These waits still hold a serving thread**, and with it every request waiting to go on there, of
other apps too:

- A wait in code that runs one request at a time, listed above. Where an ordinary route waits in a
  function passed as a value, closures included, the deploy succeeds and warns, naming the function
  and where it is used, as `warning` with `--json`. On a worker route such a wait pauses, and gets
  no warning.
- A call that blocks its own thread: `std.sys.Clock.sleep`, reading or writing a file, and waiting
  for another task or thread, such as joining a task, receiving from a channel, or taking a lock
  or a permit that one of the app's own threads holds.

**Locks.** While a request waits with a `std.sync.Mutex` (also through `Shared.with_mutex`) or a
`std.sync.Semaphore` permit held, or while it runs the work of a `std.sync.SingleFlight`, its app
takes no other request and goes on with no other, even if the semaphore has permits to spare.
Other apps carry on. A transaction left open across a wait is not covered: the app's next request
can run its statements inside it. That includes a wait inside a closure run within the transaction.

**One request may wait for another's signal**, on worker routes. We tested a channel's `recv`, a
`Latch` and a `WaitFlag`. Not tested: `send` to a full channel, `Barrier.wait`, `wait_any`, and the
loading cache of `pkg.cache`, where a second request for a key waits for the first one's load. If a
wait does block its serving thread, the request that would signal never goes on, and neither is
answered. A request that waits this way while it holds a lock or a permit, as above, keeps its app's
other requests out, so none of them can signal it.

### Telemetry

With `--devour http://127.0.0.1:4318` the server sends each app's logs and traces to
[Devour](https://github.com/fahmiirsyadk/devour) (or another OTLP/HTTP collector) with the app's
name as the service, and every second the counters that are on `/metrics` (requests, failures,
refusals, instructions, time, peak memory, each labelled `app`). They are pushed rather than
scraped, so the collector needs no key.

An app with [checks](#checks) has more of them: `vexxel_liveness_failures_total`,
`vexxel_readiness_failures_total` and `vexxel_startup_failures_total`; `vexxel_checks_busy_total`,
the checks that were kept waiting; `vexxel_restarts_total`; `vexxel_withheld_total`, the requests
answered 503 because it was not ready; and `vexxel_ready`, 1 while it takes traffic and 0
while it is not ready or waits to restart. Its log says when a
check first fails (`readiness check failed: exit code 1`), when it has failed as often as it may,
when the app stops or starts taking traffic (`ready for traffic`), and why it was restarted. The
checks themselves are in no trace and in no count of requests.

### The dashboard

It reads what was sent back from `devour web`: give its address as
`--devour-api http://127.0.0.1:4319`. It has four pages, in three themes (light, dark and blood)
that the header switches between and a cookie remembers. It fits a phone.

- **Apps** (`/`): request rate, failures, latency and memory; a row for each app; and the deploys,
  rollbacks and errors of the last 24 hours. It reloads every 3 seconds.
- **One app** (`/apps/APP`): its version and limits, charts of requests, failures and latency over
  15 minutes, 1 hour or 24 hours with its deploys marked, its guest memory, and the versions kept. An app with [checks](#checks) has a table of them with
  what came of each last.
- **Logs** (`/logs`): the last 24 hours, newest first, by app, text and level.
- **Traces** (`/traces`): the newest requests of the last hour and the spans of the one picked.

`no data` means the dashboard has no measurement to show for that time range. If Devour is
unreachable, the page warns you and can show `no data` even when Devour has stored measurements.
A count of 0 is a measured zero. A small positive rate can round to 0.0. Times are UTC.

An app whose checks have something to say shows that as its state, also without Devour: `Starting`,
`Not ready`, `Restarting`, `Failing` or `Busy`. `/api/apps` has it as `health`, which is `ok` when all
is well and `null` for an app without checks.

`/api/apps` covers the last minute. It reports fuel and request time per second and the most
memory a guest has used in a request.

The memory chart covers only the last few minutes, since Devour keeps 240 points of a series, and
the latency chart draws at most the newest 1,000 spans. The pages load nothing from any other
server: the fonts are the reader's own, and the one script is the theme buttons'.

Devour gives up a search after 3 seconds and leaves results out of an answer that grows too large.
When it says it did, the page says its data is partial.

The dashboard does not show CPU, the size of an app's data, or, for an app without checks, that it
stopped after a fault: the server does not record them. It has no deploy or rollback button, since the
browser's session can only read.

### Known limits

- Wasm apps share the server's process. The interpreter does not validate a module, so a module no
  compiler would write could stop the whole server.
- Wasm apps share 4 request threads: a few apps running long together delay the others.
- The control door handles requests one at a time except that, with runners enabled, a live
  `POST /control/more/try` can run alongside other requests. A slow Devour dashboard query
  holds up deploys: a page asks up to about a dozen questions, each given up after 2 seconds. The server reads a deploy's
  body before checking the key and applying any configured `max_wasm` or `max_native_source`.
- Telemetry waiting for a collector that is away is kept in memory **with no bound**, and is lost
  if the server is killed or stops while the collector is still away (it tries for 2 seconds).
  A batch can arrive twice if an answer is lost. Nothing caps the spans an app opens.
- Counters and fuel budgets start again when the server restarts.
- Trace ids are seeded from the clock, so they can be guessed.
- Deployments and the key-value store are plain files. On Linux with Blood 0.0.25 we saw
  `fsync` on temporary module and key-value files, then a rename and `fsync` on the directory.
  These calls alone do not guarantee recovery after a power loss.
- **A request to an app with a database costs about 12 ms**, against 0.5 ms without one (100
  rows, one busy Linux machine): the file is opened and closed for each request.
- No transactions for an app: each call is one statement and commits by itself.
- After a rename, older code that writes again puts values in the old column, so they are split
  between two. The server says so; merging them is up to you. It only knows the renames it applied,
  and a value equal to its column's default is not counted.
- Indexes, defaults and `NOT NULL` are not compared, and drops and type changes are not applied.
  Schema statements an app runs itself are neither preceded by a copy nor recorded.
- A statement naming a missing column answers `NotFound`, without the column's name.
- Copies are never deleted. On Linux with Blood 0.0.25 we saw `fsync` on the SQLite write-ahead
  log and database during an insert and on a temporary copy before its final rename. Recovery
  after a power loss was not tested. The latest writes or copy could still be lost.
- A deploy or a rollback waits for the app's running requests. New requests to that app queue
  until the switch finishes. A serving thread can handle another app while they wait. Another
  process can still write to the file.
- The server does not link natively on macOS or Windows
  ([the missing symbols](ROADMAP.md#the-server)).

## Apps tested on Vexxel

We tried five community apps (Notes Server, Venna, Blood Hook, BlooDB and dag.blood) on
29 December 2026 as [native apps](#native-apps), on one pre-release build of that day on x86-64
Linux. Their source files went unchanged to the server's deploy endpoint, not through
`vexxel deploy`, which picks a package's files itself. These are single trials of a few requests, not
a promise that an app works. Blood's own samples are [covered below](#bloods-own-samples) and bundled
under `examples/todobackend` and `examples/llm-gateway`.

**These results are from a build with Blood 0.0.25.** None of the community apps has been tried on
0.0.28, and a source written for 0.0.25 may need [the changes above](#from-blood-0025-to-0028).
`examples/llm-gateway` is kept as that 0.0.25 source, and does not compile on 0.0.28: `blood check`,
with this image's compiler and patched packages, refuses `http.PipeLane.Live` at `src/main.blood:216`
for want of `tls.Tls`.

The five community apps are their authors' work, under their own licences, and are not part of this
repository. We found no licence file in Notes Server or dag.blood. The script below fetches them,
and Blood for its samples, at the commits tried. It runs none of their code. Give it a new folder
outside your checkout.

```sh
sh testdata/fetch-tested-apps.sh ../tested-apps
```

| App, at the commit tried | What answered | What failed, and what it needs |
| --- | --- | --- |
| [Notes Server](https://github.com/vladpopa2007-png/notes-server/tree/1e08163eb269aba06d6d217ee4f7a655e50c59ed) | `GET /notes` gave an empty list, `POST /notes` created a note and the next `GET` showed it. | Nothing failed, and it needed no change. It keeps notes in memory only. |
| [Venna](https://github.com/turdutra/venna/tree/a3516a6f17c2ac645ac5ac0b24278ce2d00e6ece) | Deployed. Once configured, `GET /health` answered 200. Nothing else was tried. | Without settings it answers 503. It needs `API_TOKEN` (24 characters or more) in the server's environment, which every native app there can read. We also set `DATA_DIR` there to a writable folder. |
| [Blood Hook](https://github.com/juanbeniteza/blood-hook/tree/92dd06502ea1a49845ffebaf60457c36f74599bc) | Deployed. `POST /echo` answered 200 with the body's size. | The storage test failed. `POST /hook/test` and `GET /` answered 500 with `database is locked`. The cause is not known. |
| [BlooDB](https://github.com/heishi1HUMANITY/bloodb/tree/2af5db0310d50916903f7f48c4e7ed429ef6fcbc) | Deployed. `GET /health`, the only request tried, did not succeed. | `GET /health` answered 503. The app prints its usage and ends because it wants a `serve` argument and Vexxel passes none. It needs a changed start; none was tried. |
| [dag.blood](https://github.com/calionauta/dag.blood/tree/afe342cd64e7d3fc28d0f2ee70d2c66d8b3f458c) | Nothing. The deploy was refused. | It depends on a third-party Git package (datastar), which native builds do not support, so the build stops before the app's code is compiled. Its source also serves with `serve_on_signals`, which Vexxel [does not host](#native-apps). |

### Blood's own samples

Both are MIT licensed, Copyright (c) 2026 Anomaly.

- [TodoBackend](https://github.com/anomalyco/blood/tree/427981f4d5a53da52eaa1f70b75170bd23c2de46/bench/everyday/todobackend).
  The unchanged app answered all eight API calls (list, create, read, update and delete) under
  `/APP/todos`. Under `/APP/` its page loads, but its script asks for `/todos` and gets 404. At
  `https://todo.localhost/` the page works in Chrome: it lists the to-dos and adds one. Its JSON links
  still point at `http://127.0.0.1:3000`, which is written into the app.
- `examples/todobackend` is our adaptation of its paths and addresses. With `base-url.txt` set as
  [its notes](examples/todobackend/CHANGES.md) say, it answered the same eight calls, its JSON links
  carried that address, and the page and the HTML list answered 200. The page was not tried in a
  browser.
- [LLM gateway](https://github.com/anomalyco/blood/tree/427981f4d5a53da52eaa1f70b75170bd23c2de46/examples/llm-gateway).
  **It deployed, and every request answered 503**, the health check included. Vexxel passes no
  arguments, so the app starts its own load test instead of serving, and the test stopped because it
  could not open enough files. It proxies only when started with `--serve` and an upstream. No
  upstream was contacted.

## Layout

| Folder | What it is |
| --- | --- |
| `pkg/` | One folder per package. `workspace.blood` takes them all. |
| `pkg/vexxeld/` | The server: its three doors, sign-in, dashboard, telemetry, counters and scenarios. |
| `pkg/vexxeldgen/` | Writes the scenario tests of `vexxeld`. |
| `pkg/apps/` | Deployments, rollback, each app's limits and data, and the runner that executes a module. |
| `pkg/wasm/` | The Wasm interpreter. |
| `live/` | [The live way](live/README.md): apps changed one definition at a time. |
| `native/` | For [native apps](#native-apps): how the compiler and its LLVM are put in place and the patches to Blood's packages, for both ways of running them. |
| `docs/decisions/` | [Why the design is as it is](docs/decisions/): one record for each choice, rewritten when it changes. |
| `docs/designs/` | [Designs still being worked out](docs/designs/), one file for each topic. |
| `examples/hello/` | The sample app. |
| `testdata/` | Apps only the scenarios deploy. |

## Packages

`blood new pkg/NAME` adds a package (`--lib` for a library); delete the folder to remove it,
then run `blood pkg lock`. Nothing else lists packages.

CI and `mise run ci` find what they need by convention:

- the test build scans `pkg/*/package.blood`, skipping directories ending in `gen`. For each
  remaining `entry:`, it builds the program and exports its path in `<PACKAGE>_BIN`. The name
  comes from the directory, uppercased with `.` and `-` replaced by `_` (`my-tool` gives
  `MY_TOOL_BIN`).
- a package whose name ends in `gen` writes another package's scenario tests:
  `mise run generate` runs it, and CI fails when what it writes is stale.

## Releases

A push to `main` whose CI jobs all pass is released, with nothing to start by hand, when a commit
since the last tag calls for a release. A release is:

- the container image in GitHub's registry, under the name the [quick start](#quick-start) pulls,
  tagged with its version and `latest`. It is the very image the run's `image` job built and ran the
  quick start on;
- a git tag `vX.Y.Z` on the commit that was tested;
- a GitHub release with the image's digest and the commits since the last release.

[git-cliff](https://git-cliff.org) reads the [Conventional Commits](https://www.conventionalcommits.org)
subjects since the last tag and chooses the version, by `cliff.toml`:

| Commits since the last tag | Before 1.0.0 | From 1.0.0 |
| --- | --- | --- |
| A breaking change (`!` or a `BREAKING CHANGE:` footer) | minor | major |
| A feature (`feat`) | minor | minor |
| A `fix`, `perf`, `refactor` or `revert` | patch | patch |
| Anything else, such as `docs`, `ci`, `chore`, `build` or `test` | no release | no release |

The largest change among them decides. When none calls for a release, nothing is published and the
run's summary says so.

Version 0.1.0 has no tag: it was published by hand from commit `05cce6d`, and numbering starts from
it. Nothing reaches 1.0.0 by itself; a `v1.0.0` tag pushed by hand does that. The number is the
image's: `vexxel --version` does not follow it.

`latest` is the newest release. A version number belongs to one commit: it is tagged before the image
is pushed. To finish a release that stopped part of the way, re-run the failed jobs of its CI run.
That does nothing when the commit is already released, or when a newer one has taken a later number.

Runs on `main` take turns. Pushes that arrive while one is in progress wait in a queue, so each is
checked and can be released. GitHub keeps at most 100 runs waiting and cancels what arrives beyond
that, and it does not guarantee their order: a run that comes after a newer commit's release
publishes nothing. A failed or cancelled run releases nothing. The next release's notes cover the
commits that got no release of their own.

## CI

`.github/workflows/ci.yml` has one job for the image, one for the release, and two tiers,
both on the Blood version `workspace.blood` pins:

| When | What runs |
| --- | --- |
| Pull request and push to `main`, `image` | Linux: the container image builds [from source](#from-source), with the one compiler and the live way's scenarios, and runs the [quick start](#quick-start) and the [native app sample](#native-apps) on it. |
| Pull request | Linux: type check, lint, audit, scenario tests' freshness, and the fake tests tagged `smoke` or reaching a changed `.blood` file. |
| Push to `main`, `ci` | Linux: the same checks and every fake test, less what a pull request's run already passed on the same tree. |
| Push to `main`, and a pull request changing `ci.yml`, `.github/scripts` or `.github/actions`, `cd` on Linux | Type check and scenario tests' freshness, then every program built and every test, in process and against the programs. That includes the tests tagged `native-compiler`, the server's native scenarios and the live way's, against the compiler for apps [in the server's process](#apps-inside-the-servers-process), which the job builds from its source or takes from the cache. The image does not ship that compiler, and no scenario tagged `native-compiler` runs a native app as a process of its own: the fake tests of `pkg/apps` and the image's sample do that. |
| The same, `cd` on macOS and Windows | Type check (of the server's packages too) and scenario tests' freshness. Then the `vexxel` command is built and [run on what needs no server](.github/scripts/cli-test.sh), and its package's tests run except those tagged `binary`: the in-process deploy and trust scenarios, the fake control door, the warnings and the builder. Tests tagged `linux` are skipped, and on Windows `posix` too. The server is not built. No test of `pkg/apps` or `pkg/vexxeld`, the Linux server's packages, runs, in-process ones included; `pkg/wasm` and `pkg/packed` have no test files. |
| Push to `main`, `release`, after every other job passed | Linux: when a commit calls for a release, publishes the image the `image` job tested, tags the commit and writes the release ([Releases](#releases)). |

A fake test is one tagged neither `binary` nor `native-compiler`: it starts no program of this
repository. The pull request's `ci` job selects only fake tests. Its separate
`image` job builds and runs programs. Tag a fake test `@tag("smoke")`
or its scenario `@smoke` to run it on every pull request. With no fake tests tagged, or when
manifests or the lock file change, a pull request runs every fake test.

The jobs run on GitHub's runners.

### Speed and memory

`.github/workflows/perf.yml` runs on every pull request and every push to `main`. It runs
[`.github/scripts/perf.sh`](.github/scripts/perf.sh), which builds `main` (for a push, the commit
before it) and the change, loads each in turn with [wrk](https://github.com/wg/wrk), and writes both
side by side in the run's summary: open the **Performance** check of a pull request, then
**Summary**.

A native app is measured in both ways of running it. As a [process of its own](#native-apps), the
way the image ships, each load is sent twice: through Vexxel, and straight to the same built program,
run by itself and asked on its own port. The two use the same program and the same data, and take
turns to go first. Inside the server's process (`--native`), `main` is compared with the change.

The change's child loads are also run with the same app built by the state-machine compiler, the
`suspend` branch of [the fork](https://github.com/donvargax/blood) named in
[perf-suspend.pin](.github/scripts/perf-suspend.pin), through Vexxel and direct, in the same rounds.
The server, its live compiler and LLVM are the shipping ones. That compiler is a fork of Blood 0.0.28
with its own standard library and with loop checks off by default, so a difference is not all down to
how it waits. It is measured only: the image ships none of it. The report names every compiler, and
a column that could not be built or answered nothing stays in it.

| Load | Clients | What answers |
| --- | ---: | --- |
| Native app, child process | 16 and 256 | `examples/todobackend`, reading one row from SQLite |
| Waiting route, child process | 1,000 | `testdata/perf-waits`, a 3 s wait on a worker route, with one quick request meanwhile |
| Native app, inside the server | 16 | `examples/todobackend` |
| Waiting route, inside the server | 1,000 | `testdata/perf-waits` |
| Wasm app | 16 | `testdata/page`, a small HTML page |

For each it shows requests a second, median and 99th percentile latency, peak memory, threads
halfway through the load, CPU, and failed requests. Memory and CPU of the Vexxel server and of the app's process are separate rows: for
a child process the server's rows are what Vexxel adds. The live compiler is a third process and is
not counted. Each load runs 3 rounds of 16 s after 5 s of warm-up, and a cell is the median with the
lowest and highest round. Every request has its own connection, as on Vexxel's plain door. The 3 s
wait caps the waiting route at about 333 requests a second, so read its latency over 3,000 ms, memory
and CPU. A round in which no request completed shows as such, with 0 requests a
second and no latency. The quick request sent during a waiting load has until that load ends; one not answered by
then is listed under what was not measured.

**It only reports.** Nothing fails a build or blocks a merge on these figures; what could not be
measured is said in the summary. Shared runners are noisy: two runs of one commit differ, and the
spread within a run or across a few repeats does not establish a general noise floor. Do not read a
small change as real. The load runs on the same machine as what it loads. The server for child
processes is built as the image builds it (`live.main`). The server for apps inside it and for Wasm
is `vexxeld`, built with `--release`.

#### Run it yourself

You need an x86-64 Linux machine with bash, git, GNU tar and Docker or Podman, and a network: the
compilers and LLVM that the checkout pins are downloaded into container images. Nothing else has to
be installed, no port of the machine is used, and nothing is written into the checkout. From the
root of one checkout:

```sh
bash .github/scripts/perf.sh
```

The last lines name `report.md`, a Markdown report you can share as it is; it says the machine and
that it was run by hand, not in CI. Beside it are every round's wrk output and the logs. The run
builds three compilers' toolchains and then loads: the default rounds come to about 16 minutes of
loading for one checkout and 25 for two. To compare with another checkout, as CI does:

```sh
git worktree add --detach ../vexxel-main origin/main
bash .github/scripts/perf.sh --base ../vexxel-main
```

Where Podman has no systemd user session to use, as under WSL or a bare SSH login, it warns that it
falls back to `cgroupfs`. To ask for `cgroupfs` for one run, without changing your settings:

```sh
conf=$(mktemp)
printf '[engine]\ncgroup_manager="cgroupfs"\n' >"$conf"
CONTAINERS_CONF=$conf PERF_ENGINE=podman bash .github/scripts/perf.sh
```

While `CONTAINERS_CONF` is set, Podman reads that file in place of your `containers.conf`.

`--out DIR` chooses where the results go. `PERF_CPUS=8-11` pins the run to those CPUs,
`PERF_ENGINE=podman` picks Podman when both are there, and `ROUNDS`, `SECONDS_LOAD` and the other
settings at the top of [perf-measure.sh](.github/scripts/perf-measure.sh) change the loads. The tool
images stay for the next run; `docker images vexxel-perf-tools` (or `podman images`) lists them.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
