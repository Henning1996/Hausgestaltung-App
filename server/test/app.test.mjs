import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { createHandler } from "../src/app.mjs";
import { ProviderError } from "../src/providers.mjs";

async function withServer(options, fn) {
  const server = createServer(createHandler(options));
  await new Promise((r) => server.listen(0, r));
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    await fn(base);
  } finally {
    server.close();
  }
}

const calls = [];
const fake = (id) => ({
  label: id,
  model: `${id}-model`,
  async complete({ prompt }) {
    calls.push({ id, prompt });
    return { text: `antwort von ${id}`, model: `${id}-model` };
  },
});
const env = { APP_TOKEN: "geheim", TASK_FLOORPLAN_PROVIDER: "openai" };
const providers = { anthropic: fake("anthropic"), openai: fake("openai") };
const auth = { authorization: "Bearer geheim", "content-type": "application/json" };

test("health braucht keinen Schlüssel", async () => {
  await withServer({ env, providers }, async (base) => {
    assert.equal((await fetch(`${base}/health`)).status, 200);
  });
});

test("ohne oder mit falschem Schlüssel: 401", async () => {
  await withServer({ env, providers }, async (base) => {
    assert.equal((await fetch(`${base}/v1/config`)).status, 401);
    assert.equal((await fetch(`${base}/v1/config`, { headers: { authorization: "Bearer falsch" } })).status, 401);
  });
});

test("ohne APP_TOKEN ist alles gesperrt", async () => {
  await withServer({ env: {}, providers }, async (base) => {
    assert.equal((await fetch(`${base}/v1/config`, { headers: { authorization: "Bearer " } })).status, 401);
  });
});

test("Standard-KI kommt aus der Aufgaben-Einstellung", async () => {
  await withServer({ env, providers }, async (base) => {
    const res = await fetch(`${base}/v1/ai/complete`, { method: "POST", headers: auth, body: JSON.stringify({ task: "floorplan", prompt: "Hallo" }) });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { text: "antwort von openai", provider: "openai", model: "openai-model" });
  });
});

test("App kann die KI pro Anfrage wählen", async () => {
  await withServer({ env, providers }, async (base) => {
    const res = await fetch(`${base}/v1/ai/complete`, { method: "POST", headers: auth, body: JSON.stringify({ task: "floorplan", prompt: "Hallo", provider: "anthropic" }) });
    assert.equal((await res.json()).provider, "anthropic");
  });
});

test("KI ohne Schlüssel: verständliche Meldung", async () => {
  await withServer({ env, providers: { anthropic: fake("anthropic") } }, async (base) => {
    const res = await fetch(`${base}/v1/ai/complete`, { method: "POST", headers: auth, body: JSON.stringify({ task: "floorplan", prompt: "x", provider: "openai" }) });
    assert.equal(res.status, 503);
    assert.match((await res.json()).error, /openai/);
  });
});

test("unbekannte Aufgabe und leere Anfrage: 400", async () => {
  await withServer({ env, providers }, async (base) => {
    for (const body of [{ task: "nix", prompt: "x" }, { task: "floorplan", prompt: "  " }]) {
      const res = await fetch(`${base}/v1/ai/complete`, { method: "POST", headers: auth, body: JSON.stringify(body) });
      assert.equal(res.status, 400);
    }
  });
});

test("Fehler der KI kommen als lesbare Meldung zurück", async () => {
  const failing = { anthropic: { label: "x", model: "m", complete: async () => { throw new ProviderError("Kaputt", 503); } } };
  await withServer({ env: { APP_TOKEN: "geheim" }, providers: failing }, async (base) => {
    const res = await fetch(`${base}/v1/ai/complete`, { method: "POST", headers: auth, body: JSON.stringify({ task: "floorplan", prompt: "x" }) });
    assert.equal(res.status, 503);
    assert.equal((await res.json()).error, "Kaputt");
  });
});
