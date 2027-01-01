# node-bun

Bun with dependencies from bun.lock or bun.lockb. One unit per directory of test files with `bun test {files}` (or
Vitest/Jest when package.json names them).

when: package.json bun.lock|bun.lockb
group: node

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq curl ca-certificates unzip
curl -fsSL https://bun.sh/install | BUN_INSTALL=/usr/local bash -s "bun-v1.4.5"
chmod a+rx /usr/local/bin/bun
if [ -f bun.lock ] || [ -f bun.lockb ]; then GIT_DIR=/nonexistent bun install --frozen-lockfile; else GIT_DIR=/nonexistent bun install; fi
```

## tests bun if package.json has bun test

```
# name  folder  files  command
spec    .       **/{*.test,*_test,*.spec,*_spec}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  bun test {files}
```

## tests vitest if package.json has "vitest"

```
# name  folder  files  command
spec    .       **/{*.test,*.spec}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  node_modules/.bin/vitest run {file}
```

## tests jest if package.json has "jest"

```
# name  folder  files  command
spec    .       **/{*.test,*.spec,test,spec,__tests__/**/*}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  node_modules/.bin/jest --coverage=false --verbose=false --runTestsByPath {file}
```

## tests bun

```
# name  folder  files  command
spec    .       **/{*.test,*_test,*.spec,*_spec}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  bun test {files}
```

## tests test-script

```
# name  folder  files  command
test    .       -  bun run test
```
