// Crash and performance reports from the iOS app. iOS (Apple's MetricKit) hands the app the
// diagnostics of its earlier runs — crashes, hangs, CPU and disk-write exceptions, slow launches —
// on devices whose owner shares analytics with app developers; the app forwards each one here
// (ios/Modules/AppFeature MetricKitReporter). Moderators read them through the admin API;
// scripts/diagnostics.mjs prints a report and symbolicates its stacks with the build's dSYMs.
//
// A report carries no identifier: the app and iOS versions, the device model and the program
// state MetricKit recorded. SQLite beside the comments database (node:sqlite), in memory where the
// module is missing; kept 90 days, newest 2000.

import { randomBytes } from 'node:crypto';
import * as log from './log.js';

export const KINDS = ['crash', 'hang', 'cpu', 'disk', 'launch'];
const MAX_AGE_MS = 90 * 24 * 3600_000;
const MAX_KEPT = 2000;
const MAX_TEXT = 300;
const TOP_FRAMES = 16;

export class DiagnosticsError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

/* ── what a report says, at a glance ────────────────────────────────────── */

const text = (value) => (value === undefined || value === null ? null : String(value).slice(0, MAX_TEXT));

// The attributed thread (the one that crashed or hung), from its top frame down: MetricKit nests
// each caller in `subFrames` of its callee.
export function topFrames(diagnostic, limit = TOP_FRAMES) {
  const stacks = diagnostic?.callStackTree?.callStacks;
  if (!Array.isArray(stacks) || !stacks.length) return [];
  const stack = stacks.find((s) => s?.threadAttributed) || stacks[0];
  const frames = [];
  let frame = Array.isArray(stack?.callStackRootFrames) ? stack.callStackRootFrames[0] : null;
  while (frame && frames.length < limit) {
    frames.push({
      binary: text(frame.binaryName) || '?',
      uuid: text(frame.binaryUUID),
      offset: Number.isFinite(frame.offsetIntoBinaryTextSegment) ? frame.offsetIntoBinaryTextSegment : null,
      address: Number.isFinite(frame.address) ? frame.address : null,
    });
    frame = Array.isArray(frame.subFrames) ? frame.subFrames[0] : null;
  }
  return frames;
}

// MetricKit's metadata, reduced to what tells reports apart.
export function summarize(kind, diagnostic) {
  const meta = diagnostic?.diagnosticMetaData || {};
  const objc = meta.objectiveCexceptionReason || {};
  const summary = {
    appVersion: text(meta.appVersion),
    appBuild: text(meta.appBuildVersion),
    osVersion: text(meta.osVersion),
    device: text(meta.deviceType),
    architecture: text(meta.platformArchitecture),
    testFlight: typeof meta.isTestFlightApp === 'boolean' ? meta.isTestFlightApp : null,
  };
  if (kind === 'crash') {
    Object.assign(summary, {
      exceptionType: meta.exceptionType ?? null,
      exceptionCode: meta.exceptionCode ?? null,
      signal: meta.signal ?? null,
      terminationReason: text(meta.terminationReason),
      exception: text(objc.composedMessage || objc.name || objc.exceptionName),
    });
  }
  if (kind === 'hang') summary.duration = text(meta.hangDuration);
  if (kind === 'launch') summary.duration = text(meta.launchDuration);
  if (kind === 'cpu') summary.cpuTime = text(meta.totalCPUTime);
  if (kind === 'disk') summary.writes = text(meta.writesCaused);
  // the first frame inside the app itself says where to look
  const own = topFrames(diagnostic).find((f) => isOwnBinary(f.binary));
  summary.topFrame = own ? `${own.binary} +${own.offset ?? '?'}` : null;
  return summary;
}

// The app and its frameworks (ios/project.yml) and the Swift packages it embeds.
const OWN_BINARIES = new Set([
  'Meridian', 'AppFeature', 'AppleAI', 'ArticleKit', 'BattleFeature', 'CoreModels', 'DesignSystem',
  'FeedFeature', 'Intelligence', 'Networking', 'Persistence', 'SettingsFeature', 'StoryFeature', 'YourFeedFeature',
]);
export const isOwnBinary = (name) => OWN_BINARIES.has(name) || /_PackageProduct$/.test(name);

/* ── storage ─────────────────────────────────────────────────────────────── */

let backend = null;

