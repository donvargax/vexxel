# Upgrading

## A server with a live store: from Blood 0.0.29 to 0.0.30

**A server on Blood 0.0.30 opens a live store written on Blood 0.0.29.** Nothing has to be exported
or imported: back up the data volume, then start the new image on it. It builds native apps again as
it starts.

This was tried with three stores written by Vexxel 0.9.0, each holding sample apps and a change
published only to the store: native child apps, Wasm apps, and native child apps whose
`workspace.blood` says `toolchain: "0.0.29"`. A server on 0.0.30, built from source into the image,
opened a copy of each. It served the published change, took another publish and rolled it back.

It was not tried with stores written by Vexxel 0.7.0 or 0.8.0, with app databases or key-value data,
assets, hostnames of your own or a large store, or with native apps inside the server. Going back to
the old image after the new one has run on the data was not tried either.

A `blood` on 0.0.30 that you run yourself refuses a checkout pinned to 0.0.29, which the server did
not. Raise the pin, or, for a checkout you trust, put `BLOOD_TOOLCHAIN=0.0.29` before the command.

From Blood 0.0.28, first follow the next section with Vexxel 0.9.0 as the new image. Going from
0.0.28 straight to 0.0.30 was not tried.

## A server with a live store: from Blood 0.0.28 to 0.0.29

> [!WARNING]
> **This upgrade breaks an existing live store. Do not start the new image on your data.** A server
> on Blood 0.0.29 does not open a store written on Blood 0.0.28. It exits as it starts, so **no app
> is served**:
>
> ```text
> blood truth server: failed to start or lost its pipe
> vexxeld-live: could not start the compiler /opt/vexxel/compiler/blood
> ```
>
> Your live edits exist only in that store, not in the checkout you imported. **Export them while you
> still run the old image.** Until then do not pull `latest` over the image you run.

This is for every Vexxel release whose compiler says 0.0.28:

```sh
docker exec "${name:-vexxel}" /opt/vexxel/compiler/blood --version
```

The way over is to export the source from the old server, start the new one with an empty store,
import the source and deploy every app again. Everything happens on a copy of the data, and the
volume you run now is not changed. Your apps are not reachable while you copy it, restart, and
rebuild. You need bash, Docker, curl and jq. The commands are for the image and its volume; give the
`docker run` lines whatever else you give yours (ports, `--https`, `--host`, `--runners`).

**1. Say what you run.** Use a new folder for `work`, and keep it until you are satisfied.

```sh
name=${name:-vexxel}                  # the container you run now
data=${data:-vexxel-data}             # its volume
port=${port:-8080}
control=${control:-8081}
new=${new:?set new to the image on Blood 0.0.29 that you are moving to}
old=$(docker inspect -f '{{.Image}}' "$name")  # the image you run now, by its id
work=$(mktemp -d "$PWD/vexxel-upgrade.XXXXXX")
suffix=${work##*.}                    # makes every name below new
backup=$data-backup-$suffix           # the backup volume
copy=$data-upgrade-$suffix            # the volume you will upgrade
upgrade=$name-upgrade-$suffix         # the container this procedure starts
cid=                                  # its id, once there is one
echo "old=$old work=$work backup=$backup copy=$copy"   # write these down
```

**2. Stop writes, and back up.** Tell everyone to stop `publish`, `import`, `deploy`, `rollback` and
pushes until you are done: the server has no read-only mode. Then stop it and copy the volume twice,
into a backup and into the copy you will upgrade.

```sh
docker stop "$name"
for volume in "$backup" "$copy"; do
    docker volume create "$volume" >/dev/null
    docker run --rm --user 0 --entrypoint cp -v "$data":/from:ro -v "$volume":/to "$old" -a /from/. /to/
done
```

**3. Run the old image on the copy.**

