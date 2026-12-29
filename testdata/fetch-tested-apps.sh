#!/bin/sh
# Fetches the apps under the README's "Apps tested on Vexxel" from their authors' repositories, at
# the commits tried, into a new folder. It runs none of their code. Keep the folder outside this
# checkout: the apps are their authors', under their own licences, and do not belong in it.
#
#   sh testdata/fetch-tested-apps.sh DIR
set -eu

[ $# -eq 1 ] || { echo "usage: sh testdata/fetch-tested-apps.sh DIR" >&2; exit 2; }
dir=$1
mkdir "$dir" # a folder that is already there is refused

fetch() { # name owner/repository commit
    mkdir "$dir/$1"
    curl -fsSL "https://codeload.github.com/$2/tar.gz/$3" -o "$dir/$1.tar.gz"
    tar -xzf "$dir/$1.tar.gz" -C "$dir/$1" --strip-components=1
    rm "$dir/$1.tar.gz"
    echo "$dir/$1 $2 $3"
}

fetch notes-server vladpopa2007-png/notes-server 1e08163eb269aba06d6d217ee4f7a655e50c59ed
fetch venna turdutra/venna a3516a6f17c2ac645ac5ac0b24278ce2d00e6ece
fetch blood-hook juanbeniteza/blood-hook 92dd06502ea1a49845ffebaf60457c36f74599bc
fetch bloodb heishi1HUMANITY/bloodb 2af5db0310d50916903f7f48c4e7ed429ef6fcbc
fetch dag.blood calionauta/dag.blood afe342cd64e7d3fc28d0f2ee70d2c66d8b3f458c
# Blood itself, for its two samples: bench/everyday/todobackend and examples/llm-gateway.
fetch blood anomalyco/blood 427981f4d5a53da52eaa1f70b75170bd23c2de46
