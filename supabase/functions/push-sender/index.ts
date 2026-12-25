// push-sender: woken by the database when a notification that pops up is
// added (private.push_wake). Takes what's waiting (push_claim) and sends it
// to the phones with Firebase Cloud Messaging. Needs the
// FIREBASE_SERVICE_ACCOUNT secret (the service account's JSON key, set in
// the Supabase dashboard); without it nothing is sent and phones keep their
// 15-minute check.
import {
  isDeadToken,
  messages,
  readServiceAccount,
  signedAssertion,
  type Waiting,
  worthAnotherTry,
} from "./send.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const hexToken = /^[0-9a-f]{64}$/;

async function rpc(name: string, params: Record<string, unknown>) {
  const reply = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(params),
  });
  if (!reply.ok) throw new Error(`${name}: ${reply.status}`);
  const text = await reply.text();
  return text ? JSON.parse(text) : null;
}

async function accessToken(assertion: string): Promise<string | null> {
  const reply = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!reply.ok) return null;
  const json = await reply.json();
  return typeof json.access_token === "string" ? json.access_token : null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });
  const job = req.headers.get("x-push-job-token") ?? "";
  if (!hexToken.test(job)) return new Response(null, { status: 401 });

  let waiting: Waiting[];
  try {
    // Checks the job token too (it's kept in the database's Vault).
    waiting = (await rpc("push_claim", { p_job_token: job })) ?? [];
  } catch {
    return new Response(null, { status: 401 });
  }

  const account = readServiceAccount(Deno.env.get("FIREBASE_SERVICE_ACCOUNT"));
  let token: string | null = null;
  try {
    if (account) token = await accessToken(await signedAssertion(account));
  } catch {
    // An unreadable key, or Google out of reach: reported as not ready.
  }
  if (!account || !token) {
    await rpc("push_report", { p_job_token: job, p_ready: false, p_dead: [] });
    return Response.json({ sent: 0, ready: false });
  }

  const post = (payload: unknown) =>
    fetch(
      `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(10000),
      },
    );

  const dead: string[] = [];
  let sent = 0;
  for (const m of messages(waiting)) {
    // It was taken from the list, so nothing sends it later: when Google is
    // busy or out of reach for a moment, once more.
    for (let attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await new Promise((done) => setTimeout(done, 1000));
      try {
        const reply = await post(m.payload);
        const body = await reply.text();
        if (reply.ok) sent++;
        else if (worthAnotherTry(reply.status)) continue;
        else if (isDeadToken(reply.status, body)) dead.push(m.token);
        break;
      } catch {
        // One phone's message didn't go: the others still do.
      }
    }
  }
  await rpc("push_report", { p_job_token: job, p_ready: true, p_dead: dead });
  return Response.json({ sent, ready: true });
});
