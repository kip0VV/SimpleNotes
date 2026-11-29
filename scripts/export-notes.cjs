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
      const text = new TextDecoder('utf-8', {fatal: true}).decode(bytes).replace(/\r\n?/g, '\n');
      const lines = text.split('\n');
      const legacy = hasHeader(lines);
      notes.push({
        path: path.relative(input, file).split(path.sep).join('/'),
        title: legacy ? lines[0] : path.basename(entry.name, path.extname(entry.name)),
        body: legacy ? lines.slice(3).join('\n').trimStart() : text,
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
  const originalLink = md.renderer.rules.link_open || ((tokens, index, options, env, self) => self.renderToken(tokens, index, options));
  md.renderer.rules.link_open = (tokens, index, options, env, self) => {
    const token = tokens[index];
    const href = token.attrGet('href');
    if (href && !/^[a-z][a-z\d+.-]*:|^\/\//i.test(href)) {
      try {
        const target = path.posix.normalize(path.posix.join(path.posix.dirname(env.source), decodeURIComponent(href.split('#')[0])));
        if (ids.has(target)) token.attrSet('href', `#${ids.get(target)}`);
      } catch { /* Malformed URI stays a normal Markdown link. */ }
    }
    return originalLink(tokens, index, options, env, self);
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
module.exports = {exportNotes, hasHeader};
