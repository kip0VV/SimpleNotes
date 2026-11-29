#!/usr/bin/env node
'use strict';
// Check CI output independently of the exporter implementation.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const [input, output] = process.argv.slice(2);
assert.ok(input && output, 'Usage: node scripts/verify-catalog.cjs INPUT OUTPUT');
const manifest = JSON.parse(fs.readFileSync(path.join(output, 'manifest.json')));
assert.equal(manifest.schemaVersion, 1);
assert.ok(manifest.noteCount > 0, 'Catalog must contain notes');
assert.equal(manifest.noteCount, manifest.notes.length);
assert.equal(new Set(manifest.notes.map(note => note.path)).size, manifest.noteCount);
const html = fs.readFileSync(path.join(output, 'index.html'), 'utf8');
assert.equal((html.match(/<article id="note-\d+">/g) || []).length, manifest.noteCount);
for (const note of manifest.notes) {
  assert.ok(!path.isAbsolute(note.path) && !note.path.split('/').includes('..'));
  const bytes = fs.readFileSync(path.join(input, note.path));
  assert.equal(crypto.createHash('sha256').update(bytes).digest('hex'), note.sha256, note.path);
}
for (const match of html.matchAll(/(?:href|src)="([^"#]+)"/g)) {
  const url = match[1];
  if (/^[a-z][a-z\d+.-]*:|^\/\//i.test(url)) continue;
  assert.ok(fs.statSync(path.join(output, decodeURIComponent(url))).isFile(), `Missing asset: ${url}`);
}
console.log(`Verified ${manifest.noteCount} notes, source SHA-256 checksums, article count and linked assets`);
