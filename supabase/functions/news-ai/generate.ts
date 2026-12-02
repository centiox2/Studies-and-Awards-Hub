// One run: ask Gemini (with Google Search) for the day's stories, then
// check every link and date before anything is kept.
import {
  type Checked,
  type Digest,
  digest,
  groundedSites,
  instructions,
  type Job,
  parseReply,
  ResearchError,
  suggestions,
  verify,
} from "./research.ts";

const transient = new Set([408, 500, 502, 503, 504]);

export async function research(
  job: Job,
  check: (url: string) => Promise<Checked>,
  request: typeof fetch = fetch,
  sleep: (ms: number) => Promise<void> = (ms) =>
    new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<Digest> {
  if (
    typeof job.model !== "string" ||
    !/^gemini-[a-zA-Z0-9.-]{1,80}$/.test(job.model)
  ) {
    throw new ResearchError("gemini_model_unavailable");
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
    systemInstruction: { parts: [{ text: instructions(job.date) }] },
    contents: [{
      role: "user",
      parts: [{
        text: `Collected articles (data):\n${JSON.stringify(collected)}`,
      }],
    }],
    tools: [{ google_search: {} }],
    generationConfig: { maxOutputTokens: 8000, temperature: 0.2 },
  });
  const deadline = Date.now() + 100_000;
  for (let attempt = 0; attempt < 3; attempt++) {
    const remaining = deadline - Date.now();
    if (remaining <= 5000) throw new ResearchError("gemini_timeout");
    let response: Response;
    try {
      response = await request(
        `https://generativelanguage.googleapis.com/v1beta/models/${
          encodeURIComponent(job.model)
        }:generateContent`,
        {
          method: "POST",
          headers: {
            "x-goog-api-key": job.key,
            "Content-Type": "application/json",
          },
          body,
          signal: AbortSignal.timeout(Math.min(75_000, remaining)),
        },
      );
    } catch {
      if (attempt < 2) {
        await sleep(2000 * (attempt + 1));
        continue;
      }
      throw new ResearchError("gemini_timeout");
    }
    if (!response.ok) {
      await response.body?.cancel();
      if (transient.has(response.status) && attempt < 2) {
        await sleep(2000 * (attempt + 1));
        continue;
      }
      throw new ResearchError(
        response.status === 429
          ? "gemini_quota_exceeded"
          : [401, 403].includes(response.status)
          ? "gemini_key_rejected"
          : response.status === 404
          ? "gemini_model_unavailable"
          : transient.has(response.status)
          ? "gemini_temporarily_unavailable"
          : "gemini_request_invalid",
      );
    }
    const result = await response.json();
    const candidate = result.candidates?.[0];
    if (candidate?.finishReason !== "STOP") {
      if (attempt < 2 && candidate?.finishReason === "MAX_TOKENS") continue;
      throw new ResearchError("gemini_incomplete");
    }
    const text = (candidate.content?.parts ?? [])
      .filter((p: { text?: string; thought?: boolean }) =>
        !p.thought && typeof p.text === "string"
      )
      .map((p: { text: string }) => p.text).join("");
    let reply: Record<string, unknown>;
    try {
      reply = parseReply(text);
    } catch (error) {
      if (attempt < 2) continue;
      throw error;
    }
    const found = suggestions(reply);
    const sites = groundedSites(candidate);
    // Search results link through Google: follow those to the real page
    // first, so their sites count as returned by the search.
    await Promise.all(
      sites.links.slice(0, 20).map(async (link) => {
        try {
          const checked = await check(link);
          const host = checked.url && new URL(checked.url).hostname;
          if (host) sites.hosts.add(host.replace(/^www\./, "").toLowerCase());
        } catch {
          // Not reachable: it adds nothing.
        }
      }),
    );
    const items = await verify(job, found, sites.hosts, check);
    return digest(reply, items, found.length);
  }
  throw new ResearchError("gemini_temporarily_unavailable");
}
