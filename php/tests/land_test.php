<?php
// Runs the SDK against the fake `land` in fake, named as the executable. No test framework: `php tests/land_test.php`
// exits 0 when every check passes.
declare(strict_types=1);

require __DIR__ . '/../src/Land.php';

use Useland\{Land, LandException, RefusedException, StillRunningException, UsageException};

$failed = 0;
function eq(mixed $want, mixed $got): void
{
    if ($want !== $got) {
        throw new Exception('wanted ' . var_export($want, true) . ', got ' . var_export($got, true));
    }
}
function throws(string $class, callable $f): LandException
{
    try {
        $f();
    } catch (LandException $e) {
        eq($class, $e::class);
        return $e;
    }
    throw new Exception("no $class");
}
function test(string $name, callable $body): void
{
    global $failed;
    $log = sys_get_temp_dir() . '/useland-php-' . bin2hex(random_bytes(6));
    try {
        $body(new Land(realpath(__DIR__ . '/../../fake/land'), env: ['FAKE_LAND_LOG' => $log]), $log);
        echo "ok   $name\n";
    } catch (Throwable $e) {
        $failed++;
        echo "FAIL $name: {$e->getMessage()}\n";
    }
}
$argv_of = fn (string $log): string => trim(file_get_contents($log));

test('merge returns the answer and passes --json', function (Land $land, string $log) use ($argv_of) {
    $a = $land->merge(['sub/ok'], onto: 'main');
    eq(['sub/ok'], $a['landed']);
    eq('git push --atomic origin abc:refs/heads/main refs/land/attestations', $a['local']['push']);
    eq('merge sub/ok --onto main --json', $argv_of($log));
});
test('exit 1 is refused and keeps the answer', function (Land $land) {
    $e = throws(RefusedException::class, fn () => $land->merge(['sub/bad'], onto: 'main'));
    eq(1, $e->exit);
    eq(1, count($e->answer['refused']));
});
test('exit 2 carries fix and docs', function (Land $land) {
    $e = throws(UsageException::class, fn () => $land->logs('users'));
    eq('land check', $e->fix);
    eq('https://useland.dev/docs/errors#exit-2', $e->docs);
});
test('exit 3 is still running', function (Land $land) {
    eq('land add', throws(StillRunningException::class, fn () => $land->add())->fix);
});
test('check, build and cancel', function (Land $land, string $log) use ($argv_of) {
    eq(true, $land->check(['users'], onto: 'main', restore: true)['ok']);
    eq('check users --onto main --restore --json', $argv_of($log));
    eq('broken', throws(RefusedException::class, fn () => $land->check(['broken']))->answer['failing'][0]['test']);
    $land->build('web');
    eq('build web --json', $argv_of($log));
    eq(true, $land->cancel('j1')['cancelled']);
    eq('cancel j1 --json', $argv_of($log));
});
test("shell puts --json before the command, and its exit is an answer", function (Land $land, string $log) use ($argv_of) {
    eq(['exit' => 1, 'output' => "no\n"], $land->shell->run(12, 'false'));
    eq('shell 12 --json -- false', $argv_of($log));
    $land->shell->end(12);
    eq('shell 12 --end --json', $argv_of($log));
});
test('runners', function (Land $land, string $log) use ($argv_of) {
    $land->runners->add('box', label: 'gpu');
    eq('runner add box --label gpu --json', $argv_of($log));
    $land->runners->rm('box');
    eq('runner rm box --json', $argv_of($log));
});
test('status, repos, github and verify', function (Land $land, string $log) use ($argv_of) {
    eq('me', $land->status()['owner']);
    $land->repos->rm('me/shop');
    eq('repo rm me/shop --yes --json', $argv_of($log));
    eq(true, $land->github(true)['check']);
    eq('github on --json', $argv_of($log));
    eq(true, $land->verify('HEAD', 'keys.json', protected: 'main')['ok']);
    eq('verify HEAD --pubkey keys.json --protected main --json', $argv_of($log));
});
test("a secret's value goes on stdin", function (Land $land, string $log) use ($argv_of) {
    $land->secrets->set('STRIPE_KEY', 'sk_test_1');
    eq('secret set STRIPE_KEY --json', $argv_of($log));
    eq('sk_test_1', file_get_contents("$log.stdin"));
    $land->secrets->setFrom('AWS_TOKEN', 'oidc:sts.amazonaws.com');
    eq('secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json', $argv_of($log));
});

echo $failed === 0 ? "9 passed\n" : "$failed failed\n";
exit($failed === 0 ? 0 : 1);
