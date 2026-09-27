#!/usr/bin/env node
// Uploads a folder of screenshots to one App Store screenshot set, replacing what the set holds.
//
//   node ios/scripts/asc-screenshots.mjs <appStoreVersionLocalizationId> <displayType> <folder>
//   e.g. … 2e45062d-… APP_IPHONE_67 ios/screenshots/appstore/iphone
//
// Files go up in name order (01-…, 02-…). Screenshots must be opaque PNG or JPEG in a size the
// display type accepts; App Store Connect checks them after the upload and this script waits for
// the verdict. Credentials: see scripts/asc.mjs.

import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { call as once } from './asc.mjs';

// App Store Connect answers the odd 500 (seen on deleting a screenshot): try again, backing off
async function call(...args) {
  for (let attempt = 1; ; attempt++) {
    const response = await once(...args);
    if ((response.status < 500 && response.status !== 429) || attempt === 4) return response;
    await new Promise((resolve) => setTimeout(resolve, 2000 * attempt));
  }
}

const [localization, displayType, folder] = process.argv.slice(2);
if (!localization || !displayType || !folder) {
  console.error('usage: asc-screenshots.mjs <appStoreVersionLocalizationId> <displayType> <folder>');
  process.exit(2);
}
const fail = (what, response) => {
  throw new Error(`${what}: ${response.status} ${JSON.stringify(response.body?.errors?.map((e) => e.detail ?? e.title))}`);
};

// the set for this display type, emptied — or a new one
let set;
const sets = await call('GET', `/v1/appStoreVersionLocalizations/${localization}/appScreenshotSets?filter[screenshotDisplayType]=${displayType}&include=appScreenshots`);
if (sets.status !== 200) fail('screenshot sets', sets);
if (sets.body.data.length) {
  set = sets.body.data[0].id;
  for (const old of sets.body.data[0].relationships.appScreenshots.data ?? []) {
    const removed = await call('DELETE', `/v1/appScreenshots/${old.id}`);
    if (removed.status !== 204) fail('removing an old screenshot', removed);
  }
} else {
  const created = await call('POST', '/v1/appScreenshotSets', { data: {
    type: 'appScreenshotSets', attributes: { screenshotDisplayType: displayType },
    relationships: { appStoreVersionLocalization: { data: { type: 'appStoreVersionLocalizations', id: localization } } } } });
  if (created.status !== 201) fail('creating the set', created);
  set = created.body.data.id;
}

const files = readdirSync(folder).filter((f) => /\.(png|jpe?g)$/i.test(f)).sort();
const ids = [];
for (const fileName of files) {
  const bytes = readFileSync(path.join(folder, fileName));
  const reserved = await call('POST', '/v1/appScreenshots', { data: {
    type: 'appScreenshots', attributes: { fileName, fileSize: bytes.length },
    relationships: { appScreenshotSet: { data: { type: 'appScreenshotSets', id: set } } } } });
  if (reserved.status !== 201) fail(`reserving ${fileName}`, reserved);
  const { id, attributes } = reserved.body.data;
  for (const part of attributes.uploadOperations) {
    let put;
    for (let attempt = 1; attempt <= 4; attempt++) {
      put = await fetch(part.url, {
        method: part.method,
        headers: Object.fromEntries(part.requestHeaders.map((h) => [h.name, h.value])),
        body: bytes.subarray(part.offset, part.offset + part.length),
      });
      if (put.ok || (put.status < 500 && put.status !== 429)) break;
      await new Promise((resolve) => setTimeout(resolve, 2000 * attempt));
    }
    if (!put.ok) throw new Error(`uploading ${fileName}: ${put.status}`);
  }
  const committed = await call('PATCH', `/v1/appScreenshots/${id}`, { data: {
    type: 'appScreenshots', id, attributes: { uploaded: true, sourceFileChecksum: createHash('md5').update(bytes).digest('hex') } } });
  if (committed.status !== 200) fail(`committing ${fileName}`, committed);
  ids.push(id);
  console.log(`  ${fileName} uploaded`);
}

const ordered = await call('PATCH', `/v1/appScreenshotSets/${set}/relationships/appScreenshots`, {
  data: ids.map((id) => ({ type: 'appScreenshots', id })) });
if (ordered.status !== 204) fail('ordering the set', ordered);

// App Store Connect checks each image after the upload
for (let attempt = 0; attempt < 40; attempt++) {
  const states = await Promise.all(ids.map(async (id) => (await call('GET', `/v1/appScreenshots/${id}?fields[appScreenshots]=fileName,assetDeliveryState`)).body.data.attributes));
  const pending = states.filter((s) => !['COMPLETE', 'FAILED'].includes(s.assetDeliveryState?.state));
  if (!pending.length) {
    for (const s of states) {
      const errors = s.assetDeliveryState.errors?.map((e) => e.description ?? e.code).join('; ');
      console.log(`${s.fileName}: ${s.assetDeliveryState.state}${errors ? ' — ' + errors : ''}`);
    }
    process.exitCode = states.every((s) => s.assetDeliveryState.state === 'COMPLETE') ? 0 : 1;
    break;
  }
  await new Promise((resolve) => setTimeout(resolve, 3000));
}