async function openSqlite(dbPath) {
  const { DatabaseSync } = await import('node:sqlite');
  const { mkdirSync } = await import('node:fs');
  const { dirname } = await import('node:path');
  if (dbPath !== ':memory:') mkdirSync(dirname(dbPath), { recursive: true });
  const db = new DatabaseSync(dbPath);
  db.exec('PRAGMA journal_mode = WAL');
  db.exec('PRAGMA synchronous = NORMAL');
  db.exec('PRAGMA busy_timeout = 5000');
  const version = db.prepare('PRAGMA user_version').get().user_version;
  if (version < 1) {
    db.exec(`CREATE TABLE diagnostics (
       id          TEXT PRIMARY KEY,
       received_at INTEGER NOT NULL,
       kind        TEXT NOT NULL,
       app_version TEXT,
       app_build   TEXT,
       summary     TEXT NOT NULL,
       payload     TEXT NOT NULL
     );
     CREATE INDEX idx_diagnostics_received ON diagnostics(received_at DESC);
     PRAGMA user_version = 1;`);
  }
  const insert = db.prepare(`INSERT INTO diagnostics (id, received_at, kind, app_version, app_build, summary, payload)
                             VALUES (?, ?, ?, ?, ?, ?, ?)`);
  const pruneAge = db.prepare('DELETE FROM diagnostics WHERE received_at < ?');
  const pruneCount = db.prepare(`DELETE FROM diagnostics WHERE id NOT IN
                                 (SELECT id FROM diagnostics ORDER BY received_at DESC LIMIT ${MAX_KEPT})`);
  const row = (r) => r && ({
    id: r.id, receivedAt: r.received_at, kind: r.kind, appVersion: r.app_version, appBuild: r.app_build,
    summary: JSON.parse(r.summary), ...(r.payload !== undefined ? { diagnostic: JSON.parse(r.payload) } : {}),
  });
  return {
    add(entry) {
      insert.run(entry.id, entry.receivedAt, entry.kind, entry.appVersion, entry.appBuild,
        JSON.stringify(entry.summary), JSON.stringify(entry.diagnostic));
      pruneAge.run(entry.receivedAt - MAX_AGE_MS);
      pruneCount.run();
    },
    list({ limit, kind }) {
      const sql = `SELECT id, received_at, kind, app_version, app_build, summary FROM diagnostics
                   ${kind ? 'WHERE kind = ?' : ''} ORDER BY received_at DESC LIMIT ?`;
      return db.prepare(sql).all(...(kind ? [kind, limit] : [limit])).map(row);
    },
    get(id) {
      return row(db.prepare('SELECT * FROM diagnostics WHERE id = ?').get(id));
    },
  };
}

function openMemory() {
  let rows = [];
  const strip = ({ diagnostic, ...rest }) => rest;
  return {
    add(entry) {
      rows.unshift(structuredClone(entry));
      rows = rows.filter((r) => r.receivedAt >= entry.receivedAt - MAX_AGE_MS).slice(0, MAX_KEPT);
    },
    list({ limit, kind }) {
      return rows.filter((r) => !kind || r.kind === kind).slice(0, limit).map((r) => structuredClone(strip(r)));
    },
    get(id) {
      const found = rows.find((r) => r.id === id);
      return found ? structuredClone(found) : undefined;
    },
  };
}

export async function initDiagnostics({ dbPath }) {
  try {
    backend = await openSqlite(dbPath);
  } catch (err) {
    log.warn('diagnostics: sqlite unavailable, keeping reports in memory', log.errorFields(err));
    backend = openMemory();
  }
}

// Tests and early requests: in memory until initDiagnostics() ran.
const store = () => (backend ??= openMemory());

/* ── API ─────────────────────────────────────────────────────────────────── */

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const VERSION_RE = /^[0-9A-Za-z.()\- ]{1,32}$/;

export function recordDiagnostic({ kind, appVersion, appBuild, diagnostic }, { now = Date.now() } = {}) {
  if (!KINDS.includes(kind)) throw new DiagnosticsError(400, 'bad-diagnostic', `"kind" must be one of ${KINDS.join(', ')}`);
  if (!isObject(diagnostic)) throw new DiagnosticsError(400, 'bad-diagnostic', '"diagnostic" must be an object');
  if (!isObject(diagnostic.diagnosticMetaData)) {
    throw new DiagnosticsError(400, 'bad-diagnostic', '"diagnostic" is not a MetricKit diagnostic');
  }
  const version = typeof appVersion === 'string' && VERSION_RE.test(appVersion) ? appVersion : null;
  const build = typeof appBuild === 'string' && VERSION_RE.test(appBuild) ? appBuild : null;
  const entry = {
    id: randomBytes(8).toString('hex'),
    receivedAt: now,
    kind,
    appVersion: version,
    appBuild: build,
    summary: summarize(kind, diagnostic),
    diagnostic,
  };
  store().add(entry);
  log.info('diagnostic received', { kind, app: `${version} (${build})`, top: entry.summary.topFrame });
  return { id: entry.id };
}

export function listDiagnostics({ limit, kind } = {}) {
  const n = Math.min(200, Math.max(1, Number.parseInt(limit, 10) || 50));
  if (kind === '') kind = undefined;
  if (kind !== undefined && !KINDS.includes(kind)) {
    throw new DiagnosticsError(400, 'bad-kind', `"kind" must be one of ${KINDS.join(', ')}`);
  }
  return store().list({ limit: n, kind });
}

export function getDiagnostic(id) {
  if (typeof id !== 'string' || !/^[0-9a-f]{16}$/.test(id)) return undefined;
  return store().get(id);
}
