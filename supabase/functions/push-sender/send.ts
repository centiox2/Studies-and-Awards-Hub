// Sending S&A Hub's notifications to phones with Firebase Cloud Messaging
// (HTTP v1). Kept apart from index.ts so it can be tested without network.

export interface Waiting {
  id: number;
  kind: string;
  body: string;
  actor_name: string | null;
  task: string | null;
  tokens: string[] | null;
}

export interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

/** The title and text, as the app words them (ReportNotification). */
export function wording(n: Waiting): { title: string; body: string } {
  const who = n.actor_name?.trim() || "Someone";
  const task = n.task?.trim() ?? "";
  const body = n.body ?? "";
  switch (n.kind) {
    case "assigned":
      return {
        title: body.startsWith("Updated: ")
          ? `${who} updated a task for you`
          : body.startsWith("Helping: ")
          ? `${who} asked you to help on a task`
          : `${who} assigned you a task`,
        body: task || body.replace(/^(Updated|Helping): /, ""),
      };
    case "submitted":
      return { title: `${who} sent a task for your review`, body: task || body };
    case "returned":
      return {
        title: `${who} returned your task`,
        body: body ? (task ? `“${task}”: ${body}` : body) : task,
      };
    case "mention":
      return {
        title: body.startsWith("Details: ")
          ? `${who} mentioned you in a task`
          : `${who} mentioned you in a comment`,
        body: task || body.replace(/^Details: /, ""),
      };
    case "overdue":
      // The server words it: "Not sent for review by 3 pm: <task>", or
      // "<name> hasn't sent it for review (due 3 pm): <task>".
      return {
        title: body.startsWith("Not sent")
          ? "Your task is past its due time"
          : "A task you gave is past its due time",
        body,
      };
    case "reminder":
      return { title: "Daily report reminder", body };
    case "digest":
      // "2 due today · 1 overdue · 3 unread"
      return { title: "Your morning summary", body };
    case "follow_up":
      // "Wanjiru Kamau, Brian Otieno and 3 more have had no dated note…"
      return { title: "Students to follow up", body };
    case "doc_expiry":
      // "Passport for Wanjiru Kamau expires in 14 days (3 Feb 2027)."
      return { title: "A client’s document expires soon", body };
    case "leave_request":
      // "Annual leave, 4 Jan – 8 Jan 2027 (5 working days): Family wedding",
      // or "Cancelled: Annual leave, 4 Jan – 8 Jan 2027."
      return {
        title: body.startsWith("Cancelled: ")
          ? `${who} cancelled their leave`
          : `${who} asked for leave`,
        body: body.replace(/^Cancelled: /, ""),
      };
    case "leave_decision":
      // "Approved: Annual leave, 4 Jan – 8 Jan 2027 – Enjoy"
      return {
        title: body.startsWith("Declined: ")
          ? `${who} declined your leave`
          : `${who} approved your leave`,
        body: body.replace(/^(Approved|Declined): /, ""),
      };
    // Tables: both bring a title that names the record; these are for one
    // without.
    case "grid_comment":
      return { title: `${who} commented on a record`, body };
    case "grid_follow":
      return { title: "A record you follow was changed", body };
    default:
      return { title: "New in Daily reports", body: task || body };
  }
}

/** One message per phone, tagged with the notification (a repeat
 * replaces it rather than showing twice). */
export function messages(waiting: Waiting[]) {
  const out: { token: string; payload: unknown }[] = [];
  for (const n of waiting) {
    const { title, body } = wording(n);
    for (const token of n.tokens ?? []) {
      out.push({
        token,
        payload: {
          message: {
            token,
            // Never half an emoji: Firebase refuses the whole message.
            notification: {
              title,
              body: body.slice(0, 300).replace(/[\ud800-\udbff]$/, ""),
            },
            android: {
              priority: "HIGH",
              notification: {
                tag: `report-${n.id}`,
                channel_id: "sahub_alerts",
                icon: "ic_stat_notify",
              },
            },
          },
        },
      });
    }
  }
  return out;
}

export function readServiceAccount(raw: string | undefined): ServiceAccount | null {
  if (!raw) return null;
  try {
    const json = JSON.parse(raw);
    if (
      typeof json.project_id === "string" &&
      typeof json.client_email === "string" &&
      typeof json.private_key === "string"
    ) {
      return json;
    }
  } catch {
    // Not JSON: treated as missing.
  }
  return null;
}

function base64url(bytes: Uint8Array | string): string {
  const data = typeof bytes === "string"
    ? new TextEncoder().encode(bytes)
    : bytes;
  let text = "";
  for (const b of data) text += String.fromCharCode(b);
  return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** A signed request for an access token (RS256, an hour). */
export async function signedAssertion(
  account: ServiceAccount,
  now = Math.floor(Date.now() / 1000),
): Promise<string> {
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = account.private_key
    .replace(/-----[^-]+-----/g, "")
    .replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      key,
      new TextEncoder().encode(`${header}.${claims}`),
    ),
  );
  return `${header}.${claims}.${base64url(signature)}`;
}

/** Firebase no longer knows this phone (the app was removed). */
export function isDeadToken(status: number, body: string): boolean {
  return status === 404 || (status === 400 && body.includes("UNREGISTERED"));
}
