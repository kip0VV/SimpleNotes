'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const {spawnSync} = require('node:child_process');
const vm = require('node:vm');
const {exportNotes, hasHeader, splitIdentity, noteIdFromLink} = require('../scripts/export-notes.cjs');
const {matchesNote} = require('../scripts/export/catalog.js');

function fixture(t) {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'simplenotes-export-'));
  t.after(() => fs.rmSync(temp, {recursive: true, force: true}));
  const input = path.join(temp, 'notes');
  fs.mkdirSync(input);
  return {temp, input, output: path.join(temp, 'catalog')};
}

test('exports nested notes, legacy metadata, Markdown, math, colors and internal links', t => {
  const {input, output} = fixture(t);
  fs.mkdirSync(path.join(input, 'Учёба'));
  const original = 'Название\r\n29.11.2026 12:00\r\nТема — Учёба\r\n\r\n# Заголовок\r\n\r\n**Текст** $x^2$ [важно]{important}';
  fs.writeFileSync(path.join(input, 'Учёба', 'a.md'), original);
  fs.writeFileSync(path.join(input, 'start.md'), '[Перейти](Учёба/a.md)');
  const manifest = exportNotes(input, output);
  assert.equal(manifest.noteCount, 2);
  const note = manifest.notes.find(note => note.path === 'Учёба/a.md');
  assert.equal(note.title, 'Название');
  assert.equal(note.sha256, crypto.createHash('sha256').update(original).digest('hex'));
  assert.equal(fs.readFileSync(path.join(input, 'Учёба', 'a.md'), 'utf8'), original);
  const html = fs.readFileSync(path.join(output, 'index.html'), 'utf8');
  assert.match(html, /<strong>Текст<\/strong>/);
  assert.match(html, /class="katex"/);
  assert.match(html, /note-important/);
  assert.match(html, /href="#note-2">Перейти/);
  assert.doesNotMatch(html, /29\.11\.2026/);
  for (const asset of ['catalog.js', 'catalog.css', 'assets/katex.css', 'assets/note-colors.css', 'assets/katex-LICENSE.txt', 'assets/markdown-it-LICENSE.txt']) {
    assert.ok(fs.statSync(path.join(output, asset)).size > 0, asset);
  }
});

