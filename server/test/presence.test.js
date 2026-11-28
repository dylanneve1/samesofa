'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const WebSocket = require('ws');
const { createServer } = require('../server');
const { PresenceRegistry, pairIdOf, signedText, decodeKey, MAX_RELAY_BYTES, RELAY_BURST } = require('../presence');

// An Ed25519 key pair with its raw public key in base64, as the app sends it.
function device() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  const raw = publicKey.export({ format: 'der', type: 'spki' }).subarray(-32);
  return { privateKey, pub: raw.toString('base64'), raw };
}

function sign(dev, pairId, nonce) {
  return crypto.sign(null, signedText(pairId, nonce), dev.privateKey).toString('base64');
}

function client(url) {
  const ws = new WebSocket(url);
  const queue = [];
  const waiters = [];
  ws.on('message', (d) => {
    const msg = JSON.parse(d.toString());
    const w = waiters.shift();
    if (w) w(msg); else queue.push(msg);
  });
  return {
    ws,
    open: () => new Promise((r) => ws.once('open', r)),
    send: (m) => ws.send(JSON.stringify(m)),
    next: () => new Promise((r) => { const m = queue.shift(); if (m) r(m); else waiters.push(r); }),
    // Nothing more arrives within `ms`.
    quiet: (ms = 150) => new Promise((r) => setTimeout(() => r(queue.length === 0), ms)),
    close: () => ws.close(),
  };
}

// Connects and goes online as `dev`, paired with `partner`.
async function online(url, dev, partner, session = 's-' + dev.pub.slice(0, 6)) {
  const c = client(url); await c.open();
  c.send({ type: 'presence-hello' });
  const challenge = await c.next();
  assert.equal(challenge.type, 'presence-challenge');
  const pairId = pairIdOf(dev.raw, partner.raw);
  c.send({ type: 'presence-online', key: dev.pub, partner: partner.pub, session, pairId, sig: sign(dev, pairId, challenge.nonce) });
  return { c, pairId, ok: await c.next() };
}

async function withServer(fn) {
  const server = createServer();
  const addr = await server.listen(0, '127.0.0.1');
  try { await fn(`ws://127.0.0.1:${addr.port}`, server); } finally { await server.close(); }
}

test('pair id: the same from both sides, opaque, and matches the app', () => {
  const a = device(), b = device();
  assert.equal(pairIdOf(a.raw, b.raw), pairIdOf(b.raw, a.raw));
  assert.match(pairIdOf(a.raw, b.raw), /^[0-9a-f]{64}$/);
  assert.notEqual(pairIdOf(a.raw, b.raw), pairIdOf(a.raw, device().raw));
  // The same vector is checked in the app's unit tests (PairingTests.swift).
  const k1 = Buffer.alloc(32, 1), k2 = Buffer.alloc(32, 2);
  assert.equal(pairIdOf(k2, k1), crypto.createHash('sha256').update('samesofa-pair-v1').update(k1).update(k2).digest('hex'));
  assert.equal(pairIdOf(k1, k2), '01ee7a20bd53135c26fab76e769ebc74d498d22cbd7db61d901bd3a4db86000e');
});

test('keys must be canonical base64 of 32 bytes', () => {
  const a = device();
  assert.ok(decodeKey(a.pub));
  assert.equal(decodeKey(a.pub.slice(0, -4)), null);
  assert.equal(decodeKey(Buffer.alloc(33).toString('base64')), null);
  assert.equal(decodeKey(42), null);
  assert.equal(decodeKey('x'.repeat(200)), null);
});

test('registry: two members per pair, a reconnect replaces, leaving tells the partner', () => {
  const reg = new PresenceRegistry({ maxPairs: 1 });
  const a1 = {}, a2 = {}, b = {};
  assert.deepEqual(reg.add('P', 'a', a1), { replaced: null, partner: null });
  assert.deepEqual(reg.add('P', 'b', b), { replaced: null, partner: a1 });
  assert.deepEqual(reg.add('P', 'a', a2), { replaced: a1, partner: b });
  assert.equal(reg.remove('P', 'a', a1), null); // the old connection no longer counts
  assert.equal(reg.remove('P', 'a', a2), b);
  assert.equal(reg.add('Q', 'x', {}).error, 'server-full');
  assert.equal(reg.remove('P', 'b', b), null);
  assert.equal(reg.size, 0);
});

test('end to end: online, partner online/offline, relay only to the partner', async () => {
  await withServer(async (url) => {
    const a = device(), b = device(), c = device();
    const A = await online(url, a, b, 'sa');
    assert.deepEqual(A.ok, { type: 'presence-ok', pairId: A.pairId, partner: null });
    const B = await online(url, b, a, 'sb');
    assert.deepEqual(B.ok, { type: 'presence-ok', pairId: A.pairId, partner: { session: 'sa' } });
    assert.deepEqual(await A.c.next(), { type: 'partner-online', session: 'sb' });

    // Someone else, paired with A's public key but without A's partner key: a pair of its own, alone.
    const C = await online(url, c, a, 'sc');
    assert.equal(C.ok.partner, null);
    assert.notEqual(C.pairId, A.pairId);
    assert.ok(await A.c.quiet());

    A.c.send({ type: 'presence-relay', data: { kind: 'room', code: 'ABCDEF' } });
    assert.deepEqual(await B.c.next(), { type: 'presence-relay', data: { kind: 'room', code: 'ABCDEF' } });
    assert.ok(await C.c.quiet());

    B.c.send({ type: 'presence-offline' });
    assert.deepEqual(await A.c.next(), { type: 'partner-offline' });
    A.c.send({ type: 'presence-relay', data: { kind: 'x' } });
    assert.deepEqual(await A.c.next(), { type: 'error', error: 'partner-offline' });
    B.c.send({ type: 'presence-relay', data: { kind: 'x' } });
    assert.deepEqual(await B.c.next(), { type: 'error', error: 'not-online' });

    // Back online on a new connection, then the connection closes.
    const B2 = await online(url, b, a, 'sb2');
    assert.deepEqual(B2.ok.partner, { session: 'sa' });
    assert.deepEqual(await A.c.next(), { type: 'partner-online', session: 'sb2' });
    B2.c.close();
    assert.deepEqual(await A.c.next(), { type: 'partner-offline' });
    for (const x of [A, B, C]) x.c.close();
  });
});

