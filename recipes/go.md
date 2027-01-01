# go

Go from go.dev, modules downloaded once (including nested sub-modules) so tests run offline, one unit per package folder.
One unit builds the standard library, once, into a build cache that each of the others starts from, and one builds every
package, as `go test ./...` does for those with no test. A folder whose tests are all behind build constraints that do not
hold here (`//go:build integration`, `_windows_test.go`) gets no unit, since `go test ./...` passes over it.

when: go.mod

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq curl ca-certificates gcc libc6-dev
curl -fsSL https://go.dev/dl/go1.27.4.linux-amd64.tar.gz | tar -xz -C /usr/local
ln -sf /usr/local/go/bin/go /usr/local/bin/
export HOME=/root GOMODCACHE=/opt/gomod GOTOOLCHAIN=local GOFLAGS=-modcacherw
mkdir -p /opt/gomod
find . -name go.mod -not -path '*/vendor/*' -execdir go mod download \;
chmod -R a+rX /opt/gomod
```

## tests

```
# name  folder  files  command
std     .       -  export GOTOOLCHAIN=local GOCACHE=$PWD/.land-gocache && cd $(mktemp -d) && go mod init stdcache && (echo 'package stdcache'; go list std | grep -vE '(^|/)(internal|vendor)(/|$)' | sed 's/.*/import _ "&"/') > std_test.go && go test -c -o /dev/null . ;; keep cpu=4
build   .       -  mkdir -p ~/.cache && cp -rs $PWD/.land-gocache ~/.cache/go-build && GOMODCACHE=/opt/gomod GOPROXY=off GOTOOLCHAIN=local go build -buildvcs=false -o /dev/null ./... ;; after=std
pkg     .       **/*_test.go  mkdir -p ~/.cache && cp -rs $PWD/.land-gocache ~/.cache/go-build && cd {dir} && GOMODCACHE=/opt/gomod GOPROXY=off GOTOOLCHAIN=local go test . ;; after=std
```
