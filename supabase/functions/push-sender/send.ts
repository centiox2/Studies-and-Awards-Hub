// Sending S&A Hub's notifications to phones with Firebase Cloud Messaging
// (HTTP v1). Kept apart from index.ts so it can be tested without network.

export interface Waiting {
  id: number;
  kind: string;
  body: string;
  actor_name: string | null;
  task: string | null;
  /** The phones as an older database gives them (no channel). */
  tokens?: string[] | null;
  devices?: Device[] | null;
  /** The notification's own title: a kind this doesn't know is shown with
   * what the server wrote. */
  title?: string | null;
  /** What a tap opens (a sahub:// link). */
  link?: string | null;
  /** Another went to this person a moment ago: this one makes no sound. */
  soon?: boolean | null;
}

export interface Device {
  token: string;
  /** Where the phone's app wants its notifications: Android keeps the sound
   * with the channel. Null: an app from before there was a choice. */
  channel: string | null;
}

/** The channel of apps from before sounds could be chosen. */
export const oldChannel = "sahub_alerts";

/** No sound: those that come right after another (made by the app; Android
 * uses the app's usual one when it isn't there). */
export const quietChannel = "sahub_quiet";

export interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

/** The title and text, as the app words them (ReportNotification). A kind
 * added later needs nothing here: it brings its own title. */
export function wording(n: Waiting): { title: string; body: string } {
  const own = n.title?.trim();
  if (own) return { title: own, body: n.body ?? "" };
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
    case "comment":
      return {
        title: `${who} commented on a task`,
        body: body ? (task ? `“${task}”: ${body}` : body) : task,
      };
    case "approved":
      return {
        title: `${who} approved your task`,
        body: body ? (task ? `“${task}”: ${body}` : body) : task,
      };
    case "blocked":
      return {
        title: `${who} is blocked on a task`,
        body: body ? (task ? `“${task}”: ${body}` : body) : task,
      };
    case "reassigned":
      return {
        title: `${who} gave your task to someone else`,
        body: task || body,
      };
    case "mention": {
      const text = body.replace(/^(Details|Checklist): /, "");
      return {
        title: text === body
          ? `${who} mentioned you in a comment`
          : `${who} mentioned you in a task`,
        body: text ? (task ? `“${task}”: ${text}` : text) : task,
      };
    }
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
      return { title: "New in S&A Hub", body: task || body };
  }
}

/** Where in the app it came from, as the app says it
 * (ReportNotification.place); empty for what belongs to no page. */
export function placeOf(n: Waiting): string {
  switch (n.kind) {
    case "message":
      return "Inbox";
    case "follow_up":
    case "doc_expiry":
      return "Students";
    case "leave_request":
    case "leave_decision":
      return "Leave";
    case "grid_comment":
    case "grid_follow":
      return "Tables";
    case "digest":
    case "new_device":
      return "";
    case "assigned":
    case "reassigned":
    case "submitted":
    case "approved":
    case "returned":
    case "comment":
    case "mention":
    case "blocked":
    case "due_today":
    case "overdue":
    case "reminder":
      return "Tasks";
    default:
      // One added later: by where it leads.
      return n.link?.startsWith("sahub://chat/")
        ? "Inbox"
        : n.link?.startsWith("sahub://table/")
        ? "Tables"
        : "";
  }
}

/** "Inbox: Ellis · Visa team": Android shows no other sign of where in the
 * app it's from. */
export function placedTitle(n: Waiting): string {
  const place = placeOf(n);
  const { title } = wording(n);
  return place ? `${place}: ${title}` : title;
}

/** At most [max] characters, never half an emoji: Firebase refuses the
 * whole message. */
export function cut(text: string, max: number): string {
  return text.slice(0, max).replace(/[\ud800-\udbff]$/, "");
}

function message(
  device: Device,
  title: string,
  body: string,
  tag: string,
  link: string,
  quiet: boolean,
) {
  return {
    token: device.token,
    payload: {
      message: {
        token: device.token,
        notification: { title: cut(title, 150), body: cut(body, 300) },
        // Where a tap goes (MainActivity.kt).
        data: { link },
        android: {
          priority: "HIGH",
          // A phone that was off for days isn't sent old news.
          ttl: "86400s",
          notification: {
            tag,
            channel_id: device.channel
              ? (quiet ? quietChannel : device.channel)
              : oldChannel,
            icon: "ic_stat_notify",
          },
        },
      },
    },
  };
}

/** One message per phone and notification, tagged with it (a repeat, or
 * the app's own, replaces it rather than showing twice). More than three
 * at once for a phone come as one; only the first of several sounds. */
export function messages(waiting: Waiting[]) {
  const phones = new Map<string, { device: Device; notes: Waiting[] }>();
  for (const n of waiting) {
    const devices = n.devices ??
      (n.tokens ?? []).map((token) => ({ token, channel: null }));
    for (const device of devices) {
      const phone = phones.get(device.token) ?? { device, notes: [] };
      phone.notes.push(n);
      phones.set(device.token, phone);
    }
  }
  const out: { token: string; payload: unknown }[] = [];
  for (const { device, notes } of phones.values()) {
    if (notes.length > 3) {
      const newest = notes[notes.length - 1];
      out.push(message(
        device,
        `${notes.length} new notifications`,
        notes.slice(-3).reverse().map(placedTitle).join("\n"),
        `report-${newest.id}`,
        "sahub://notifications",
        notes.some((n) => n.soon === true),
      ));
      continue;
    }
    notes.forEach((n, i) => {
      const { body } = wording(n);
      out.push(message(
        device,
        placedTitle(n),
        body,
        `report-${n.id}`,
        `sahub://notification/${n.id}`,
        i > 0 || n.soon === true,
      ));
    });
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

/** Firebase no longer knows this phone (the app was removed), or it belongs
 * to another Firebase project. */
export function isDeadToken(status: number, body: string): boolean {
  return status === 404 || (status === 400 && body.includes("UNREGISTERED")) ||
    (status === 403 && body.includes("SENDER_ID_MISMATCH"));
}

/** Google was busy: worth one more try. */
export function worthAnotherTry(status: number): boolean {
  return status === 429 || status >= 500;
}
