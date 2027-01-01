// Runs the SDK against the fake `land` in fake, put first on PATH.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync, mkdtempSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, resolve } from "node:path"
import { Land, RefusedError, UsageError, StillRunningError } from "../src/index.ts"

const log = join(mkdtempSync(join(tmpdir(), "land-sdk-")), "argv")
process.env.PATH = `${resolve(import.meta.dirname, "../../fake")}:${process.env.PATH}`
process.env.FAKE_LAND_LOG = log
const land = new Land()

test("merge returns the typed answer and passes --json", async () => {
  const a = await land.merge(["sub/ok"], "main")
  assert.deepEqual(a.landed, ["sub/ok"])
  assert.equal(a.local?.push, "git push --atomic origin abc:refs/heads/main refs/land/attestations")
  assert.equal(readFileSync(log, "utf8").trim(), "merge sub/ok --onto main --json")
})

test("exit 1 is RefusedError and keeps the answer", async () => {
  await assert.rejects(land.merge(["sub/bad"], "main"), (e: unknown) => e instanceof RefusedError && e.code === 1 && (e.answer.refused as unknown[]).length === 1)
})

test("exit 2 carries fix and docs", async () => {
  await assert.rejects(land.logs("users"), (e: unknown) =>
    e instanceof UsageError && e.fix === "land check" && e.docs === "https://useland.dev/docs/errors#exit-2")
})

test("exit 3 is StillRunningError with the command to run again", async () => {
  await assert.rejects(land.add(), (e: unknown) => e instanceof StillRunningError && e.fix === "land add")
})

test("check, build and cancel", async () => {
  assert.equal((await land.check(["users"], { onto: "main", restore: true })).ok, true)
  assert.equal(readFileSync(log, "utf8").trim(), "check users --onto main --restore --json")
  await assert.rejects(land.check(["broken"]), (e: unknown) => e instanceof RefusedError && (e.answer.failing as unknown[]).length === 1)
  await land.build({ unit: "web" })
  assert.equal(readFileSync(log, "utf8").trim(), "build web --json")
  assert.equal((await land.cancel("j1")).cancelled, true)
  assert.equal(readFileSync(log, "utf8").trim(), "cancel j1 --json")
})

test("shell puts --json before the command, and the command's exit is an answer", async () => {
  assert.equal((await land.shell.list()).held[0].job, 12)
  assert.deepEqual(await land.shell.run(12, "false"), { exit: 1, output: "no\n" })
  assert.equal(readFileSync(log, "utf8").trim(), "shell 12 --json -- false")
  await land.shell.end(12)
  assert.equal(readFileSync(log, "utf8").trim(), "shell 12 --end --json")
})

test("runners", async () => {
  assert.equal((await land.runners.list()).runners.length, 1)
  await land.runners.add({ host: "box", label: "gpu" })
  assert.equal(readFileSync(log, "utf8").trim(), "runner add box --label gpu --json")
  await land.runners.rm("box")
  assert.equal(readFileSync(log, "utf8").trim(), "runner rm box --json")
})

test("status, repos, github and verify", async () => {
  assert.equal((await land.status()).owner, "me")
  await land.repos.rm("me/shop")
  assert.equal(readFileSync(log, "utf8").trim(), "repo rm me/shop --yes --json")
  assert.equal((await land.github(true)).check, true)
  assert.equal(readFileSync(log, "utf8").trim(), "github on --json")
  assert.equal((await land.verify("HEAD", "keys.json", { protected: "main" })).ok, true)
  assert.equal(readFileSync(log, "utf8").trim(), "verify HEAD --pubkey keys.json --protected main --json")
})

test("a secret's value goes on stdin, not in the arguments", async () => {
  await land.secrets.set("STRIPE_KEY", "sk_test_1")
  assert.equal(readFileSync(log, "utf8").trim(), "secret set STRIPE_KEY --json")
  assert.equal(readFileSync(`${log}.stdin`, "utf8"), "sk_test_1")
  await land.secrets.setFrom("AWS_TOKEN", "oidc:sts.amazonaws.com")
  assert.equal(readFileSync(log, "utf8").trim(), "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json")
})
