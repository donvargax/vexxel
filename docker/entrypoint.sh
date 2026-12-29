#!/usr/bin/env bash
# Runs Devour (collector and read API) and the Vexxel server side by side; arguments go to
# `vexxeld serve`. Devour listens only inside the container. If any of them exits, the others are
# stopped and so is the container.
devour serve --data-dir /data/devour &
devour=$!
devour web --port 4319 --data-dir /data/devour &
web=$!
vexxeld serve --data /data/vexxel --compiler /opt/vexxel/compiler/blood --native /opt/vexxel/compiler \
    --public 0.0.0.0:8080 --control 0.0.0.0:8081 \
    --devour http://127.0.0.1:4318 --devour-api http://127.0.0.1:4319 "$@" &
server=$!
stopping=
trap 'stopping=1' TERM INT
wait -n "$devour" "$web" "$server"
code=$?
# The server first: stopping, it sends Devour what it still holds.
kill -TERM "$server" 2>/dev/null
wait "$server"
server_code=$?
kill -TERM "$web" 2>/dev/null
wait "$web"
kill -TERM "$devour" 2>/dev/null
wait "$devour"
devour_code=$?
if [ -n "$stopping" ]; then
    exit $((server_code ? server_code : devour_code))
fi
echo "vexxel: the server or Devour exited on its own" >&2
exit $((code ? code : 1))
