import { createServer } from "node:http";
import { createHandler } from "./app.mjs";
import { createProviders } from "./providers.mjs";

const env = process.env;
if (!env.APP_TOKEN) {
  console.error("APP_TOKEN fehlt – der Server startet nicht ohne App-Schlüssel.");
  process.exit(1);
}

const providers = createProviders(env);
const server = createServer(createHandler({ env, providers }));
// KI-Antworten mit Nachdenken können mehrere Minuten dauern.
server.requestTimeout = 15 * 60 * 1000;
server.headersTimeout = 60 * 1000;

const port = Number(env.PORT || 8080);
server.listen(port, () => {
  const names = Object.keys(providers);
  console.log(`HausPlaner-Server auf Port ${port}, KI: ${names.length ? names.join(", ") : "keine (API-Schlüssel fehlen)"}`);
});
