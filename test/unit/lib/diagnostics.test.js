import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  recordDiagnostic, listDiagnostics, getDiagnostic, summarize, topFrames, isOwnBinary, DiagnosticsError,
} from '../../../lib/diagnostics.js';

// The sample the iOS contract test sends too: a crash on the main thread in StoryFeature.
const crash = JSON.parse(readFileSync(new URL('../../../ios/Tests/Fixtures/diagnostics/metrickit-crash.json', import.meta.url)));

test('the attributed thread is walked from its top frame down through subFrames', () => {
  const frames = topFrames(crash);
  assert.deepEqual(frames.map((f) => f.binary), ['SwiftUICore', 'StoryFeature', 'Meridian']);
  assert.equal(frames[1].offset, 184420);
  assert.equal(frames[1].uuid, '0B7C934A-CFC2-35C4-90B6-3E2A17F0B24C');
  assert.deepEqual(topFrames({}), []);
  assert.deepEqual(topFrames({ callStackTree: { callStacks: [{}] } }), []);
});

test('a crash summary names the exception, the signal, the versions and the first frame of the app', () => {
  const summary = summarize('crash', crash);
  assert.equal(summary.appVersion, '1.0');
  assert.equal(summary.appBuild, '116');
  assert.equal(summary.osVersion, 'iPhone OS 27.0 (24A430)');
  assert.equal(summary.device, 'iPad14,1');
  assert.equal(summary.exceptionType, 6);
  assert.equal(summary.signal, 5);
  assert.match(summary.terminationReason, /Trace\/BPT trap/);
  assert.equal(summary.topFrame, 'StoryFeature +184420');
  assert.equal(summarize('hang', { diagnosticMetaData: { hangDuration: '5.2 sec' } }).duration, '5.2 sec');
  assert.equal(summarize('launch', { diagnosticMetaData: { launchDuration: '21 sec' } }).duration, '21 sec');
});

test('own binaries: the app, its frameworks and embedded packages — not the system', () => {
  assert.ok(isOwnBinary('Meridian'));
  assert.ok(isOwnBinary('ArticleKit'));
  assert.ok(isOwnBinary('Dependencies_40816CBEDFB225D3_PackageProduct'));
  assert.ok(!isOwnBinary('UIKitCore'));
  assert.ok(!isOwnBinary('SwiftUICore'));
});

test('a report is stored, listed newest first without its payload, and read back whole', () => {
  const first = recordDiagnostic({ kind: 'crash', appVersion: '1.0', appBuild: '116', diagnostic: crash }, { now: 1_000 });
  const second = recordDiagnostic({ kind: 'hang', appVersion: '1.0', appBuild: '116',
    diagnostic: { diagnosticMetaData: { hangDuration: '3 sec' } } }, { now: 2_000 });
  assert.match(first.id, /^[0-9a-f]{16}$/);
  const listed = listDiagnostics({ limit: 10 });
  assert.deepEqual(listed.slice(0, 2).map((d) => d.id), [second.id, first.id]);
  assert.equal(listed[0].diagnostic, undefined, 'lists carry summaries only');
  assert.deepEqual(listDiagnostics({ kind: 'hang' }).map((d) => d.id), [second.id]);
  const whole = getDiagnostic(first.id);
  assert.equal(whole.kind, 'crash');
  assert.deepEqual(whole.diagnostic, crash);
  assert.equal(getDiagnostic('nope'), undefined);
});

test('anything but a MetricKit diagnostic of a known kind is refused', () => {
  const refuse = (body) => assert.throws(() => recordDiagnostic(body), (err) => err instanceof DiagnosticsError && err.status === 400);
  refuse({ kind: 'crash' });
  refuse({ kind: 'crash', diagnostic: [] });
  refuse({ kind: 'crash', diagnostic: { callStackTree: {} } });
  refuse({ kind: 'oops', diagnostic: crash });
  assert.throws(() => listDiagnostics({ kind: 'oops' }), DiagnosticsError);
  // odd version strings are dropped, not stored
  const { id } = recordDiagnostic({ kind: 'crash', appVersion: '<script>', appBuild: 'x'.repeat(99), diagnostic: crash });
  const stored = getDiagnostic(id);
  assert.equal(stored.appVersion, null);
  assert.equal(stored.appBuild, null);
});
