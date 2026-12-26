#!/usr/bin/env node
'use strict';

// No npm dependencies: use the same vendored Markdown/TeX renderer as the app.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const {TextDecoder} = require('node:util');

const root = path.join(__dirname, '..');
const assets = ['katex.css', 'note-colors.css'];
const escape = value => String(value).replace(/[&<>"']/g, c =>
  ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));

function createRenderer() {
  const context = vm.createContext({window: {}});
  for (const name of ['markdown-it.min.js', 'katex.js', 'markdown-math.js', 'note-colors.js']) {
    vm.runInContext(fs.readFileSync(path.join(root, 'Resources', name), 'utf8'), context);
  }
  context.katex = context.window.katex;
  const md = vm.runInContext('markdownit({html:false,breaks:true}).use(noteMath).use(noteColors)', context);
  // An export must not contact remote image servers or depend on local file paths.
  md.renderer.rules.image = (tokens, index) => `<span>[Изображение: ${escape(tokens[index].content)}]</span>`;
  return md;
}

function hasHeader(lines) {
  if (lines.length < 4 || !lines[0].trim() || !lines[2].startsWith('Тема — ')) return false;
  const match = /^(\d{2})\.(\d{2})\.(\d{4}) (\d{2}):(\d{2})$/.exec(lines[1]);
  if (!match) return false;
  const [, day, month, year, hour, minute] = match.map(Number);
  const date = new Date(0);
  date.setUTCFullYear(year, month - 1, day);
  date.setUTCHours(hour, minute, 0, 0);
  return date.getUTCFullYear() === year && date.getUTCMonth() === month - 1 &&
    date.getUTCDate() === day && date.getUTCHours() === hour && date.getUTCMinutes() === minute;
}

// Match NoteLinkIdentity.split: a reserved column-zero final marker, outside
// fences, with at most one terminal newline. A board type line is reserved
// only immediately before the valid UUID. Conflicts/malformed markers remain
// authored content; no identity is inferred from them.
const identityPrefix = '<!-- simplenotes:id=';
const boardMarker = '<!-- simplenotes:type=board -->';
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function splitIdentity(content) {
  const markers = [];
  let fence = null;
  for (const raw of content.split('\n')) {
    const line = raw.endsWith('\r') ? raw.slice(0, -1) : raw;
    const match = /^( {0,3})(`{3,}|~{3,})(.*)$/.exec(line);
    if (fence) {
      if (match && match[2][0] === fence[0] && match[2].length >= fence.length && /^[ \t]*$/.test(match[3])) fence = null;
      continue;
    }
    if (match && (match[2][0] === '~' || !match[3].includes('`'))) {
      fence = match[2];
      continue;
    }
    if (line.startsWith(identityPrefix)) markers.push(line);
  }
  if (fence || markers.length !== 1) return {body: content, id: null};
  const end = content.endsWith('\r\n') ? content.length - 2 : content.endsWith('\n') ? content.length - 1 : content.length;
  const precedingNewline = content.lastIndexOf('\n', end - 1);
  const line = content.slice(precedingNewline + 1, end);
  if (line !== markers[0]) return {body: content, id: null};
  const match = /^<!-- simplenotes:id=(.{36}) -->$/.exec(line);
  if (!match || !uuidPattern.test(match[1])) return {body: content, id: null};
  let bodyEnd = precedingNewline < 0 ? 0 : content[precedingNewline - 1] === '\r' ? precedingNewline - 1 : precedingNewline;
  const typeBreak = bodyEnd > 0 ? content.lastIndexOf('\n', bodyEnd - 1) : -1;
  if (content.slice(typeBreak + 1, bodyEnd) === boardMarker) {
    bodyEnd = typeBreak < 0 ? 0 : content[typeBreak - 1] === '\r' ? typeBreak - 1 : typeBreak;
  }
  return {body: content.slice(0, bodyEnd), id: match[1].toUpperCase()};
}

