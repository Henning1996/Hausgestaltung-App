import { timingSafeEqual } from "node:crypto";
import { ProviderError } from "./providers.mjs";

/**
 * Aufgaben, die die App an die KI schicken kann. Pro Aufgabe ist einstellbar,
 * welche KI sie standardmäßig erledigt (Umgebungsvariable TASK_<NAME>_PROVIDER).
 */
export const TASKS = {
  floorplan: {
    system:
      "Du bist ein erfahrener Architekt für Einfamilienhäuser in Deutschland. " +
      "Halte dich exakt an das verlangte Antwortformat.",
  },
};

const MAX_BODY_BYTES = 25 * 1024 * 1024;

export function createHandler({ env, providers }) {
  const appToken = env.APP_TOKEN ?? "";

  function defaultProvider(task) {
    const configured = env[`TASK_${task.toUpperCase()}_PROVIDER`];
    if (configured && providers[configured]) return configured;
    return Object.keys(providers)[0];
  }

  function authorized(req) {
    const header = req.headers.authorization ?? "";
    const given = Buffer.from(header.replace(/^Bearer\s+/i, ""));
    const expected = Buffer.from(appToken);
    return appToken.length > 0 && given.length === expected.length && timingSafeEqual(given, expected);
  }

  return async function handle(req, res) {
    try {
      const url = new URL(req.url, "http://localhost");

      if (req.method === "GET" && url.pathname === "/health") {
        return send(res, 200, { ok: true });
      }

      if (!authorized(req)) return send(res, 401, { error: "Nicht berechtigt." });

      if (req.method === "GET" && url.pathname === "/v1/config") {
        return send(res, 200, {
          providers: Object.entries(providers).map(([id, p]) => ({ id, label: p.label, model: p.model })),
          tasks: Object.fromEntries(Object.keys(TASKS).map((task) => [task, { defaultProvider: defaultProvider(task) ?? null }])),
        });
      }

      if (req.method === "POST" && url.pathname === "/v1/ai/complete") {
        const body = await readJSON(req);
        const task = TASKS[body.task];
        if (!task) return send(res, 400, { error: `Unbekannte Aufgabe „${body.task}“.` });
        if (typeof body.prompt !== "string" || body.prompt.trim() === "") {
          return send(res, 400, { error: "Die Anfrage ist leer." });
        }
        const providerId = body.provider || defaultProvider(body.task);
        const provider = providers[providerId];
        if (!provider) {
          return send(res, 503, {
            error: providerId
              ? `Für „${providerId}“ ist auf dem Server kein API-Schlüssel hinterlegt.`
              : "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.",
          });
        }
        const started = Date.now();
        const result = await provider.complete({ system: task.system, prompt: body.prompt });
        console.log(`${body.task} via ${providerId} (${result.model}) in ${Date.now() - started} ms`);
        return send(res, 200, { text: result.text, provider: providerId, model: result.model });
      }

      return send(res, 404, { error: "Nicht gefunden." });
    } catch (error) {
      if (error instanceof ProviderError || error instanceof RequestError) {
        return send(res, error.status, { error: error.message });
      }
      console.error(error);
      return send(res, 500, { error: "Interner Serverfehler." });
    }
  };
}

class RequestError extends Error {
  constructor(message, status = 400) {
    super(message);
    this.status = status;
  }
}

async function readJSON(req) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) throw new RequestError("Die Anfrage ist zu groß.", 413);
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new RequestError("Die Anfrage ist kein gültiges JSON.");
  }
}

function send(res, status, payload) {
  res.writeHead(status, { "content-type": "application/json; charset=utf-8" });
  res.end(JSON.stringify(payload));
}
