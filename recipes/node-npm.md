# node-npm

Node 24 from nodejs.org, dependencies from package-lock.json with npm ci. One unit per Vitest or Jest file, or the
package's own test script when it uses neither.

when: package.json
group: node

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq curl ca-certificates xz-utils
curl -fsSL https://nodejs.org/dist/v24.11.1/node-v24.11.1-linux-x64.tar.xz | tar -xJ -C /usr/local --strip-components=1
if [ -f package-lock.json ]; then GIT_DIR=/nonexistent npm ci --no-audit --no-fund; else GIT_DIR=/nonexistent npm install --no-audit --no-fund; fi
```

## tests vite-plus if package.json has "vite-plus"|vp test

```
# name  folder  files  command
spec    .       **/{*.test,*.spec}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  if [ -x node_modules/.bin/vitest ]; then b="node_modules/.bin/vitest run"; else b="node_modules/.bin/vp test run"; fi; NO_UPDATE_NOTIFIER=1 $b {file}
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

## tests node-test if package.json has node --test

```
# name  folder  files  command
build   .       -  if grep -q '"workspaces"' package.json; then npm run build --workspaces --if-present; else npm run build --if-present; fi  ;; keep
spec    .       **/{*.test,*-test,*_test,test-*,test,test/**/*}.{ts,mts,cts,js,mjs,cjs}  node --test {file}  ;; after=build
```

## tests test-script

```
# name  folder  files  command
test    .       -  npm test
```
