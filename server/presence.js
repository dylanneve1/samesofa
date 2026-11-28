'use strict';

// Presence for paired Macs (SameSofa 1.4).
//
// Two copies of SameSofa that have "remembered each other" each hold an
// Ed25519 key pair made for that pairing; they swapped public keys over the
// call's encrypted data channel, never through this server. While the app is
// open, each one keeps a connection here and proves, by signing a fresh
// challenge, that it holds one of the two private keys of a pair:
//
//   client -> { type: 'presence-hello' }
//   server -> { type: 'presence-challenge', nonce }            (random, single use)
//   client -> { type: 'presence-online', key, partner, session, sig }
//             key, partner: the two raw 32-byte public keys, base64
//             sig: Ed25519 by `key` over "samesofa-presence-v1\n<pairId>\n<nonce>"
//   server -> { type: 'presence-ok', pairId, partner: { session } | null }
//
// The pair ID is SHA-256("samesofa-pair-v1" || lower key || higher key), worked
// out here from the two keys, so a connection can only ever be "online" for a
// pair that contains its own key, and only after signing with that key. The
// other member of the pair learns { type: 'partner-online', session } and
// { type: 'partner-offline' }; nobody else learns anything. `session` is a
// random string each copy picks at launch, so that the partner can tell a new
// launch from a dropped connection coming back.
//
// Once online, a copy can hand small JSON objects to its partner only:
//   client -> { type: 'presence-relay', data }   server -> partner { type: 'presence-relay', data }
// (used to agree on starting a call and to pass the room code). And it can go
// offline without closing the connection: { type: 'presence-offline' }.
//
// The server keeps nothing on disk and has no idea who the keys belong to.

const crypto = require('crypto');

const PAIR_LABEL = 'samesofa-pair-v1';
const SIGN_LABEL = 'samesofa-presence-v1';
const KEY_BYTES = 32;
const SIG_BYTES = 64;
const MAX_SESSION_LENGTH = 32;
const MAX_RELAY_BYTES = 2048;
// Relayed messages per connection: a bucket of RELAY_BURST refilled at RELAY_PER_MINUTE.
const RELAY_BURST = 20;
const RELAY_PER_MINUTE = 30;
const MAX_BAD_PRESENCE = 5;
// DER prefix of an Ed25519 SubjectPublicKeyInfo; the raw key follows.
const ED25519_SPKI_PREFIX = Buffer.from('302a300506032b6570032100', 'hex');

/// A raw 32-byte public key from canonical base64, or null.
function decodeKey(text) {
  if (typeof text !== 'string' || text.length > 64) return null;
  const raw = Buffer.from(text, 'base64');
  if (raw.length !== KEY_BYTES || raw.toString('base64') !== text) return null;
  return raw;
}

function pairIdOf(keyA, keyB) {
  const [low, high] = Buffer.compare(keyA, keyB) <= 0 ? [keyA, keyB] : [keyB, keyA];
  return crypto.createHash('sha256').update(PAIR_LABEL, 'utf8').update(low).update(high).digest('hex');
}

function signedText(pairId, nonce) {
  return Buffer.from(`${SIGN_LABEL}\n${pairId}\n${nonce}`, 'utf8');
}

function verify(rawKey, message, sigText) {
  if (typeof sigText !== 'string' || sigText.length > 128) return false;
  const sig = Buffer.from(sigText, 'base64');
  if (sig.length !== SIG_BYTES) return false;
  try {
    const key = crypto.createPublicKey({ key: Buffer.concat([ED25519_SPKI_PREFIX, rawKey]), format: 'der', type: 'spki' });
    return crypto.verify(null, message, key, sig);
  } catch {
    return false;
  }
}

/// Checks a presence-online message against the challenge it answers.
/// Returns { pairId, key } (key as base64) or { error }.
function checkOnline(msg, nonce) {
  if (!nonce) return { error: 'no-challenge' };
  const key = decodeKey(msg.key);
  const partner = decodeKey(msg.partner);
  if (!key || !partner || key.equals(partner)) return { error: 'bad-presence' };
  if (msg.session !== undefined && (typeof msg.session !== 'string' || msg.session.length > MAX_SESSION_LENGTH)) {
    return { error: 'bad-presence' };
  }
  const pairId = pairIdOf(key, partner);
  if (msg.pairId !== undefined && msg.pairId !== pairId) return { error: 'bad-presence' };
  if (!verify(key, signedText(pairId, nonce), msg.sig)) return { error: 'bad-signature' };
  return { pairId, key: msg.key };
}

class PresenceRegistry {
  constructor({ maxPairs = 10000 } = {}) {
    this.pairs = new Map(); // pairId -> Map(key -> ws)
    this.maxPairs = maxPairs;
  }

