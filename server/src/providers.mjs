import Anthropic from "@anthropic-ai/sdk";
import OpenAI from "openai";

/** Fehler, deren Text die App direkt anzeigen darf. */
export class ProviderError extends Error {
  constructor(message, status = 502) {
    super(message);
    this.status = status;
  }
}

export function createProviders(env) {
  const providers = {};

  if (env.ANTHROPIC_API_KEY) {
    const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
    const model = env.ANTHROPIC_MODEL || "claude-opus-5-5";
    const effort = env.ANTHROPIC_EFFORT || "medium";
    providers.anthropic = {
      label: "Claude",
      model,
      async complete({ system, prompt }) {
        let message;
        try {
          message = await client.beta.messages
            .stream({
              model,
              max_tokens: 64000,
              thinking: { type: "adaptive" },
              output_config: { effort },
              betas: ["server-side-fallback-2026-07-01"],
              fallbacks: "default",
              ...(system ? { system } : {}),
              messages: [{ role: "user", content: prompt }],
            })
            .finalMessage();
        } catch (error) {
          throw mapAnthropicError(error);
        }
        if (message.stop_reason === "refusal") {
          throw new ProviderError("Claude hat die Anfrage abgelehnt.");
        }
        if (message.stop_reason === "max_tokens") {
          throw new ProviderError("Die Antwort von Claude war zu lang und wurde abgeschnitten.");
        }
        const text = message.content
          .filter((block) => block.type === "text")
          .map((block) => block.text)
          .join("\n");
        return { text, model: message.model };
      },
    };
  }

  if (env.OPENAI_API_KEY) {
    const client = new OpenAI({ apiKey: env.OPENAI_API_KEY });
    const model = env.OPENAI_MODEL || "gpt-5";
    providers.openai = {
      label: "ChatGPT",
      model,
      async complete({ system, prompt }) {
        let completion;
        try {
          completion = await client.chat.completions.create({
            model,
            messages: [
              ...(system ? [{ role: "system", content: system }] : []),
              { role: "user", content: prompt },
            ],
          });
        } catch (error) {
          throw mapOpenAIError(error);
        }
        const choice = completion.choices?.[0];
        if (choice?.finish_reason === "length") {
          throw new ProviderError("Die Antwort von ChatGPT war zu lang und wurde abgeschnitten.");
        }
        return { text: choice?.message?.content ?? "", model: completion.model };
      },
    };
  }

  return providers;
}

function mapAnthropicError(error) {
  if (error instanceof Anthropic.AuthenticationError) return new ProviderError("Der Claude-API-Schlüssel auf dem Server ist ungültig.");
  if (error instanceof Anthropic.RateLimitError) return new ProviderError("Claude ist gerade ausgelastet (Limit erreicht). Bitte gleich nochmal versuchen.", 503);
  if (error instanceof Anthropic.BadRequestError) return new ProviderError(`Claude hat die Anfrage nicht angenommen: ${error.message}`);
  if (error instanceof Anthropic.APIConnectionError) return new ProviderError("Der Server erreicht Claude gerade nicht.", 503);
  if (error instanceof Anthropic.APIError) return new ProviderError(`Fehler bei Claude (${error.status ?? "?"}).`);
  return error;
}

function mapOpenAIError(error) {
  if (error instanceof OpenAI.AuthenticationError) return new ProviderError("Der OpenAI-API-Schlüssel auf dem Server ist ungültig.");
  if (error instanceof OpenAI.RateLimitError) return new ProviderError("ChatGPT ist gerade ausgelastet (Limit erreicht). Bitte gleich nochmal versuchen.", 503);
  if (error instanceof OpenAI.BadRequestError) return new ProviderError(`ChatGPT hat die Anfrage nicht angenommen: ${error.message}`);
  if (error instanceof OpenAI.APIConnectionError) return new ProviderError("Der Server erreicht ChatGPT gerade nicht.", 503);
  if (error instanceof OpenAI.APIError) return new ProviderError(`Fehler bei ChatGPT (${error.status ?? "?"}).`);
  return error;
}
