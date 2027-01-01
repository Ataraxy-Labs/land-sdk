# java-gradle

JDK 21 from Debian, every project's dependencies downloaded once through the repository's Gradle wrapper, test classes built
once and the tests run after them. Gradle writes to its home as it runs, so each command uses its own copy.

when: build.gradle.kts|build.gradle

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq --no-install-recommends openjdk-21-jdk-headless
export GRADLE_USER_HOME=/opt/gradle
cat > /tmp/fetch.gradle <<'EOF'
allprojects { tasks.register('landFetch') { doLast {
  configurations.findAll { it.canBeResolved }.each { it.incoming.artifactView { lenient = true }.files.files }
} } }
EOF
./gradlew --no-daemon -q -I /tmp/fetch.gradle landFetch
chmod -R a+rwX /opt/gradle
```

## tests

```
# name  folder  files  command
build   .       -  cp -r /opt/gradle /tmp/gradle && GRADLE_USER_HOME=/tmp/gradle ./gradlew --offline --no-daemon -q testClasses ;; keep
test    .       -  cp -r /opt/gradle /tmp/gradle && GRADLE_USER_HOME=/tmp/gradle ./gradlew --offline --no-daemon test && { find . -path '*/test-results/*/TEST-*.xml' | grep -q . || { echo 'land: no test ran' >&2; exit 1; }; } ;; after=build
```
