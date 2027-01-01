# java-maven

JDK 21 and Maven from Debian, dependencies downloaded once so tests run offline, test classes built once and `mvn test`
run after them. Setup downloads by running `mvn test` with no test chosen, on stand-ins that have the names of the
sources and none of their text, so an edit of a source does not run it again. A project that refuses the stand-ins, for a
style rule say, is run on its own sources.

when: pom.xml

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq --no-install-recommends openjdk-21-jdk-headless
apt-get install -y -qq --no-install-recommends maven
tree=$PWD
fetch() { cd "$1" && mvn -B -q -Dmaven.repo.local=/opt/m2 -Dtest='*#landNone' -Dsurefire.failIfNoSpecifiedTests=false -DfailIfNoTests=false -Dmaven.test.failure.ignore=true test; }
named() { find "$tree" -name .git -prune -o "$@" -print; }
named -type d | sed 's|^|/tmp/names|' | xargs -d '\n' mkdir -p
named -type f ! -name '*.java' ! -name '*.kt' ! -name '*.scala' ! -name '*.groovy' | xargs -r -d '\n' cp -s --parents -t /tmp/names
named -type f ! -name module-info.java \( -name '*.java' -o -name '*.kt' -o -name '*.scala' -o -name '*.groovy' \) | awk '{ f = "/tmp/names" $0; print "class Land" NR " {}" > f; close(f) }'
(fetch "/tmp/names$tree") >/dev/null 2>&1 || (cp -rs "$tree" /tmp/sources && fetch /tmp/sources)
rm -rf /tmp/names /tmp/sources
chmod -R a+rwX /opt/m2
```

## tests

```
# name  folder  files  command
build   .       -  mvn -o -B -q -Dmaven.repo.local=/opt/m2 test-compile ;; keep
test    .       -  mvn -o -B -q -Dmaven.repo.local=/opt/m2 test && { find . -path '*/surefire-reports/TEST-*.xml' | grep -q . || { echo 'land: no test ran' >&2; exit 1; }; } ;; after=build
```
