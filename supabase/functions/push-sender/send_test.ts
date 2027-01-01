function assert(ok: boolean) {
  if (!ok) throw new Error("Assertion failed");
}
function assertEquals(actual: unknown, expected: unknown) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`Expected ${e}, got ${a}`);
}
import {
  isDeadToken,
  messages,
  readServiceAccount,
  signedAssertion,
  wording,
  worthAnotherTry,
} from "./send.ts";

const note = (kind: string, extra: Record<string, unknown> = {}) => ({
  id: 7,
  kind,
  body: "",
  actor_name: "Grace",
  task: "Visa file",
  tokens: ["phone-a", "phone-b"],
  ...extra,
});

Deno.test("a comment on a record, and a record that is followed", () => {
  assertEquals(
    wording(note("grid_comment", { body: "Who has the letter?", task: null })),
    { title: "Grace commented on a record", body: "Who has the letter?" },
  );
  assertEquals(
    wording(note("grid_follow", {
      body: "Grace changed Status and Notes.",
      task: null,
    })),
    {
      title: "A record you follow was changed",
      body: "Grace changed Status and Notes.",
    },
  );
});

Deno.test("a long text is never cut in the middle of an emoji", () => {
  const [m] = messages([note("digest", { body: "a".repeat(299) + "\u{1F600}!" })]);
  const sent = JSON.stringify(m.payload);
  assert(sent.includes("a".repeat(299)));
  assert(!sent.includes("\\ud83d"));
});

Deno.test("worded as in the app", () => {
  assertEquals(wording(note("assigned")), {
    title: "Grace assigned you a task",
    body: "Visa file",
  });
  assertEquals(
    wording(note("assigned", { body: "Updated: due Friday" })).title,
    "Grace updated a task for you",
  );
  assertEquals(
    wording(note("assigned", { body: "Helping: Visa file", task: null })),
    { title: "Grace asked you to help on a task", body: "Visa file" },
  );
  assertEquals(
    wording(note("submitted")).title,
    "Grace sent a task for your review",
  );
  assertEquals(wording(note("returned", { body: "Add the receipt" })), {
    title: "Grace returned your task",
    body: "“Visa file”: Add the receipt",
  });
  assertEquals(wording(note("comment", { body: "The letter came" })), {
    title: "Grace commented on a task",
    body: "“Visa file”: The letter came",
  });
  assertEquals(
    wording(note("blocked", { body: "No reply", task: null })),
    { title: "Grace is blocked on a task", body: "No reply" },
  );
  assertEquals(wording(note("approved")), {
    title: "Grace approved your task",
    body: "Visa file",
  });
  assertEquals(wording(note("reassigned")), {
    title: "Grace gave your task to someone else",
    body: "Visa file",
  });
  assertEquals(
    wording(note("mention", { actor_name: null })).title,
    "Someone mentioned you in a comment",
  );
  assertEquals(wording(note("mention", { body: "Details: @mary check it" })), {
    title: "Grace mentioned you in a task",
    body: "“Visa file”: @mary check it",
  });
  assertEquals(
    wording(note("mention", { body: "Checklist: @mary ring them" })).title,
    "Grace mentioned you in a task",
  );
  assertEquals(
    wording(note("overdue", {
      actor_name: null,
      body: "Not sent for review by 3 pm: Visa file",
    })),
    {
      title: "Your task is past its due time",
      body: "Not sent for review by 3 pm: Visa file",
    },
  );
  assertEquals(
    wording(note("overdue", {
      actor_name: null,
      body: "Sam hasn't sent it for review (due 5 pm): Visa file",
    })).title,
    "A task you gave is past its due time",
  );
  assertEquals(
    wording(note("reminder", {
      body: "Jensen reminded you to send today's report.",
    })),
    {
      title: "Daily report reminder",
      body: "Jensen reminded you to send today's report.",
    },
  );
});

Deno.test("students to follow up", () => {
  assertEquals(
    wording(note("follow_up", {
      body: "Ann Njeri has had no dated note for over 30 days.",
      task: null,
      actor_name: null,
    })),
    {
      title: "Students to follow up",
      body: "Ann Njeri has had no dated note for over 30 days.",
    },
  );
});

Deno.test("the morning summary", () => {
  assertEquals(
    wording(note("digest", {
      body: "2 due today · 1 overdue · 3 unread",
      task: null,
      actor_name: null,
    })),
    { title: "Your morning summary", body: "2 due today · 1 overdue · 3 unread" },
  );
});

Deno.test("one message per phone, tagged and in the app's channel", () => {
  const out = messages([note("assigned")]);
  assertEquals(out.map((m) => m.token), ["phone-a", "phone-b"]);
  const payload = out[0].payload as {
    message: { android: { notification: Record<string, string> } };
  };
  assertEquals(payload.message.android.notification.tag, "report-7");
  assertEquals(payload.message.android.notification.channel_id, "sahub_alerts");
  assertEquals(messages([note("assigned", { tokens: null })]), []);
});