  get size() { return this.pairs.size; }

  /// Puts `ws` online as `key` of `pairId`. Returns { replaced, partner }:
  /// a previous connection of the same key (now dropped) and the partner's
  /// connection, if any; or { error }.
  add(pairId, key, ws) {
    let members = this.pairs.get(pairId);
    if (!members) {
      if (this.pairs.size >= this.maxPairs) return { error: 'server-full' };
      members = new Map();
      this.pairs.set(pairId, members);
    }
    const replaced = members.get(key);
    members.set(key, ws);
    return { replaced: replaced && replaced !== ws ? replaced : null, partner: this.partnerOf(pairId, key) };
  }

  partnerOf(pairId, key) {
    const members = this.pairs.get(pairId);
    if (!members) return null;
    for (const [other, ws] of members) if (other !== key) return ws;
    return null;
  }

  /// Takes `ws` offline; returns the partner's connection to tell, or null.
  remove(pairId, key, ws) {
    const members = this.pairs.get(pairId);
    if (!members || members.get(key) !== ws) return null;
    members.delete(key);
    if (members.size === 0) this.pairs.delete(pairId);
    return this.partnerOf(pairId, key);
  }
}

/// The presence part of a connection's message handling. `send(ws, msg)`
/// sends to a socket. Returns true if it handled the message.
function handlePresence(ws, msg, { presence, send }) {
  switch (msg.type) {
    case 'presence-hello': {
      ws.presenceNonce = crypto.randomBytes(24).toString('base64');
      send(ws, { type: 'presence-challenge', nonce: ws.presenceNonce });
      return true;
    }
    case 'presence-online': {
      const nonce = ws.presenceNonce;
      ws.presenceNonce = null; // single use, whatever happens
      const result = checkOnline(msg, nonce);
      if (result.error) {
        ws.badPresence = (ws.badPresence || 0) + 1;
        send(ws, { type: 'error', error: result.error });
        if (ws.badPresence >= MAX_BAD_PRESENCE) ws.close(1008, 'too many attempts');
        return true;
      }
      if (ws.presence) goOffline(ws, { presence, send });
      const added = presence.add(result.pairId, result.key, ws);
      if (added.error) { send(ws, { type: 'error', error: added.error }); return true; }
      ws.presence = { pairId: result.pairId, key: result.key, session: typeof msg.session === 'string' ? msg.session : '' };
      if (added.replaced) {
        // The same Mac again (a new connection before the old one timed out).
        added.replaced.presence = null;
        send(added.replaced, { type: 'presence-replaced' });
      }
      const partner = added.partner;
      send(ws, { type: 'presence-ok', pairId: result.pairId, partner: partner ? { session: partner.presence.session } : null });
      if (partner) send(partner, { type: 'partner-online', session: ws.presence.session });
      return true;
    }
    case 'presence-relay': {
      if (!ws.presence) { send(ws, { type: 'error', error: 'not-online' }); return true; }
      const data = msg.data;
      if (!data || typeof data !== 'object' || Array.isArray(data) || JSON.stringify(data).length > MAX_RELAY_BYTES) {
        send(ws, { type: 'error', error: 'bad-relay' });
        return true;
      }
      if (!takeRelayToken(ws)) { send(ws, { type: 'error', error: 'rate-limited' }); return true; }
      const partner = presence.partnerOf(ws.presence.pairId, ws.presence.key);
      if (!partner) { send(ws, { type: 'error', error: 'partner-offline' }); return true; }
      send(partner, { type: 'presence-relay', data });
      return true;
    }
    case 'presence-offline': {
      goOffline(ws, { presence, send });
      return true;
    }
    default:
      return false;
  }
}

function takeRelayToken(ws, now = Date.now()) {
  if (ws.relayTokens === undefined) { ws.relayTokens = RELAY_BURST; ws.relayAt = now; }
  ws.relayTokens = Math.min(RELAY_BURST, ws.relayTokens + ((now - ws.relayAt) / 60000) * RELAY_PER_MINUTE);
  ws.relayAt = now;
  if (ws.relayTokens < 1) return false;
  ws.relayTokens -= 1;
  return true;
}

function goOffline(ws, { presence, send }) {
  if (!ws.presence) return;
  const { pairId, key } = ws.presence;
  ws.presence = null;
  const partner = presence.remove(pairId, key, ws);
  if (partner) send(partner, { type: 'partner-offline' });
}

module.exports = {
  PresenceRegistry, handlePresence, goOffline, pairIdOf, signedText, decodeKey, checkOnline,
  PAIR_LABEL, SIGN_LABEL, MAX_RELAY_BYTES, RELAY_BURST, MAX_BAD_PRESENCE,
};
