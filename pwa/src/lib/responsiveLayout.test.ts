import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

test('all web grid minimums fit containers narrower than their preferred card width', () => {
  const root = fileURLToPath(new URL('../', import.meta.url));
  const offenders: string[] = [];
  function scan(directory: string) {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const path = join(directory, entry.name);
      if (entry.isDirectory()) scan(path);
      else if (/\.(css|tsx|html)$/.test(path) && !path.includes('.test.')) {
        if (/minmax\(\s*[1-9]\d*(?:\.\d+)?(?:px|rem|em)\b/.test(readFileSync(path, 'utf8'))) {
          offenders.push(path);
        }
      }
    }
  }
  scan(root);
  assert.deepEqual(offenders, [], 'Clamp preferred minimum widths with min(100%, width).');
});
