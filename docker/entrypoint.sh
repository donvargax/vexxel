#!/usr/bin/env bash
# Runs Devour and the Vexxel server side by side; arguments go to `vexxeld serve`. Devour listens
# only inside the container. If either one exits, the other is stopped and so is the container.
devour serve --data-dir /data/devour &
devour=$!
vexxeld serve --data /data/vexxel --public 0.0.0.0:8080 --control 0.0.0.0:8081 \
    --devour http://127.0.0.1:4318 "$@" &
server=$!
stopping=
trap 'stopping=1' TERM INT
wait -n "$devour" "$server"
code=$?
# The server first: stopping, it sends Devour what it still holds.
kill -TERM "$server" 2>/dev/null
wait "$server"
server_code=$?
kill -TERM "$devour" 2>/dev/null
wait "$devour"
devour_code=$?
if [ -n "$stopping" ]; then
    exit $((server_code ? server_code : devour_code))
fi
echo "vexxel: the server or Devour exited on its own" >&2
exit $((code ? code : 1))
