// A made-up online database for checking the notifier (windows/notifier) on
// this computer: public.agent_news and the live connection, without any
// rules (those have their own test: tool/notify_agent_sql_test.mjs).
//   node tool/notifier/server.mjs 8787
// POST /set {…}: changes what it answers; {"ring": n} rings n times.
// GET /seen: what it was asked.
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';

const state = { ok: true, down: false, live: true, notes: [], next_todo: null, todo: null };
let asked = [];
let tries = 0;
const bells = new Set();

const frame = (text) => {
  const data = Buffer.from(text);
  const head = data.length < 126
    ? Buffer.from([0x81, data.length])
    : Buffer.from([0x81, 126, data.length >> 8, data.length & 255]);
  return Buffer.concat([head, data]);
};
const ring = (id) => {
  const text = JSON.stringify({
    topic: 'realtime:sahub-notifier', event: 'postgres_changes', ref: null,
    payload: { ids: [1], data: { type: 'UPDATE', table: 'inbox_ping', record: { id, n: 1 } } },
  });
  for (const s of bells) s.write(frame(text));
};

const server = createServer((req, res) => {
  let body = '';
  req.on('data', (d) => (body += d));
  req.on('end', () => {
    const say = (o) => {
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify(o));
    };
    if (req.url === '/set') {
      const { ring: times = 0, typing = 0, clear, ...rest } = JSON.parse(body);
      Object.assign(state, rest);
      if (clear) { asked = []; tries = 0; }
      if (state.down || !state.live) for (const s of bells) s.destroy();
      for (let i = 0; i < times; i++) ring(1);
      for (let i = 0; i < typing; i++) ring(2);
      return say({ bells: bells.size });
    }
    if (req.url === '/seen') return say({ asked, tries, bells: bells.size });
    tries++;
    if (state.down) return req.socket.destroy();
    if (req.url !== '/rest/v1/rpc/agent_news') { res.statusCode = 404; return say({}); }
    const q = JSON.parse(body);
    asked.push({ ...q, apikey: req.headers.apikey });
    if (!state.ok) return say({ ok: false });
    const fresh = q.p_after == null ? [] : state.notes.filter((n) => n.id > q.p_after);
    const all = fresh.map((n) => ({
      tag: `n${n.id}`, title: n.title, body: n.body ?? '', link: n.link ?? `sahub://notification/${n.id}`,
    }));
    say({
      ok: true,
      latest: Math.max(0, ...state.notes.map((n) => n.id)),
      todos_at: new Date().toISOString(),
      show: [...(all.length > 3
        ? [{ tag: 'many', title: `${all.length} new notifications`, body: '', link: 'sahub://notifications' }]
        : all), ...(state.todo ? [{ tag: 't7', title: 'To-do: it’s time', body: state.todo, link: 'sahub://page/todo' }] : [])],
      next_todo: state.next_todo,
    });
  });
});
server.on('upgrade', (req, socket) => {
  tries++;
  socket.on('error', () => {});
  if (state.down || !state.live) return socket.destroy();
  const accept = createHash('sha1')
    .update(`${req.headers['sec-websocket-key']}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`)
    .digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n'
    + `Connection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`);
  socket.on('close', () => bells.delete(socket));
  let held = Buffer.alloc(0);
  socket.on('data', (d) => {
    held = Buffer.concat([held, d]);
    for (;;) {
      if (held.length < 2) return;
      let n = held[1] & 127, at = 2;
      if (n === 126) { if (held.length < 4) return; n = held.readUInt16BE(2); at = 4; }
      if (held.length < at + 4 + n) return;
      const mask = held.subarray(at, at + 4);
      const text = Buffer.from(held.subarray(at + 4, at + 4 + n)).map((b, i) => b ^ mask[i % 4]);
      const kind = held[0] & 15;
      held = held.subarray(at + 4 + n);
      if (kind === 8) return socket.destroy();
      if (kind !== 1) continue;
      const said = JSON.parse(text.toString());
      if (said.event === 'phx_join') bells.add(socket);
      socket.write(frame(JSON.stringify({
        topic: said.topic, event: 'phx_reply', ref: said.ref,
        payload: { status: 'ok', response: {} },
      })));
    }
  });
});
server.listen(Number(process.argv[2] ?? 8787), '127.0.0.1');
