#!/usr/bin/env node
// Command-line client of the diagnostics API (docs/ARCHITECTURE.md › Diagnostics): the crash and
// performance reports the iOS app forwards from Apple's MetricKit.
//
//   node scripts/diagnostics.mjs list [crash|hang|cpu|disk|launch] [limit]
//   node scripts/diagnostics.mjs show <id> [--raw]
//
// `show` prints the report and the stack of the thread it is about; frames inside the app are
// symbolicated with `atos` when the build's dSYM is on this Mac — Spotlight finds it by UUID
// (ios/scripts/archive.sh keeps every archive in Xcode's Archives folder). `--raw` prints the
// MetricKit JSON as received.
//
// MERIDIAN_URL picks the server (default https://meridi.info). ADMIN_TOKEN comes from the
// environment or, on this Mac, from the login keychain (service meridian-admin-token).

import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';

const BASE = (process.env.MERIDIAN_URL || 'https://meridi.info').replace(/\/+$/, '');
const [command, ...args] = process.argv.slice(2);

function usage(message) {
  if (message) console.error(message + '\n');
  console.error('usage: node scripts/diagnostics.mjs list [crash|hang|cpu|disk|launch] [limit] | show <id> [--raw]');
  process.exit(2);
}

function adminToken() {
  if (process.env.ADMIN_TOKEN) return process.env.ADMIN_TOKEN;
  try {
    return execFileSync('security', ['find-generic-password', '-a', 'meridian', '-s', 'meridian-admin-token', '-w'],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  } catch {
    usage('ADMIN_TOKEN is not set and the keychain has no meridian-admin-token');
  }
}

async function call(pathname) {
  let res;
  try {
    res = await fetch(BASE + pathname, { headers: { Authorization: `Bearer ${adminToken()}` } });
  } catch (err) {
    throw new Error(`GET ${BASE}${pathname}: ${err.cause?.message || err.message}`);
  }
  const payload = await res.json().catch(() => ({}));
  if (!res.ok) {
    const code = payload?.error?.code || res.status;
    const hint = res.status === 404 && code === 'not-found' ? ' — is ADMIN_TOKEN set on the server?' : '';
    throw new Error(`GET ${pathname}: ${code} ${payload?.error?.message || ''}${hint}`.trim());
  }
  return payload;
}

const when = (ms) => new Date(ms).toISOString().replace('T', ' ').slice(0, 16);

function headline(d) {
  const s = d.summary || {};
  const what = {
    crash: [s.exception, s.terminationReason || (s.signal != null ? `signal ${s.signal}` : null)].filter(Boolean).join(' · '),
    hang: `hang ${s.duration || ''}`,
    launch: `launch ${s.duration || ''}`,
    cpu: `CPU ${s.cpuTime || ''}`,
    disk: `disk writes ${s.writes || ''}`,
  }[d.kind] || '';
  return `${d.id}  ${when(d.receivedAt)}  ${d.kind.padEnd(6)} ${d.appVersion ?? '?'} (${d.appBuild ?? '?'})  `
    + `${s.osVersion ?? '?'} · ${s.device ?? '?'}\n    ${what}${s.topFrame ? `  ← ${s.topFrame}` : ''}`;
}

// The thread the report is about, top frame first (MetricKit nests callers in subFrames).
function frames(diagnostic) {
  const stacks = diagnostic?.callStackTree?.callStacks || [];
  const stack = stacks.find((s) => s.threadAttributed) || stacks[0];
  const out = [];
  let frame = stack?.callStackRootFrames?.[0];
  while (frame) {
    out.push(frame);
    frame = frame.subFrames?.[0];
  }
  return out;
}

// dSYMs by UUID through Spotlight (Xcode's archives are indexed) → the DWARF file for `binary`.
const dwarfCache = new Map();
function dwarfFor(uuid, binary) {
  const key = `${uuid}/${binary}`;
  if (dwarfCache.has(key)) return dwarfCache.get(key);
  let found = null;
  try {
    const hits = execFileSync('mdfind', [`com_apple_xcode_dsym_uuids == ${uuid.toUpperCase()}`], { encoding: 'utf8' })
      .split('\n').filter(Boolean);
    for (const hit of hits) {
      const candidates = hit.endsWith('.dSYM')
        ? [path.join(hit, 'Contents/Resources/DWARF', binary)]
        : [path.join(hit, 'dSYMs', `${binary}.app.dSYM/Contents/Resources/DWARF`, binary),
          path.join(hit, 'dSYMs', `${binary}.framework.dSYM/Contents/Resources/DWARF`, binary)];
      found = candidates.find((file) => existsSync(file)) || found;
      if (found) break;
    }
  } catch { /* no Spotlight: frames stay as offsets */ }
  dwarfCache.set(key, found);
  return found;
}

function symbolicate(frame) {
  const where = `${frame.binaryName} + ${frame.offsetIntoBinaryTextSegment}`;
  if (!frame.binaryUUID || !Number.isFinite(frame.address) || !Number.isFinite(frame.offsetIntoBinaryTextSegment)) return where;
  const dwarf = dwarfFor(frame.binaryUUID, frame.binaryName);
  if (!dwarf) return where;
  const load = frame.address - frame.offsetIntoBinaryTextSegment;
  try {
    const symbol = execFileSync('atos', ['-arch', 'arm64', '-o', dwarf, '-l', `0x${load.toString(16)}`, `0x${frame.address.toString(16)}`],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    return symbol && !symbol.startsWith('0x') ? `${frame.binaryName}  ${symbol}` : where;
  } catch {
    return where;
  }
}

async function main() {
  switch (command) {
    case 'list': {
      const [kind, limit] = /^\d+$/.test(args[0] || '') ? [undefined, args[0]] : args;
      const query = new URLSearchParams({ limit: limit || '30', ...(kind ? { kind } : {}) });
      const { diagnostics } = await call(`/api/admin/diagnostics?${query}`);
      if (!diagnostics.length) console.log('no reports');
      for (const d of diagnostics) console.log(headline(d));
      break;
    }
    case 'show': {
      const id = args.find((a) => !a.startsWith('--'));
      if (!id) usage('show needs a report id');
      const d = await call(`/api/admin/diagnostics/${id}`);
      if (args.includes('--raw')) {
        console.log(JSON.stringify(d.diagnostic, null, 2));
        break;
      }
      console.log(headline(d));
      const meta = d.diagnostic?.diagnosticMetaData || {};
      for (const [key, value] of Object.entries(meta)) console.log(`    ${key}: ${typeof value === 'object' ? JSON.stringify(value) : value}`);
      console.log('\nthread:');
      frames(d.diagnostic).forEach((frame, index) => console.log(`  ${String(index).padStart(2)}  ${symbolicate(frame)}`));
      break;
    }
    default:
      usage(command ? `unknown command "${command}"` : '');
  }
}

main().catch((err) => {
  console.error(err.message);
  process.exit(1);
});
