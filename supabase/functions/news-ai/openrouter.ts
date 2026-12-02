// One run through OpenRouter (for example Perplexity's Sonar models, which
// search the web themselves and return the pages they used as citations).
// Every link and date is checked before anything is kept, as with Gemini.
import {
  type Checked,
  type Digest,
  digest,
  hostOf,
  instructions,
  type Job,
  parseReply,
  ResearchError,
  suggestions,
  verify,
} from "./research.ts";

export const openRouterModel =
  /^[a-z0-9][a-z0-9._-]{0,60}\/[A-Za-z0-9][A-Za-z0-9._:-]{0,100}$/;

const transient = new Set([408, 500, 502, 503, 504]);

/** OpenRouter's own words about an error, as plain text (no secrets). */
export function providerMessage(body: string): string | null {
  let message: unknown;
  try {
    message = JSON.parse(body)?.error?.message;
  } catch {
    return null;
  }
  if (typeof message !== "string") return null;
  return message.replace(/[^\w .,:;/()'"-]/g, "").trim().slice(0, 180) ||
    null;
}

/** Why OpenRouter refused, from the status and its message. */
export function errorCode(status: number, message: string | null): string {
  if (status === 401 || status === 403) return "openrouter_key_rejected";
  if (status === 402) return "openrouter_no_credits";
  if (status === 429) return "openrouter_rate_limited";
  if (status === 404) return "openrouter_model_unavailable";
  // A model OpenRouter lists but that can't chat (Perplexity's
  // "decisions" models, for example).
  if (
    status === 400 && message &&
    /cannot be used with the chat\/completions/i.test(message)
  ) {
    return "openrouter_model_not_chat";
  }
  if (
    status === 400 && message && /model/i.test(message) &&
    /(not a valid|not found|no endpoints|unavailable|does not exist)/i.test(
      message,
    )
  ) {
    return "openrouter_model_unavailable";
  }
  if (transient.has(status) || status >= 500) {
    return "openrouter_temporarily_unavailable";
  }
  return "openrouter_request_invalid";
}

/** The pages the model says it used (Perplexity's citations). */
export function citedLinks(result: unknown): string[] {
  const r = result as {
    citations?: unknown;
    choices?: {
      message?: {
        annotations?: { type?: string; url_citation?: { url?: unknown } }[];
      };
    }[];
  };
  const links = new Set<string>();
  if (Array.isArray(r?.citations)) {
    for (const c of r.citations) {
      if (typeof c === "string") links.add(c);
    }
  }
  const annotations = r?.choices?.[0]?.message?.annotations;
  if (Array.isArray(annotations)) {
    for (const a of annotations) {
      const url = a?.url_citation?.url;
      if (typeof url === "string") links.add(url);
    }
  }
  return [...links].filter((l) => /^https:\/\/[^\s/]+\.[^\s/]+/.test(l));
}

export async function researchOpenRouter(
  job: Job,
  check: (url: string) => Promise<Checked>,
  request: typeof fetch = fetch,
  sleep: (ms: number) => Promise<void> = (ms) =>
    new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<Digest> {
  if (typeof job.model !== "string" || !openRouterModel.test(job.model)) {
    throw new ResearchError("openrouter_model_unavailable");
  }
  const collected = job.articles.map((a) => ({
    article_id: a.id,
    title: a.title,
    summary: a.summary,
    source: a.source,
    country: a.country,
    published: a.published_at.slice(0, 10),
  }));
  const body = JSON.stringify({
    model: job.model,
    messages: [
      { role: "system", content: instructions(job.date, true) },
      {
        role: "user",
        content: `Collected articles (data):\n${JSON.stringify(collected)}`,
      },
    ],
    max_tokens: 8000,
    temperature: 0.2,
  });
  // The function may run about 150 s in all.
  const deadline = Date.now() + 135_000;
  for (let attempt = 0; attempt < 3; attempt++) {
    const remaining = deadline - Date.now();
    if (remaining <= 5000) throw new ResearchError("openrouter_timeout");
    let response: Response;
    try {
      response = await request(
        "https://openrouter.ai/api/v1/chat/completions",
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${job.key}`,
            "Content-Type": "application/json",
            "X-Title": "S&A Hub News AI",
          },
          body,
          signal: AbortSignal.timeout(Math.min(110_000, remaining)),
        },
      );
    } catch {
      if (attempt < 2 && deadline - Date.now() > 30_000) {
        await sleep(2000 * (attempt + 1));
        continue;
      }
      throw new ResearchError("openrouter_timeout");
    }
    if (!response.ok) {
      const message = providerMessage(
        await response.text().catch(() => ""),
      );
      const code = errorCode(response.status, message);
      // A busy free model or a per-minute limit: one short wait if there's
      // time.
      const retry = code === "openrouter_temporarily_unavailable" ||
        (code === "openrouter_rate_limited" && attempt === 0);
      if (retry && attempt < 2 && deadline - Date.now() > 45_000) {
        await sleep(code === "openrouter_rate_limited" ? 10_000 : 3000);
        continue;
      }
      throw new ResearchError(code, message);
    }
    let result: {
      error?: { code?: unknown; message?: unknown };
      choices?: {
        finish_reason?: string;
        message?: { content?: unknown };
      }[];
    };
    try {
      result = await response.json();
    } catch {
      throw new ResearchError("openrouter_incomplete");
    }
    // OpenRouter may report a provider's failure inside a 200 reply.
    if (result.error) {
      const status = typeof result.error.code === "number"
        ? result.error.code
        : 502;
      const message = providerMessage(JSON.stringify({ error: result.error }));
      const code = errorCode(status, message);
      if (
        code === "openrouter_temporarily_unavailable" && attempt < 2 &&
        deadline - Date.now() > 45_000
      ) {
        await sleep(3000);
        continue;
      }
      throw new ResearchError(code, message);
    }
    const choice = result.choices?.[0];
    const text = typeof choice?.message?.content === "string"
      ? choice.message.content
      : "";
    if (choice?.finish_reason === "length" && attempt < 2) continue;
    let reply: Record<string, unknown>;
    try {
      reply = parseReply(text);
    } catch (error) {
      if (attempt < 2) continue;
      throw error;
    }
    const cited = citedLinks(result);
    const hosts = new Set(
      cited.map((l) => hostOf(l)).filter((h): h is string => !!h),
    );
    // No citations: the model didn't search (or didn't say where from), so
    // only collected articles are kept.
    const searched = cited.length > 0;
    const found = suggestions(reply).filter((s) =>
      searched || s.article_id != null
    );
    const items = await verify(job, found, hosts, check);
    return digest(reply, items, found.length, searched);
  }
  throw new ResearchError("openrouter_temporarily_unavailable");
}
