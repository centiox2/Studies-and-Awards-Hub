// link-preview: reads the page a message in a task or the Inbox links to, so its
// title and picture show under the message. The app never visits the site.
// Each request carries the person's own sign-in token; the database checks
// it and names the address: only one really sent, to someone who may see it.
import { AsyncLocalStorage } from "node:async_hooks";
import { preview } from "./preview.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-sahub-device, x-sahub-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const passOn = new Set(["not_signed_in", "not_allowed", "unknown_comment", "not_a_comment"]);

class Refusal extends Error {}

// Which device asks: a sign-in works only on its own (docs/safer-sign-in.md).
// The database checks it; "none" for an app that doesn't say.
const device = new AsyncLocalStorage<string>();
const deviceOf = (req: Request) => req.headers.get("x-sahub-device") || "none";

async function rpc(name: string, params: Record<string, unknown>) {
  const reply = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
      ...(device.getStore() ? { "x-sahub-device": device.getStore()! } : {}),
    },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(20000),
  });
  const text = await reply.text();
  if (!reply.ok) {
    let code = "";
    try {
      code = JSON.parse(text)?.message;
    } catch { /* not JSON */ }
    if (passOn.has(code)) throw new Refusal(code);
    throw new Error(`${name} ${reply.status}`);
  }
  return text ? JSON.parse(text) : null;
}

Deno.serve((req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "bad_request" }, 405);
  return device.run(deviceOf(req), () => answer(req));
});

async function answer(req: Request): Promise<Response> {
  try {
    const body = await req.json().catch(() => null);
    if (typeof body?.token !== "string" ||
      !(Number.isSafeInteger(body?.comment) || Number.isSafeInteger(body?.message))) {
      return json({ error: "bad_request" }, 400);
    }
    // In the Inbox it's kept with the message itself.
    const inbox = Number.isSafeInteger(body.message);
    const link = await rpc(inbox ? "inbox_page_ask" : "link_preview_ask", {
      p_token: body.token,
      ...(inbox ? { p_message: body.message } : { p_comment: body.comment }),
    });
    // Read already (or none there).
    if (!link) return json({ read: false });
    const found = await preview(link);
    await rpc(inbox ? "inbox_page_save" : "link_preview_save", {
      ...(inbox ? { p_message: body.message } : {}),
      p_url: link,
      p_title: found.title,
      p_about: found.about,
      p_image: found.image,
      p_mime: found.mime,
    });
    return json({ read: found.title !== "" });
  } catch (e) {
    if (e instanceof Refusal) return json({ error: e.message }, 403);
    console.error("link-preview", e instanceof Error ? e.message : e);
    return json({ error: "preview_failed" }, 500);
  }
}