// Only the app's strict current-library note-id route is portable. No path,
// credentials, port, fragment or extra parameter can identify a target.
function noteIdFromLink(href) {
  const match = /^simplenotes:\/\/note-id\?([^#]+)$/i.exec(href);
  if (!match || match[1].includes('&')) return null;
  const pair = match[1].split('=');
  if (pair.length !== 2) return null;
  try {
    const [name, value] = pair.map(decodeURIComponent);
    return name === 'id' && uuidPattern.test(value) ? value.toUpperCase() : null;
  } catch { return null; }
}

function collect(input) {
  const notes = [];
  function visit(folder) {
    const entries = fs.readdirSync(folder, {withFileTypes: true})
      .sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
    for (const entry of entries) {
      if (entry.name.startsWith('.') || entry.isSymbolicLink()) continue;
      const file = path.join(folder, entry.name);
      if (entry.isDirectory() && !entry.name.endsWith('.app')) visit(file);
      if (!entry.isFile() || !/\.(md|markdown|txt)$/i.test(entry.name)) continue;
      const bytes = fs.readFileSync(file);
      const raw = new TextDecoder('utf-8', {fatal: true}).decode(bytes);
      const {body, id} = splitIdentity(raw);
      const text = body.replace(/\r\n?/g, '\n');
      const lines = text.split('\n');
      const legacy = hasHeader(lines);
      notes.push({
        path: path.relative(input, file).split(path.sep).join('/'),
        title: legacy ? lines[0] : path.basename(entry.name, path.extname(entry.name)),
        body: legacy ? lines.slice(3).join('\n').trimStart() : text,
        id,
        sha256: crypto.createHash('sha256').update(bytes).digest('hex'),
      });
    }
  }
  visit(input);
  return notes;
}

function exportNotes(input, output) {
  if (fs.lstatSync(input).isSymbolicLink()) throw new Error('Input directory must not be a symbolic link');
  input = fs.realpathSync(input);
  output = path.resolve(output);
  if (fs.existsSync(output)) throw new Error('Output already exists; choose a new directory');
  // Resolve the existing parent to catch a symlink leading back into the library.
  const parent = fs.realpathSync(path.dirname(output));
  output = path.join(parent, path.basename(output));
  const relative = path.relative(input, output);
  if (relative === '' || (!relative.startsWith(`..${path.sep}`) && relative !== '..' && !path.isAbsolute(relative))) {
    throw new Error('Output must be outside the notes library');
  }
  const notes = collect(input);
  if (!notes.length) throw new Error('No supported notes found');
  const md = createRenderer();
  const ids = new Map(notes.map((note, index) => [note.path, `note-${index + 1}`]));
  const owners = new Map();
  for (const note of notes) {
    if (!note.id) continue;
    if (!owners.has(note.id)) owners.set(note.id, []);
    owners.get(note.id).push(note.path);
  }
  const originalLink = md.renderer.rules.link_open || ((tokens, index, options, env, self) => self.renderToken(tokens, index, options));
  md.renderer.rules.link_open = (tokens, index, options, env, self) => {
    const token = tokens[index];
    const href = token.attrGet('href');
    if (href && /^simplenotes:/i.test(href)) {
      const id = noteIdFromLink(href);
      const matches = id ? owners.get(id) || [] : [];
      if (matches.length === 1) {
        token.attrSet('href', `#${ids.get(matches[0])}`);
      } else {
        // Keep authored label/formatting, but no executable custom URL remains.
        const reason = !id ? 'некорректная ссылка' : matches.length ? 'неоднозначная ссылка' : 'заметка не найдена';
        token.tag = 'span';
        token.attrs = (token.attrs || []).filter(([name]) => name !== 'href');
        token.attrSet('class', 'unresolved-note-link');
        token.attrSet('title', reason);
        const closingIndex = tokens.findIndex((child, i) => i > index && child.type === 'link_close');
        if (closingIndex !== -1) {
          tokens[closingIndex].tag = 'span';
          tokens[closingIndex].meta = {unresolvedNoteReason: reason};
        }
      }
      return originalLink(tokens, index, options, env, self);
    }
    if (href && !/^[a-z][a-z\d+.-]*:|^\/\//i.test(href)) {
      try {
        const target = path.posix.normalize(path.posix.join(path.posix.dirname(env.source), decodeURIComponent(href.split('#')[0])));
        if (ids.has(target)) token.attrSet('href', `#${ids.get(target)}`);
      } catch { /* Malformed URI stays a normal Markdown link. */ }
    }
    return originalLink(tokens, index, options, env, self);
  };
  md.renderer.rules.link_close = (tokens, index, options, env, self) => {
    const reason = tokens[index].meta?.unresolvedNoteReason;
    return `${reason ? ` <small>(${escape(reason)})</small>` : ''}${self.renderToken(tokens, index, options)}`;
  };
  const toc = notes.map(note => `<li><a href="#${ids.get(note.path)}">${escape(note.path)}</a></li>`).join('\n');
  const articles = notes.map(note => `<article id="${ids.get(note.path)}"><h2>${escape(note.title)}</h2><p class="path">${escape(note.path)}</p>${/\.txt$/i.test(note.path) ? `<pre>${escape(note.body)}</pre>` : md.render(note.body, {source: note.path})}</article>`).join('\n');
  const html = `<!doctype html>
<html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'self' 'unsafe-inline'; font-src data:; script-src 'self'; img-src 'none'; base-uri 'none'; form-action 'none'">
<title>SimpleNotes — каталог заметок</title><link rel="stylesheet" href="assets/katex.css"><link rel="stylesheet" href="assets/note-colors.css"><link rel="stylesheet" href="catalog.css"></head>
<body><header><h1>SimpleNotes — каталог заметок</h1><p>Заметок: ${notes.length}. Автономная копия; изменения здесь не сохраняются.</p>
<label for="search">Поиск по названию, папке и тексту</label><input id="search" type="search" placeholder="Введите слово или фразу"><p id="count" role="status"></p>
<nav aria-label="Оглавление"><ul>${toc}</ul></nav></header><main>${articles}</main>
<noscript>Для поиска включите JavaScript. Все заметки доступны ниже.</noscript><script src="catalog.js"></script></body></html>\n`;
  // Finish all parsing before creating an output directory.
  fs.mkdirSync(output);
  fs.mkdirSync(path.join(output, 'assets'));
  for (const name of assets) fs.copyFileSync(path.join(root, 'Resources', name), path.join(output, 'assets', name));
  for (const name of ['katex', 'markdown-it']) fs.copyFileSync(path.join(root, 'ThirdPartyLicenses', `${name}.txt`), path.join(output, 'assets', `${name}-LICENSE.txt`));
  for (const name of ['catalog.css', 'catalog.js']) fs.copyFileSync(path.join(root, 'scripts', 'export', name), path.join(output, name));
  fs.writeFileSync(path.join(output, 'index.html'), html);
  const manifest = {schemaVersion: 1, noteCount: notes.length, notes: notes.map(({path, title, sha256}) => ({path, title, sha256}))};
  fs.writeFileSync(path.join(output, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  return manifest;
}

if (require.main === module) {
  const args = process.argv.slice(2);
  if (args.length !== 2) {
    console.error('Usage: node scripts/export-notes.cjs INPUT_DIRECTORY NEW_OUTPUT_DIRECTORY');
    process.exitCode = 1;
  } else {
    try {
      const result = exportNotes(...args);
      console.log(`Exported ${result.noteCount} notes to ${path.resolve(args[1])}`);
      console.log('Open index.html; source checksums are in manifest.json');
    } catch (error) {
      console.error(`Export failed: ${error.message}`);
      process.exitCode = 1;
    }
  }
}
module.exports = {exportNotes, hasHeader, splitIdentity, noteIdFromLink};
