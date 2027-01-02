#!/bin/sh
# Two files of lyrebird are under the GPL, which the App Store cannot give out. Makes a copy of lyrebird with those of own/
# in their place, for `go build -modfile=../build/disguise.mod`. Stops if anything else under the GPL would get into the app.
set -eu
cd "$(dirname "$0")"
name=gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird
go mod download "$name"
theirs=$(go list -m -f '{{.Dir}}' "$name")
copy=../build/lyrebird
mkdir -p ../build
[ ! -d "$copy" ] || chmod -R u+w "$copy"
rm -rf "$copy"
cp -R "$theirs" "$copy"
chmod -R u+w "$copy"
rm "$copy/LICENSE-GPL3.txt" "$copy/internal/x25519ell2/x25519ell2_test.go"
cp own/x25519ell2/x25519ell2.go "$copy/internal/x25519ell2/"
cp own/meeklite/transport.go "$copy/transports/meeklite/"
cp go.mod ../build/disguise.mod
cp go.sum ../build/disguise.sum
go mod edit -replace="$name=$copy" ../build/disguise.mod
# One after another and not in a pipe: that would hide a failure of the first.
go list -modfile=../build/disguise.mod -deps -f '{{if not .Standard}}{{.Dir}}{{"\n"}}{{.Module.Dir}}{{end}}' . > ../build/parts.txt
sort -u -o ../build/parts.txt ../build/parts.txt
while read -r at; do
    [ -n "$at" ] || continue
    grep -d skip -lE 'GNU (Affero |Lesser )?General Public|SPDX-License-Identifier:.*[GL]PL' "$at"/* || [ $? = 1 ]
done < ../build/parts.txt > ../build/gpl.txt
if [ -s ../build/gpl.txt ]; then
    cat ../build/gpl.txt >&2
    echo 'These files cannot go into the App Store' >&2
    exit 1
fi
