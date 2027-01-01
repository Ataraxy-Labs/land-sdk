# land SDK for PHP

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as an array.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies beyond `ext-json`, PHP 8.1 or newer.

It is not published to Packagist yet. Add the public repository to Composer.

```sh
composer config repositories.land-sdk vcs https://github.com/Ataraxy-Labs/land-sdk
composer require ataraxy-labs/useland:^0.3
```

```php
use Useland\Land;
use Useland\RefusedException;

$land = new Land(cwd: "/path/to/repo");

try {
    $answer = $land->merge(["sub/api", "sub/ledger"], onto: "main");
    echo $answer["local"]["push"]; // the push command that moves main
} catch (RefusedException $e) {
    print_r($e->answer["refused"]);
    echo $e->fix;
}

$land->status();                               // who you are, this month's usage, recent merges
$land->check(["users"]);                       // test your uncommitted changes on land
$land->build("web");                           // build on land's Linux and copy the result here
$land->logs("users");                          // the output of a failed test
$land->runners->list();                        // your own machines
$land->secrets->set("STRIPE_KEY", getenv("STRIPE_KEY"));
```

Every non-zero exit throws an exception with `exit`, `fix` (the command that fixes it), `docs` and the whole `answer`.
Each one extends `Useland\LandException`, so catching that catches them all.

| exit | exception | means |
|---|---|---|
| 1 | `RefusedException` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `UsageException` | a usage or local error |
| 3 | `StillRunningException` | land is still working, so make the same call again |
| 4 | `CouldNotCheckException` | land could not check, so make the same call again |

`run` gives the whole JSON object of any call. Tests run against a fake `land` in `fake` with
`php tests/land_test.php`.
