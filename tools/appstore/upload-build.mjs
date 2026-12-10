#!/usr/bin/env node
// 一条命令把签名好的 .pkg/.ipa 传到 App Store Connect 并等待处理完成。
//
//   node tools/appstore/upload-build.mjs \
//     --pkg dist/SysPeek-1.5.2-appstore.pkg \
//     --app 6845323072 --version 1.5.2 --build 21
//
// 凭据（环境变量，或默认路径）：
//   ASC_KEY_ID    API 密钥 ID（10 位）
//   ASC_ISSUER    Issuer ID（UUID）
//   ASC_KEY_PATH  默认 ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8
//
// 依赖：none（Node 18+ 自带 fetch）

import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const args = Object.fromEntries(
  process.argv.slice(2).reduce((acc, cur, i, arr) => {
    if (cur.startsWith('--')) acc.push([cur.slice(2), arr[i + 1] && !arr[i + 1].startsWith('--') ? arr[i + 1] : true]);
    return acc;
  }, [])
);

const PKG = args.pkg || args._;
const APP_ID = args.app;
const VERSION = args.version;
const BUILD = args.build;
const PLATFORM = (args.platform || 'MAC_OS').toUpperCase();
const WAIT = args.wait !== 'false';
const KEY_ID = process.env.ASC_KEY_ID;
const ISSUER = process.env.ASC_ISSUER;
const KEY_PATH = process.env.ASC_KEY_PATH || `${process.env.HOME}/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8`;

if (!PKG || !APP_ID || !VERSION || !BUILD) {
  console.error('用法: upload-build.mjs --pkg <file> --app <appId> --version <1.5.2> --build <21> [--platform MAC_OS]');
  process.exit(2);
}
if (!KEY_ID || !ISSUER || !fs.existsSync(KEY_PATH)) {
  console.error(`缺少 API 凭据：ASC_KEY_ID / ASC_ISSUER / ${KEY_PATH}`);
  process.exit(2);
}

// ---- ASC API 客户端（ES256 JWT，ECDSA 签名需转 raw R||S）----
const b64url = (b) => Buffer.from(b).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function jwt() {
  const key = fs.readFileSync(KEY_PATH, 'utf8');
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: 'ES256', kid: KEY_ID, typ: 'JWT' }));
  const body = b64url(JSON.stringify({ iss: ISSUER, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' }));
  const der = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key, dsaEncoding: 'der' });
  // DER -> R||S(64B)
  let i = 2;
  let rLen = der[i + 1];
  let r = der.subarray(i + 2, i + 2 + rLen);
  let sOff = i + 2 + rLen;
  let sLen = der[sOff + 1];
  let s = der.subarray(sOff + 2, sOff + 2 + sLen);
  r = r.length > 32 && r[0] === 0 ? r.subarray(1) : r;
  s = s.length > 32 && s[0] === 0 ? s.subarray(1) : s;
  const raw = Buffer.concat([Buffer.alloc(32 - r.length), r, Buffer.alloc(32 - s.length), s]);
  return `${head}.${body}.${b64url(raw)}`;
}

async function api(method, p, body) {
  const res = await fetch('https://api.appstoreconnect.apple.com' + p, {
    method,
    headers: { Authorization: `Bearer ${jwt()}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = { raw: text }; }
  if (!res.ok) {
    const detail = JSON.stringify(json?.errors ?? json).slice(0, 600);
    throw new Error(`${method} ${p} -> ${res.status} ${detail}`);
  }
  return json;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

// ---- 1. 创建上传任务 ----
log(`创建 buildUpload（${VERSION} build ${BUILD}, ${PLATFORM}）`);
const create = await api('POST', '/v1/buildUploads', {
  data: {
    type: 'buildUploads',
    attributes: { cfBundleShortVersionString: VERSION, cfBundleVersion: BUILD, platform: PLATFORM },
    relationships: { app: { data: { type: 'apps', id: APP_ID } } },
  },
});
const uploadId = create.data.id;
log('buildUploadId', uploadId);

// ---- 2. 申请文件槽位 ----
const file = path.resolve(PKG);
const size = fs.statSync(file).size;
const uti = args.uti || (file.endsWith('.pkg') ? 'com.apple.pkg' : 'com.apple.ipa');
log(`申请文件槽位 ${path.basename(file)} ${size} bytes uti=${uti}`);
const fileRes = await api('POST', '/v1/buildUploadFiles', {
  data: {
    type: 'buildUploadFiles',
    attributes: { fileName: path.basename(file), fileSize: size, assetType: 'ASSET', uti },
    relationships: { buildUpload: { data: { type: 'buildUploads', id: uploadId } } },
  },
});
const fileId = fileRes.data.id;
const ops = fileRes.data.attributes.uploadOperations || [];
log(`uploadOperations: ${ops.length} 片`);

// ---- 3. 分片上传（预签名 URL，勿加 Authorization）----
const buf = fs.readFileSync(file);
for (const [i, op] of ops.entries()) {
  const headers = Object.fromEntries((op.requestHeaders || []).map((h) => [h.name, h.value]));
  let ok = false;
  for (let attempt = 1; attempt <= 3 && !ok; attempt++) {
    const res = await fetch(op.url, { method: op.method, headers, body: buf.subarray(op.offset, op.offset + op.length) });
    ok = res.ok;
    log(`  分片 ${i + 1}/${ops.length} offset=${op.offset} len=${op.length} -> ${res.status}${ok ? '' : ' 重试 ' + attempt}`);
    if (!ok) await sleep(1000 * attempt);
  }
  if (!ok) throw new Error('分片上传失败: ' + i);
}

// ---- 4. 标记完成（PATCH file，不是 PATCH buildUploads）----
log('标记文件已上传');
await api('PATCH', `/v1/buildUploadFiles/${fileId}`, {
  data: { type: 'buildUploadFiles', id: fileId, attributes: { uploaded: true } },
});

if (!WAIT) {
  log(`已提交，稍后用 GET /v1/buildUploads/${uploadId} 查看状态`);
  process.exit(0);
}

// ---- 5. 轮询处理状态 ----
for (let i = 0; i < 80; i++) {
  const r = await api('GET', `/v1/buildUploads/${uploadId}`);
  const a = r.data.attributes;
  const state = a.state?.state;
  const errs = (a.state?.errors || []).map((e) => `${e.code}: ${e.message}`);
  log(`状态 ${state}${errs.length ? ' ' + JSON.stringify(errs).slice(0, 400) : ''}`);
  if (state === 'FAILED') { console.error('上传处理失败'); process.exit(1); }
  if (state === 'COMPLETE') break;
  await sleep(30000);
}

// ---- 6. 确认构建可用 ----
for (let i = 0; i < 40; i++) {
  const r = await api('GET', `/v1/builds?filter[app]=${APP_ID}&filter[version]=${BUILD}&fields[builds]=version,processingState,uploadedDate&sort=-uploadedDate&limit=5`);
  const b = r.data?.find((x) => x.attributes.version === String(BUILD));
  const st = b?.attributes?.processingState;
  log(`build ${BUILD} processingState=${st || '未出现'}`);
  if (st === 'VALID') { log('构建可用，可以去 ASC 选中并提交审核'); process.exit(0); }
  if (st === 'INVALID' || st === 'FAILED') { console.error('构建无效，检查签名/entitlements/描述文件'); process.exit(1); }
  await sleep(30000);
}
console.error('等待超时，构建仍在处理中');
process.exit(1);
