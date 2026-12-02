// One run: ask Gemini (with Google Search), or OpenRouter when that is the
// chosen provider, for the day's stories, then check every link and date
// before anything is kept.
import { researchOpenRouter } from "./openrouter.ts";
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

/**
 * Why Gemini said 429, from Google's error details: no quota at all on
 * this key's plan (a new free key often has none for some models or for
 * Google Search), a per-minute limit, or a daily one. `detail` names the
 * quota (no key, prompt or reply text).
 */
export function quotaReason(body: string): {
  code: string;
  retryMs: number;
  detail: string | null;
} {
  let error: {
    message?: string;
    details?: {
      "@type"?: string;
      violations?: {
        quotaId?: string;
        quotaMetric?: string;
        quotaValue?: string;
        quotaDimensions?: { model?: string };
      }[];
      retryDelay?: string;
    }[];
  } = {};
  try {
    error = JSON.parse(body)?.error ?? {};
  } catch {
    // No details: a plain quota error.
  }
  const details = Array.isArray(error.details) ? error.details : [];
  const violations = details.flatMap((d) =>
    Array.isArray(d.violations) ? d.violations : []
  );
  const delay = details.find((d) => typeof d.retryDelay === "string")
    ?.retryDelay;
  const seconds = delay ? Number.parseFloat(delay) : NaN;
  const retryMs = Number.isFinite(seconds) ? Math.ceil(seconds * 1000) : 30_000;
  const first = violations[0];
  // Google's own words when it names no quota (they carry no secrets;
  // anything that isn't plain text is dropped).
  const said = typeof error.message === "string"
    ? error.message.replace(/[^\w .,:;/()'"-]/g, "").trim().slice(0, 180)
    : "";
  const detail = first
    ? [first.quotaId ?? first.quotaMetric, first.quotaDimensions?.model]
      .filter((x) => typeof x === "string" && /^[\w./:-]{1,120}$/.test(x))
      .join(" · ").slice(0, 200) || null
    : said || null;
  const none = violations.some((v) => v.quotaValue === "0") ||
    /\blimit:\s*0\b/.test(error.message ?? "");
  if (none) return { code: "gemini_no_quota", retryMs, detail };
  if (violations.some((v) => /PerMinute/i.test(v.quotaId ?? ""))) {
    return { code: "gemini_rate_limited", retryMs, detail };
  }
  return { code: "gemini_quota_exceeded", retryMs, detail };
}

const refusedPlan = new Set(["gemini_quota_exceeded", "gemini_no_quota"]);

/**
 * The day's brief. When Google refuses the search request on the key's
 * plan (a free plan may include no Google Search), the collected articles
 * are sorted without search instead, and the brief says so.
 */
export async function research(
  job: Job,
  check: (url: string) => Promise<Checked>,
  request: typeof fetch = fetch,
  sleep: (ms: number) => Promise<void> = (ms) =>
    new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<Digest> {
  const brief = job.provider === "openrouter"
    ? await researchOpenRouter(job, check, request, sleep)
    : await researchGemini(job, check, request, sleep);
  // The brief keeps who wrote it: a later run on the same day may use
  // another provider before it replaces this brief.
  return {
    ...brief,
    provider: job.provider === "openrouter" ? "openrouter" : "gemini",
    model: job.model,
  };
}

async function researchGemini(
  job: Job,
  check: (url: string) => Promise<Checked>,
  request: typeof fetch,
  sleep: (ms: number) => Promise<void>,
): Promise<Digest> {
  // The function may run about 150 s in all.
  const started = Date.now();
  try {
    return await ask(job, check, true, request, sleep, 100_000);
  } catch (error) {
    if (
      !(error instanceof ResearchError) || !refusedPlan.has(error.code) ||
      job.articles.length === 0
    ) {
      throw error;
    }
    try {
      // Whatever time is left, in one long attempt: a brief from many
      // articles can take Gemini a while.
      return await ask(
        job,
        check,
        false,
        request,
        sleep,
        Math.max(10_000, 135_000 - (Date.now() - started)),
      );
    } catch (fallback) {
      // Refused without search too: the plan itself is the problem.
      if (
        !(fallback instanceof ResearchError) || refusedPlan.has(fallback.code)
      ) {
        throw error;
      }
      // Search was refused, and the brief without it failed for another
      // reason: say both.
      throw new ResearchError(
        fallback.code,
        `Google Search refused on this key's plan; without search: ${fallback.code}`,
      );
    }
  }
}

async function ask(
  job: Job,
  check: (url: string) => Promise<Checked>,
  search: boolean,
  request: typeof fetch,
  sleep: (ms: number) => Promise<void>,
  budgetMs: number,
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
    systemInstruction: { parts: [{ text: instructions(job.date, search) }] },
    contents: [{
      role: "user",
      parts: [{
        text: `Collected articles (data):\n${JSON.stringify(collected)}`,
      }],
    }],
    ...(search ? { tools: [{ google_search: {} }] } : {}),
    generationConfig: { maxOutputTokens: 8000, temperature: 0.2 },
  });
  const deadline = Date.now() + budgetMs;
  // Without search there's one long attempt rather than short retries.
  const perRequest = search ? 75_000 : budgetMs;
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
          signal: AbortSignal.timeout(Math.min(perRequest, remaining)),
        },
      );
    } catch {
      if (attempt < 2) {
        await sleep(2000 * (attempt + 1));
        continue;
      }
      throw new ResearchError("gemini_timeout");
    }
    if (response.status === 429) {
      const quota = quotaReason(await response.text().catch(() => ""));
      // A per-minute limit clears soon: wait once if there's time.
      if (
        quota.code === "gemini_rate_limited" && attempt < 2 &&
        quota.retryMs <= 40_000 &&
        Date.now() + quota.retryMs < deadline - 30_000
      ) {
        await sleep(quota.retryMs);
        continue;
      }
      throw new ResearchError(quota.code, quota.detail);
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
    // Without search only collected articles may be kept.
    const found = suggestions(reply).filter((s) =>
      search || s.article_id != null
    );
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
    return digest(reply, items, found.length, search);
  }
  throw new ResearchError("gemini_temporarily_unavailable");
}