test('a second connection with the same key takes over', async () => {
  await withServer(async (url) => {
    const a = device(), b = device();
    const A1 = await online(url, a, b);
    const B = await online(url, b, a);
    await A1.c.next(); // partner-online
    const A2 = await online(url, a, b, 'again');
    assert.deepEqual(await A1.c.next(), { type: 'presence-replaced' });
    assert.deepEqual(await B.c.next(), { type: 'partner-online', session: 'again' });
    A1.c.close();
    assert.ok(await B.c.quiet(), 'the replaced connection closing does not take A offline');
    B.c.send({ type: 'presence-relay', data: { kind: 'hi' } });
    assert.deepEqual(await A2.c.next(), { type: 'presence-relay', data: { kind: 'hi' } });
    for (const x of [A2, B]) x.c.close();
  });
});

test('forged presence is refused', async () => {
  await withServer(async (url, server) => {
    const a = device(), b = device(), mallory = device();
    const A = await online(url, a, b);
    const pairId = A.pairId;
    const m = client(url); await m.open();

    // No challenge asked for.
    m.send({ type: 'presence-online', key: b.pub, partner: a.pub, sig: sign(mallory, pairId, 'x') });
    assert.deepEqual(await m.next(), { type: 'error', error: 'no-challenge' });

    // B's public key, signed with another key.
    m.send({ type: 'presence-hello' });
    let ch = await m.next();
    m.send({ type: 'presence-online', key: b.pub, partner: a.pub, sig: sign(mallory, pairId, ch.nonce) });
    assert.deepEqual(await m.next(), { type: 'error', error: 'bad-signature' });

    // A real signature by B, but over an older challenge (a replay).
    const old = client(url); await old.open();
    old.send({ type: 'presence-hello' });
    const oldNonce = (await old.next()).nonce;
    const replay = sign(b, pairId, oldNonce);
    m.send({ type: 'presence-hello' });
    ch = await m.next();
    m.send({ type: 'presence-online', key: b.pub, partner: a.pub, sig: replay });
    assert.deepEqual(await m.next(), { type: 'error', error: 'bad-signature' });
    // ... and a challenge is used once only.
    m.send({ type: 'presence-online', key: b.pub, partner: a.pub, sig: sign(b, pairId, ch.nonce) });
    assert.deepEqual(await m.next(), { type: 'error', error: 'no-challenge' });

    // A pair ID that does not match the keys. That is the fifth failure: the connection is closed.
    const closed = new Promise((r) => m.ws.once('close', (code) => r(code)));
    m.send({ type: 'presence-hello' }); ch = await m.next();
    m.send({ type: 'presence-online', key: mallory.pub, partner: a.pub, pairId, sig: sign(mallory, pairId, ch.nonce) });
    assert.deepEqual(await m.next(), { type: 'error', error: 'bad-presence' });
    assert.equal(await closed, 1008);
    assert.ok(await A.c.quiet(), 'A heard nothing of all this');
    assert.equal(server.presence.size, 1);

    // A key paired with itself.
    const self = client(url); await self.open();
    self.send({ type: 'presence-hello' }); ch = await self.next();
    self.send({ type: 'presence-online', key: a.pub, partner: a.pub, sig: sign(a, pairId, ch.nonce) });
    assert.deepEqual(await self.next(), { type: 'error', error: 'bad-presence' });
    for (const x of [A.c, old, self]) x.close();
  });
});

test('relay limits: size and rate', async () => {
  await withServer(async (url) => {
    const a = device(), b = device();
    const A = await online(url, a, b);
    const B = await online(url, b, a);
    await A.c.next();
    A.c.send({ type: 'presence-relay', data: { kind: 'x', pad: 'y'.repeat(MAX_RELAY_BYTES) } });
    assert.deepEqual(await A.c.next(), { type: 'error', error: 'bad-relay' });
    A.c.send({ type: 'presence-relay', data: 'text' });
    assert.deepEqual(await A.c.next(), { type: 'error', error: 'bad-relay' });
    for (let i = 0; i < RELAY_BURST; i++) A.c.send({ type: 'presence-relay', data: { i } });
    for (let i = 0; i < RELAY_BURST; i++) assert.deepEqual(await B.c.next(), { type: 'presence-relay', data: { i } });
    A.c.send({ type: 'presence-relay', data: { i: 'one too many' } });
    assert.deepEqual(await A.c.next(), { type: 'error', error: 'rate-limited' });
    for (const x of [A, B]) x.c.close();
  });
});

test('rooms still work on a connection that is online, as before', async () => {
  await withServer(async (url) => {
    const a = device(), b = device();
    const A = await online(url, a, b);
    A.c.send({ type: 'create' });
    const created = await A.c.next();
    assert.equal(created.type, 'created');
    const guest = client(url); await guest.open();
    guest.send({ type: 'join', code: created.code });
    assert.equal((await guest.next()).type, 'joined');
    assert.deepEqual(await A.c.next(), { type: 'peer-joined' });
    // Unknown types are still refused the old way.
    guest.send({ type: 'presence-nonsense' });
    assert.deepEqual(await guest.next(), { type: 'error', error: 'unknown-type' });
    A.c.close(); guest.close();
  });
});