```sh
start() {   # IMAGE
    if [ -n "$cid" ]; then docker rm -f "$cid" >/dev/null 2>&1; fi   # this procedure's own, on a retry
    id=$(docker create --name "$upgrade" -p "127.0.0.1:$port:8080" -p "127.0.0.1:$control:8081" \
        -v "$copy":/data "$1") || return 1
    cid=$id
    echo "$cid" > "$work/container"
    docker start "$cid" >/dev/null || return 1
    until docker exec "$cid" sh -c 'test -s /data/vexxel/key &&
        grep -q "END CERTIFICATE" /data/vexxel/tls/ca.pem' 2>/dev/null; do
        [ "$(docker inspect -f '{{.State.Running}}' "$cid")" = true ] || { docker logs "$cid"; return 1; }
        sleep 1
    done
    docker cp "$cid":/data/vexxel/key "$work/key"
    docker cp "$cid":/data/vexxel/tls/ca.pem "$work/ca.pem"
    { printf 'Authorization: Bearer '; cat "$work/key"; } > "$work/header"
    # The doors open once the apps are built, which can take minutes.
    until curl -sf -o /dev/null --cacert "$work/ca.pem" -H @"$work/header" "https://127.0.0.1:$control/control/apps"; do
        [ "$(docker inspect -f '{{.State.Running}}' "$cid")" = true ] || { docker logs "$cid"; return 1; }
        sleep 2
    done
}
live() { curl -sS --fail-with-body --cacert "$work/ca.pem" -H @"$work/header" --data-binary "$2" "https://127.0.0.1:$control/control/more/$1"; }
body() { jq -cn --arg file "$1" --arg label "$2" '{app:"",file:$file,label:$label,dir:""}'; }
start "$old"
```

**4. Export the live store.** `list` names every file and definition, and `read` gives one
definition's text as it is now, live edits included. This puts the files back together.

```sh
export_store() {   # FOLDER
    mkdir "$1"
    live list "$(body '' '')" > "$1.list"
    while IFS=$'\t' read -r file label; do
        [ -n "$label" ] || continue
        text=$(live read "$(body "$file" "$label")")
        [ -n "$text" ] || continue
        mkdir -p "$1/$(dirname "$file")"
        if [ -s "$1/$file" ]; then echo >> "$1/$file"; fi
        printf '%s\n' "$text" >> "$1/$file"
    done < "$1.list"
}
export_store "$work/export"
curl -sS --cacert "$work/ca.pem" -H @"$work/header" "https://127.0.0.1:$control/control/apps" |
    jq -r '.apps[].app' > "$work/apps"
docker exec "$cid" sh -c 'ls /data/vexxel/live/native-apps 2>/dev/null || true' > "$work/native"
cat "$work/apps" "$work/native"
while read -r app; do
    echo "$app: $(docker exec "$cid" tail -n 1 "/data/vexxel/apps/$app/audit.log" < /dev/null)"
done < "$work/apps"
```

**5. Check the export before going on.** Compare it with the checkout you imported from:

```sh
# diff -r path/to/your/checkout "$work/export"
```

Every difference should be a change you know was made live. For example, after the sample in
`examples/processes` had its greeting changed by a live `publish`, this was the whole difference:

```text
diff -r processes/greeting/lib.blood export/greeting/lib.blood
3c3
< pub fn word() -> str { "hello" }
---
> pub fn word() -> str { "howdy" }
```

`list` names definitions, so this is **not a full export of arbitrary files**. Copy into
`$work/export` anything it does not give that your apps need: assets (`import` reports `assets=N`),
other files that are not Blood, and lockfiles. Read through the difference for lost comments.
If a source needs a change for Blood 0.0.29, make it in `$work/export` (`blood guide upgrading`).

**Then check what step 7 would publish.** `deploy` publishes the source **as the store has it now**,
which is not always what an app serves:

- An app whose last line above says `rollback` serves an older version than the store's.
- A publish that answered `saved, deployment failed`, or any change saved and not deployed, is in
  the export too. The log does not show these: check your own records.

For each such app, either make `$work/export` say what you want served, or remove its line from
`$work/apps`. An app left out keeps serving its old version, and a later `publish` does not deploy
it until you have run `deploy` for it.

**6. Start the new image with an empty store.** The old store stays, renamed, in the copy.

```sh
docker rm -f "$cid" >/dev/null
docker run --rm --entrypoint mv -v "$copy":/data "$new" /data/vexxel/live /data/vexxel/live.blood-0.0.28
start "$new"
```

Deployed apps are built again from the source they were deployed with, and serve what they served.
The store is empty.

**7. Import, then deploy every app again.** Deploying is not optional, even though the apps already
answer: without it a later `publish` is saved and not deployed (`expected exactly one build entry`).

The loop takes an app to come from the store when `$work/export` has a folder of the app's name at
its top, which is how the samples are laid out (`web/`, `greet/`). If yours are laid out otherwise,
run `deploy` for each of those yourself.

