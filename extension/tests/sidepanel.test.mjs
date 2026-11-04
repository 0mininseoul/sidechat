import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// The panel script finds its parts by id; one renamed or missing in the page would stop the panel when it runs.
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const script = read('src/sidepanel.mjs');
const page = read('sidepanel.html');
const pageIds = new Set([...page.matchAll(/\bid="([^"]+)"/g)].map(match => match[1]));

test('every element the panel script looks up by id is in the page', () => {
  const wanted = new Set([...script.matchAll(/\$\('([^']+)'\)/g)].map(match => match[1]));
  assert.ok(wanted.size > 20);
  assert.deepEqual([...wanted].filter(id => !pageIds.has(id)), []);
});

test('the list has a status line for the next page, hidden until a page is on its way', () => {
  assert.match(page, /<p class="list-more" id="list-more" role="status" hidden>더 불러오는 중<\/p>/);
  assert.match(read('src/sidepanel.css'), /\.list-more \{/);
});
