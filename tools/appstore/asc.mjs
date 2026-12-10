// Minimal App Store Connect API client (JWT ES256 + REST helpers), no deps.
import fs from 'node:fs';
import crypto from 'node:crypto';

const KEY_ID = process.env.ASC_KEY_ID || 'VCQ4WKGJ3L';
const ISSUER = process.env.ASC_ISSUER || 'ff1cf64e-b2c1-4b39-9e64-c0967177d4de';
const KEY_PATH = process.env.ASC_KEY_PATH || `${process.env.HOME}/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8`;

const b64url = (buf) => Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function derToRaw(der) {
  // ECDSA DER signature -> 64-byte R||S
  const rLen = der[3];
  let r = der.subarray(4, 4 + rLen);
  let s = der.subarray(6 + rLen, 6 + rLen + der[5 + rLen]);
  while (r.length > 32 && r[0] === 0) r = r.subarray(1);
  while (s.length > 32 && s[0] === 0) s = s.subarray(1);
  return Buffer.concat([Buffer.alloc(32 - r.length), r, Buffer.alloc(32 - s.length), s]);
}

export function token() {
  const key = fs.readFileSync(KEY_PATH, 'utf8');
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: 'ES256', kid: KEY_ID, typ: 'JWT' };
  const payload = { iss: ISSUER, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' };
  const signingInput = `${b64url(JSON.stringify(header))}.${b64url(JSON.stringify(payload))}`;
  const der = crypto.sign('sha256', Buffer.from(signingInput), { key, dsaEncoding: 'der' });
  return `${signingInput}.${b64url(derToRaw(der))}`;
}

const BASE = 'https://api.appstoreconnect.apple.com';

export async function api(method, path, body, extraHeaders = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: {
      Authorization: `Bearer ${token()}`,
      'Content-Type': 'application/json',
      ...extraHeaders,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = { raw: text }; }
  return { status: res.status, ok: res.ok, json };
}

export async function get(path) { return api('GET', path); }
export async function post(path, body) { return api('POST', path, body); }
export async function patch(path, body) { return api('PATCH', path, body); }