```sh
docker cp "$work/export" "$cid":/data/export
live import '{"app":"","file":"","label":"","dir":"/data/export"}'
while read -r app; do
    if [ ! -d "$work/export/$app" ]; then echo "$app: not in the live store, left as it is"; continue; fi
    native=false
    if grep -qx "$app" "$work/native"; then native=true; fi
    live deploy "$(jq -cn --arg app "$app" --argjson native "$native" '{app:$app,file:"",label:"",dir:"",native:$native}')"
    echo
done < "$work/apps"
```

**8. Verify.** The store must give back what you exported, and the whole of it must check.

```sh
export_store "$work/after"
diff -r "$work/export" "$work/after" && echo "the store holds the export"
live check "$(body '' '')"
```

Then ask each app for something whose answer shows your latest edit, and `publish` a small change.
The container `$upgrade` on the volume `$copy` is now your server. Keep `$data` and `$backup` until
you no longer want to go back.

**To go back**, at any step after step 1, also when nothing was started or a start failed. This
removes only the container this procedure made, and starts your old one, whose volume has not
changed:

```sh
if [ -n "$cid" ]; then docker rm -f "$cid"; fi
docker start "$name"
```

The old server takes a while to answer, as at any start. What was written to the copy after step 2,
apps' data included, is not in the old volume. In a new shell, the id is in `$work/container`.

**What was tried, and what was not.** This was run on small sample apps. The export gave their
files back exactly, and deployment history stayed. It has **not** been tried with assets or other
files that are not Blood, app databases or key-value data, hostnames, a large store, or a server
built from source (the same steps apply to its data folder).

## Pins

[Renovate](https://docs.renovatebot.com) proposes new versions (`.github/renovate.json5`): the
Blood compiler in `workspace.blood`, the Git dependencies' tags in each `package.blood`, the tools
in `mise.toml` and the workflow actions. Each lands through its own pull request once CI passes.
The committed file alone does not make Renovate run: install the Renovate App on the repository
and see a pull request open before counting on it.

Renovate cannot write `package.lock`, so a new compiler or dependency tag fails the pull request's
CI at `blood pkg fetch` and does not land by itself. Check out the pull request's branch, then:

```sh
blood pkg update
mise run ci
```

Commit `package.lock` and push. A compiler you do not have yet is installed with
`blood toolchain install X.Y.Z`.

To move a pin yourself, edit it and do the same. A new compiler can change what `blood lint` and
the generator say: read CI's output, and run `mise run generate` when the scenario tests are stale.

The image has one compiler: it builds the server, checks live edits and builds each native app. It is
the published image of the fork's `live-edit` branch that the `Dockerfile` names in `LIVE_COMPILER`,
by commit and digest, and it has to be a fork of the version `workspace.blood` pins. To move it,
change that line and nothing else: the image holds the compiler ready-built. `native/procs.sh` patches its packages, and stops when
`native/packages-procs/listen.patch` does not fit. Look that every way `pkg/http` opens a listener
is still patched. Each program's name holds the toolchain's stamp, so a server with another builds
its apps again at start. Raise the number in `program_name` (`pkg/apps/procs.blood`) when what the
server expects of a built program changed.

The compiler for apps run inside the server (`--native`) is another, which the image does not have:
the fork's published image, named in `native/suspend.pin` by its commit and digest. It is a fork of
Blood 0.0.28, which may be older than the version `workspace.blood` pins. CI builds that commit from
source with the stock Blood it forks. To move it, change both there and `base` in
`.github/scripts/native-compiler.sh`, then
carry the patches in `native/packages/` over to the fork's `std` and `pkg` at that commit;
`native/build.sh` stops when one does not fit. `sqlite-paths.patch` keeps a database that an app
opens by a relative name in the app's folder; scenario `ID-NATIVE-21` fails without it. A patch that
fits can still be wrong, and nothing says so. A request's record starts with the words of the fork's
own tasks, so look in the new `std/rt/smloop.blood`: `T_BYTES` must not have grown into the words
that `std/rt/vexxel.blood` and `pkg/apps/host.blood` keep after it, and nothing may follow a task's
`T_CARRIER` without a check, as it is 0 in a request. Raise `INTERFACE` in `pkg/apps/native.blood`
when the exports, a request's record or the shim changed, and when a fix to the patched runtime has
to reach apps already built, which each have the runtime inside: apps are then built again when the
server starts.
