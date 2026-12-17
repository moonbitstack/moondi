// Smoke tests for the compiled browser engine used by docs/demo.html and docs/index.html.
// Usage: node scripts/check_demo.mjs [path-to-browser.js]
import { pathToFileURL } from "node:url";
import path from "node:path";
import assert from "node:assert/strict";

const target = path.resolve(process.argv[2] || "docs/engine/moondi.js");
const engine = await import(pathToFileURL(target).href);

assert.equal(typeof engine.run_bench, "function", "run_bench export");
assert.equal(typeof engine.bench_spec, "function", "bench_spec export");

const spec = JSON.parse(engine.bench_spec());
assert.equal(spec.nodes.length, 8, "spec node count");
assert.deepEqual(spec.modules, ["Infra", "Auth", "Biz"]);

async function bench(mask, fail, fake) {
  return JSON.parse(await engine.run_bench(mask, fail, fake));
}

const happy = await bench(7, false, false);
assert.equal(happy.check_ok, true);
assert.equal(happy.run_ok, true);
assert.equal(happy.error, null);
assert.equal(happy.cyclic, false);
assert.deepEqual([...happy.topo].sort(), ["api", "auth", "config", "db", "nonce", "remote", "repo"].sort());
assert.ok(happy.events.includes("build:remote"));
assert.equal(happy.events.filter((e) => e === "build:remote").length, 1, "singleflight builds remote once");
assert.ok(happy.values.api.includes("pg://region=eu-west"));
assert.deepEqual(happy.values.nonce, ["1", "2"]);
assert.equal(happy.values.remote.length, 3);
assert.ok(happy.events.indexOf("teardown:nonce#2(ok)") < happy.events.indexOf("teardown:nonce#1(ok)"));
assert.ok(happy.events.indexOf("teardown:api(ok)") < happy.events.indexOf("teardown:repo(ok)"));
assert.ok(happy.events.indexOf("teardown:repo(ok)") < happy.events.indexOf("teardown:db(ok)"));
assert.equal(happy.graph.nodes.length, 7);
assert.ok(happy.dot.includes('"api" -> "repo"'));

const cycle = await bench(15, false, false);
assert.equal(cycle.check_ok, false);
assert.equal(cycle.error.kind, "CircularDependency");
assert.ok(cycle.error.chain.includes("repo") && cycle.error.chain.includes("api"));
assert.ok(cycle.error.loc.includes("src/examples/browser/main.mbt"));
assert.ok(cycle.cyclic, "cycle marks the order incomplete");

const captive = await bench(23, false, false);
assert.equal(captive.check_ok, false);
assert.equal(captive.error.kind, "CaptiveDependency");
assert.equal(captive.error.holder, "guard");
assert.equal(captive.error.captive, "repo");
assert.equal(captive.error.holder_life, "Singleton");
assert.equal(captive.error.captive_life, "Scoped");
assert.ok(captive.error.loc.includes("src/examples/browser/main.mbt"));

const missing = await bench(6, false, false);
assert.equal(missing.check_ok, false);
assert.equal(missing.error.kind, "MissingBinding");
assert.ok(missing.error.key.length > 0);

const rollback = await bench(7, true, false);
assert.equal(rollback.check_ok, true);
assert.equal(rollback.run_ok, false);
assert.equal(rollback.error.kind, "Rollback");
assert.ok(rollback.events.includes("teardown:remote(err)"));
assert.ok(rollback.events.includes("teardown:api(err)"));
assert.ok(rollback.events.includes("stop:flush-pool(err)"));
assert.ok(rollback.events.includes("teardown:db(err)"));
assert.ok(!rollback.events.some((e) => e.endsWith("(ok)")));

const fake = await bench(7, false, true);
assert.equal(fake.run_ok, true);
assert.ok(fake.values.api.includes("sqlite://:memory:"));
assert.ok(!fake.events.includes("build:db"), "override skips the production db provider");
assert.ok(fake.events.includes("build:config"));

const empty = await bench(0, false, false);
assert.equal(empty.check_ok, true);
assert.equal(empty.run_ok, false);
assert.equal(empty.error.kind, "MissingBinding");
assert.equal(empty.error.key, "api");

console.log("check_demo: 7 benches passed (happy, cycle, captive, missing, rollback, fake, empty)");
