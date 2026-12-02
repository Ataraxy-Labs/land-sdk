# node-playwright

Browser end-to-end tests with Playwright: Node 24, the repository's own dependencies (pnpm, yarn or npm by its lock
file), and Chromium with its system libraries installed once in setup. One unit per spec file, so a change reruns only
the browser tests that read what it touched. Offered beside the repository's unit test recipe.

when: package.json playwright.config.ts|playwright.config.js|playwright.config.mjs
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
PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright node_modules/.bin/playwright install --with-deps chromium
```

## tests e2e-folder

```
# name  folder  files                        command
e2e     .       e2e/**/*.spec.{ts,js}        PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright node_modules/.bin/playwright test --project=chromium {file}  ;; cpu=2
```

## tests tests-folder

```
# name  folder  files                        command
e2e     .       tests/**/*.spec.{ts,js}      PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright node_modules/.bin/playwright test --project=chromium {file}  ;; cpu=2
```

## tests whole

```
# name  folder  files  command
e2e     .       -      PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright node_modules/.bin/playwright test --project=chromium  ;; cpu=2
```
