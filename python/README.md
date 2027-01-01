# land SDK for Python

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies, Python 3.9 or newer.

```python
import os
from useland import Land, RefusedError

land = Land(cwd="/path/to/repo")

try:
    answer = land.merge(["sub/api", "sub/ledger"], onto="main")
    print(answer["local"]["push"])  # the push command that moves main
except RefusedError as e:
    print(e.answer["refused"], e.fix)

land.status()               # who you are, this month's usage, recent merges
land.check(["users"])       # test your uncommitted changes on land
land.build("web")           # build on land's Linux and copy the result here
land.logs("users")          # the output of a failed test
land.runners.list()         # your own machines
land.secrets.set("STRIPE_KEY", os.environ["STRIPE_KEY"])
```

Every non-zero exit raises an error with `code`, `fix` (the command that fixes it), `docs` and the whole `answer`.

| exit | error | means |
|---|---|---|
| 1 | `RefusedError` | a branch was refused (`answer` still holds what landed), or a check failed |
| 2 | `UsageError` | a usage or local error |
| 3 | `StillRunningError` | land is still working, so make the same call again |
| 4 | `CouldNotCheckError` | land could not check, so make the same call again |

Tests run against a fake `land` in `fake` with `python3 -m unittest discover -s tests`. It is on PyPI as `useland`.

```sh
pip install useland
```