Deno.test("the service account: missing or unreadable is none", () => {
  assertEquals(readServiceAccount(undefined), null);
  assertEquals(readServiceAccount("not json"), null);
  assertEquals(readServiceAccount('{"project_id":"p"}'), null);
});

Deno.test("a signed request Google can check", async () => {
  const pair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  let text = "";
  for (const b of der) text += String.fromCharCode(b);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(text)}\n-----END PRIVATE KEY-----\n`;
  const jwt = await signedAssertion(
    { project_id: "p", client_email: "sender@p.iam", private_key: pem },
    1000,
  );
  const [h, c, s] = jwt.split(".");
  const decode = (part: string) =>
    Uint8Array.from(
      atob(part.replace(/-/g, "+").replace(/_/g, "/")),
      (ch) => ch.charCodeAt(0),
    );
  const claims = JSON.parse(new TextDecoder().decode(decode(c)));
  assertEquals(claims.iss, "sender@p.iam");
  assertEquals(claims.exp, 4600);
  assert(
    await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      pair.publicKey,
      decode(s),
      new TextEncoder().encode(`${h}.${c}`),
    ),
  );
});

Deno.test("a phone Firebase no longer knows", () => {
  assert(isDeadToken(404, ""));
  assert(isDeadToken(400, '{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}'));
  assert(!isDeadToken(500, ""));
});

type Sent = {
  message: {
    notification: { title: string; body: string };
    data: { link: string };
    android: { notification: { channel_id: string; tag: string } };
  };
};
const sent = (waiting: Parameters<typeof messages>[0]) =>
  messages(waiting).map((m) => ({
    token: m.token,
    ...(m.payload as Sent).message,
  }));

Deno.test("a kind this doesn't know shows what the server wrote", () => {
  assertEquals(
    wording(note("something_new", {
      title: "Ellis commented on Jem",
      body: "Have a look",
    })),
    { title: "Ellis commented on Jem", body: "Have a look" },
  );
  assertEquals(
    wording(note("something_new", { body: "Have a look", task: null })),
    { title: "New in S&A Hub", body: "Have a look" },
  );
});

Deno.test("each phone's own channel, and where a tap goes", () => {
  const devices = [
    { token: "phone-a", channel: "sahub_alerts_v2_bell" },
    { token: "phone-b", channel: null },
  ];
  const out = sent([note("assigned", { devices })]);
  assertEquals(out.map((m) => m.android.notification.channel_id), [
    "sahub_alerts_v2_bell",
    "sahub_alerts",
  ]);
  assertEquals(out[0].data.link, "sahub://notification/7");
});

Deno.test("each says which part of the app it's from", () => {
  const title = (kind: string, extra = {}) =>
    sent([note(kind, { tokens: ["phone-a"], ...extra })])[0].notification.title;
  assertEquals(
    title("message", { title: "Ellis · Visa team", link: "sahub://chat/3/8" }),
    "Inbox: Ellis · Visa team",
  );
  assertEquals(title("assigned"), "Tasks: Grace assigned you a task");
  assertEquals(title("grid_comment"), "Tables: Grace commented on a record");
  assertEquals(title("follow_up"), "Students: Students to follow up");
  assertEquals(title("leave_request"), "Leave: Grace asked for leave");
  // About the person, not a page.
  assertEquals(title("digest"), "Your morning summary");
  // Newer than this: by where it leads.
  assertEquals(
    title("grid_later", { title: "New", link: "sahub://table/4" }),
    "Tables: New",
  );
});

Deno.test("a burst sounds once, and more than three come as one", () => {
  const devices = [{ token: "phone-a", channel: "sahub_alerts_v2_bell" }];
  const of = (n: number, extra = {}) =>
    Array.from({ length: n }, (_, i) => ({
      ...note("assigned", { devices, ...extra }),
      id: i + 1,
    }));
  assertEquals(
    sent(of(3)).map((m) => m.android.notification.channel_id),
    ["sahub_alerts_v2_bell", "sahub_quiet", "sahub_quiet"],
  );
  assertEquals(
    sent(of(1, { soon: true }))[0].android.notification.channel_id,
    "sahub_quiet",
  );
  const [one, ...none] = sent(of(5));
  assertEquals(none, []);
  assertEquals(one.notification.title, "5 new notifications");
  assertEquals(
    one.notification.body,
    Array(3).fill("Tasks: Grace assigned you a task").join("\n"),
  );
  assertEquals(one.data.link, "sahub://notifications");
  assertEquals(one.android.notification.tag, "report-5");
});

Deno.test("Google busy: once more; a phone of another project: dead", () => {
  assert(worthAnotherTry(503));
  assert(worthAnotherTry(429));
  assert(!worthAnotherTry(404));
  assert(isDeadToken(403, "SENDER_ID_MISMATCH"));
  assert(!isDeadToken(403, "denied"));
});