test('escapes raw HTML, hostile names and plaintext; blocks executable Markdown and remote images', t => {
  const {input, output} = fixture(t);
  fs.writeFileSync(path.join(input, '<attack>.md'), '<script>alert(1)</script>\n\n[bad](javascript:alert(1))\n\n![tracking](https://example.com/pixel)');
  fs.writeFileSync(path.join(input, 'literal.txt'), '**literal** <img src=x onerror=alert(1)>');
  exportNotes(input, output);
  const html = fs.readFileSync(path.join(output, 'index.html'), 'utf8');
  assert.doesNotMatch(html, /<script>alert|<img|href="javascript:|https:\/\/example.com\/pixel/);
  assert.match(html, /&lt;attack&gt;/);
  assert.match(html, /<pre>\*\*literal\*\* &lt;img/);
  assert.match(html, /Content-Security-Policy/);
});

test('does not traverse symlinks, hidden entries or app bundles; export is reproducible', t => {
  const {temp, input, output} = fixture(t);
  fs.writeFileSync(path.join(input, 'visible.md'), 'public');
  fs.writeFileSync(path.join(temp, 'secret.md'), 'private');
  fs.symlinkSync(path.join(temp, 'secret.md'), path.join(input, 'link.md'));
  fs.symlinkSync(temp, path.join(input, 'loop'));
  for (const name of ['.hidden', 'Ignored.app']) {
    fs.mkdirSync(path.join(input, name));
    fs.writeFileSync(path.join(input, name, 'secret.md'), 'private');
  }
  fs.writeFileSync(path.join(input, '.secret.md'), 'private');
  const first = exportNotes(input, output);
  assert.equal(first.noteCount, 1);
  const secondOutput = path.join(temp, 'second');
  exportNotes(input, secondOutput);
  for (const name of ['index.html', 'manifest.json']) {
    assert.deepEqual(fs.readFileSync(path.join(output, name)), fs.readFileSync(path.join(secondOutput, name)));
  }
});

test('rejects existing output, output inside library, empty libraries and invalid UTF-8', t => {
  const {input, output} = fixture(t);
  assert.throws(() => exportNotes(input, output), /No supported notes/);
  fs.writeFileSync(path.join(input, 'note.md'), 'keep');
  assert.throws(() => exportNotes(input, path.join(input, 'out')), /outside/);
  fs.symlinkSync(input, output);
  assert.throws(() => exportNotes(input, output), /already exists/);
  fs.unlinkSync(output);
  fs.writeFileSync(path.join(input, 'broken.md'), Buffer.from([0xff, 0xfe]));
  assert.throws(() => exportNotes(input, output), /encoded data/);
  assert.equal(fs.existsSync(output), false);
});

test('does not strip ordinary prose or invalid dates as metadata', () => {
  assert.equal(hasHeader(['Title', '31.02.2026 12:00', 'Тема — Учёба', 'body']), false);
  assert.equal(hasHeader(['Title', '29.02.2024 12:00', 'Тема — Учёба', 'body']), true);
  assert.equal(hasHeader(['Title', '29.11.2026 24:00', 'Тема — Учёба', 'body']), false);
  assert.equal(hasHeader(['Title', 'ordinary prose', 'Тема — Учёба', 'body']), false);
});

test('search normalizes case, spaces and Unicode; browser input hides notes and TOC together', () => {
  assert.ok(matchesNote('Учёба\nСЛОЖНАЯ   тема', 'сложная тема'));
  assert.ok(matchesNote('ё', 'е\u0308'));
  assert.equal(matchesNote('Алгебра', 'геометрия'), false);
  const articles = [{textContent: 'Алгебра', hidden: false}, {textContent: 'Геометрия', hidden: false}];
  const links = [{hidden: false}, {hidden: false}];
  let onInput;
  const search = {value: '', addEventListener(event, callback) { assert.equal(event, 'input'); onInput = callback; }};
  const count = {textContent: ''};
  const document = {
    getElementById: id => id === 'search' ? search : count,
    querySelectorAll: selector => selector === 'main article' ? articles : links,
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../scripts/export/catalog.js'), 'utf8'), {document});
  assert.equal(count.textContent, 'Найдено: 2 из 2');
  search.value = 'алгебра'; onInput();
  assert.equal(articles[1].hidden, true);
  assert.equal(links[1].hidden, true);
  assert.equal(count.textContent, 'Найдено: 1 из 2');
  search.value = ''; onInput();
  assert.equal(articles[1].hidden, false);
});

test('CLI produces an artifact and reports misuse with a failing exit status', t => {
  const {input, output} = fixture(t);
  fs.writeFileSync(path.join(input, 'note.md'), '# CLI');
  const cli = path.join(__dirname, '../scripts/export-notes.cjs');
  const result = spawnSync(process.execPath, [cli, input, output], {encoding: 'utf8'});
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Exported 1 notes/);
  assert.equal(JSON.parse(fs.readFileSync(path.join(output, 'manifest.json'))).noteCount, 1);
  const failure = spawnSync(process.execPath, [cli, input, output], {encoding: 'utf8'});
  assert.notEqual(failure.status, 0);
  assert.match(failure.stderr, /already exists/);
  assert.notEqual(spawnSync(process.execPath, [cli]).status, 0);
});


const uuid = '11111111-2222-4333-8444-555555555555';
const other = 'AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE';
const marker = id => `<!-- simplenotes:id=${id} -->`;
const link = id => `simplenotes://note-id?id=${id}`;

test('portable identity strips exactly the reserved trailing marker and separator', () => {
  for (const body of ['', 'текст', 'текст\n', 'строка\r\n', 'text\n```\nexample\n```']) {
    const newline = body.includes('\r\n') ? '\r\n' : '\n';
    const raw = `${body}${newline}${marker(other.toLowerCase())}${newline}`;
    assert.deepEqual(splitIdentity(raw), {body, id: other});
  }
  assert.deepEqual(splitIdentity(marker(uuid)), {body: '', id: uuid.toUpperCase()});
  for (const raw of [
    `\`\`\`md\n${marker(uuid)}`, `~~~\n${marker(uuid)}\n~~~`,
    `   \`\`\`md\n${marker(uuid)}`, `    ${marker(uuid)}`,
    `${marker(uuid)}\n\n`, `${marker(uuid)}\nbody`,
    `${marker(uuid)}\n${marker(other)}`, `${marker(uuid)} \n`,
    '<!-- simplenotes:id=bad -->', `${marker(uuid)}\r`,
    `> ${marker(uuid)}`, `\`${marker(uuid)}\``,
  ]) assert.deepEqual(splitIdentity(raw), {body: raw, id: null}, raw);
  const body = `~~~\n${marker(uuid)}\n~~~`;
  assert.deepEqual(splitIdentity(`${body}\n${marker(other)}`), {body, id: other});
});

test('paired board metadata is hidden without removing prose, authored markers, or source bytes', t => {
  const type = '<!-- simplenotes:type=board -->';
  for (const body of ['', 'Название\n29.11.2026 12:00\nТема — Учёба\n', 'ordinary prose', 'строка\r\n']) {
    const newline = body.includes('\r\n') ? '\r\n' : '\n';
    const raw = [body, type, marker(uuid), ''].join(newline);
    assert.deepEqual(splitIdentity(raw), {body, id: uuid});
  }
  for (const raw of [type, `${type}\n\n${marker(other)}\n`, `\`\`\`md\n${type}\n${marker(other)}`, `${type}\n${marker(uuid)}\n${marker(other)}`]) {
    const expected = raw === `${type}\n\n${marker(other)}\n` ? {body: `${type}\n`, id: other} : {body: raw, id: null};
    assert.deepEqual(splitIdentity(raw), expected);
  }
  const authored = `\`\`\`md\n${type}\n${marker(other)}\n\`\`\``;
  assert.deepEqual(splitIdentity(`${authored}\n${type}\n${marker(uuid)}`), {body: authored, id: uuid});
  const {input, output} = fixture(t);
  const raw = `Visible external prose\n${type}\n${marker(uuid)}\n`;
  fs.writeFileSync(path.join(input, 'board.md'), raw);
  fs.writeFileSync(path.join(input, 'source.md'), `[Board](${link(uuid)})\n\n${authored}`);
  exportNotes(input, output);
  const html = fs.readFileSync(path.join(output, 'index.html'), 'utf8');
  assert.match(html, /Visible external prose/);
  assert.match(html, /href="#note-1">Board/);
  assert.equal((html.match(/simplenotes:type=board/g) || []).length, 1);
  assert.equal(fs.readFileSync(path.join(input, 'board.md'), 'utf8'), raw);
});

test('portable link route rejects path, fragments, credentials, duplicate or invalid parameters', () => {
  assert.equal(noteIdFromLink(link(other.toLowerCase())), other);
  for (const href of [
    `simplenotes://note-id/?id=${uuid}`, `${link(uuid)}#x`,
    `simplenotes://user@note-id?id=${uuid}`, `simplenotes://note-id:1?id=${uuid}`,
    `${link(uuid)}&id=${other}`, `${link(uuid)}&x=1`, `${link(uuid)}&`,
    `simplenotes://note-id?ID=${uuid}`, 'simplenotes://note-id?id=%ZZ',
    'simplenotes://note-id?id=bad', `https://note-id?id=${uuid}`,
  ]) assert.equal(noteIdFromLink(href), null, href);
});

test('catalog resolves unique portable IDs after renames, safely marks absent/conflicting links, and preserves text', t => {
  const {input, output} = fixture(t);
  fs.mkdirSync(path.join(input, 'folder'));
  const target = `# Цель\r\n\r\nСодержание\r\n${marker(uuid)}\r\n`;
  fs.writeFileSync(path.join(input, 'folder', 'new name.md'), target);
  const duplicate = '55555555-2222-4333-8444-555555555555';
  fs.writeFileSync(path.join(input, 'a.md'), `one\n${marker(duplicate)}\n`);
  fs.writeFileSync(path.join(input, 'b.txt'), `two\n${marker(duplicate)}\n`);
  fs.writeFileSync(path.join(input, 'source.md'), [
    `[**Цель**](${link(uuid)})`, `[Утерянная](${link(other)})`,
    `[Дублированная](${link(duplicate)})`, `[Некорректная](${link(uuid)}&id=${other})`,
    `[Старый маршрут](simplenotes://note?path=a.md)`, '[Обычная](folder/new%20name.md)',
    '[Внешняя](https://example.com)', `\`[пример](${link(uuid)})\``,
    '```md', marker(other), '```',
  ].join('\n\n'));
  const manifest = exportNotes(input, output);
  const html = fs.readFileSync(path.join(output, 'index.html'), 'utf8');
  assert.match(html, /href="#note-3"><strong>Цель<\/strong><\/a>/);
  assert.match(html, /href="#note-3">Обычная<\/a>/);
  assert.match(html, /<span[^>]*>Утерянная <small>\(заметка не найдена\)<\/small><\/span>/);
  assert.match(html, /<span[^>]*>Дублированная <small>\(неоднозначная ссылка\)<\/small><\/span>/);
  assert.match(html, /<span[^>]*>Некорректная <small>\(некорректная ссылка\)<\/small><\/span>/);
  assert.match(html, /<span[^>]*>Старый маршрут <small>\(некорректная ссылка\)<\/small><\/span>/);
  assert.match(html, /href="https:\/\/example.com">Внешняя/);
  assert.doesNotMatch(html, /href="simplenotes:/i);
  assert.match(html, /<code>\[пример\]\(simplenotes:/);
  assert.match(html, /&lt;!-- simplenotes:id=AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE --&gt;/);
  assert.doesNotMatch(html, /simplenotes:id=11111111|simplenotes:id=55555555/);
  assert.match(html, /<pre>two<\/pre>/);
  assert.equal(fs.readFileSync(path.join(input, 'folder', 'new name.md'), 'utf8'), target);
  assert.equal(manifest.notes.find(note => note.path === 'folder/new name.md').sha256,
    crypto.createHash('sha256').update(target).digest('hex'));
});
