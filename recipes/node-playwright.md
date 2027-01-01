# node-playwright

Browser end-to-end tests with Playwright: Node 24, the repository's own dependencies (pnpm, yarn or npm by its lock
file), and the browsers its configuration names, with their system libraries, installed once in setup. Every project of
the configuration runs. One unit per test file when the configuration names one `testDir` and nothing else about which
files are tests (write that folder for `tests`); otherwise Playwright runs them all at once. Offered beside the
repository's unit test recipe.

when: package.json playwright.config.ts|playwright.config.js|playwright.config.mjs|playwright.config.mts|playwright.config.cjs|playwright.config.cts
group: e2e

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq curl ca-certificates xz-utils
curl -fsSL https://nodejs.org/dist/v24.11.1/node-v24.11.1-linux-x64.tar.xz | tar -xJ -C /usr/local --strip-components=1
if [ -f pnpm-lock.yaml ]; then npm install -g pnpm && pnpm install --frozen-lockfile
elif [ -f yarn.lock ]; then npm install -g yarn && yarn install --frozen-lockfile
else npm ci; fi
config=$(grep -v '^ *//' playwright.config.*) browsers=chromium
case $config in *irefox*) browsers="$browsers firefox";; esac
case $config in *webkit*|*Safari*|*iPhone*|*iPad*) browsers="$browsers webkit";; esac
PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright node_modules/.bin/playwright install --with-deps $browsers
```

## tests tests-folder

```
# name  folder  files                        command
e2e     .       tests/**/*.{spec,test}.{ts,tsx,js,jsx,mts,cts,mjs,cjs}  PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS=1 node_modules/.bin/playwright test {file}  ;; cpu=2
```

## tests whole

```
# name  folder  files  command
e2e     .       -      PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS=1 node_modules/.bin/playwright test  ;; cpu=2
```
