#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

function readPubspecVersion() {
  const pubspecPath = path.join(repoRoot, 'pubspec.yaml');
  const pubspecContent = fs.readFileSync(pubspecPath, 'utf8');
  const match = pubspecContent.match(/^version:\s*([^\s+]+)\+(\d+)/m);
  if (!match) {
    throw new Error('Could not parse version from pubspec.yaml');
  }
  return {
    versionName: match[1],
    versionCode: match[2],
  };
}

// Index of the last character of a Dart comment starting at `i`, or -1 when none starts there.
// Scanners skip comments so an apostrophe in `// Don't ...` is not read as an opening quote.
function dartCommentEnd(source, i) {
  if (source[i] !== '/') return -1;
  if (source[i + 1] === '/') {
    const end = source.indexOf('\n', i);
    return end === -1 ? source.length - 1 : end;
  }
  if (source[i + 1] === '*') {
    const end = source.indexOf('*/', i + 2);
    return end === -1 ? source.length - 1 : end + 1;
  }
  return -1;
}

function extractBracketedList(source, fieldName) {
  const fieldPattern = new RegExp(`\\b${fieldName}\\s*:`);
  const match = fieldPattern.exec(source);
  if (!match) return [];
  const listStart = source.indexOf('[', match.index + match[0].length);
  if (listStart === -1) return [];

  let depth = 0;
  let quote = null;
  let listEnd = -1;
  for (let i = listStart; i < source.length; i++) {
    const ch = source[i];
    if (quote) {
      if (ch === '\\') {
        i++;
        continue;
      }
      if (ch === quote) quote = null;
      continue;
    }
    const commentEnd = dartCommentEnd(source, i);
    if (commentEnd !== -1) {
      i = commentEnd;
      continue;
    }
    if (ch === "'" || ch === '"') {
      quote = ch;
    } else if (ch === '[') {
      depth++;
    } else if (ch === ']') {
      depth--;
      if (depth === 0) {
        listEnd = i;
        break;
      }
    }
  }
  if (listEnd === -1) return [];

  const raw = source.slice(listStart + 1, listEnd);
  const items = [];
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    const commentEnd = dartCommentEnd(raw, i);
    if (commentEnd !== -1) {
      i = commentEnd;
      continue;
    }
    if (ch === "'" || ch === '"') {
      const q = ch;
      let val = '';
      i++;
      while (i < raw.length) {
        if (raw[i] === '\\' && i + 1 < raw.length) {
          val += raw[i + 1];
          i += 2;
          continue;
        }
        if (raw[i] === q) break;
        val += raw[i];
        i++;
      }
      const trimmed = val.trim();
      if (trimmed.length > 0) items.push(trimmed);
    }
  }
  return items;
}

function extractBalancedReleaseBlock(source, startIndex) {
  const openParen = source.indexOf('(', startIndex);
  if (openParen === -1) return '';
  let depth = 0;
  let quote = null;
  for (let i = openParen; i < source.length; i++) {
    const ch = source[i];
    if (quote) {
      if (ch === '\\') {
        i++;
        continue;
      }
      if (ch === quote) quote = null;
      continue;
    }
    const commentEnd = dartCommentEnd(source, i);
    if (commentEnd !== -1) {
      i = commentEnd;
      continue;
    }
    if (ch === "'" || ch === '"') {
      quote = ch;
    } else if (ch === '(') {
      depth++;
    } else if (ch === ')') {
      depth--;
      if (depth === 0) return source.slice(startIndex, i + 1);
    }
  }
  return source.slice(startIndex);
}

function extractChangelogFromDart(versionName) {
  const providerPath = path.join(
    repoRoot,
    'lib',
    'src',
    'features',
    'updates',
    'app_update_provider.dart',
  );
  if (!fs.existsSync(providerPath)) return null;

  const content = fs.readFileSync(providerPath, 'utf8');
  const historyStart = content.indexOf('kBuiltInReleaseHistory = [');
  if (historyStart === -1) return null;

  const historyTail = content.slice(historyStart);
  const needle = `AppUpdateRelease(`;
  let cursor = 0;
  let firstBlock = '';
  let matchedBlock = '';

  while (true) {
    const idx = historyTail.indexOf(needle, cursor);
    if (idx === -1) break;
    const block = extractBalancedReleaseBlock(historyTail, idx);
    if (!firstBlock) firstBlock = block;
    if (block.includes(`versionName: '${versionName}'`) || block.includes(`versionName: "${versionName}"`)) {
      matchedBlock = block;
      break;
    }
    cursor = idx + Math.max(needle.length, block.length);
  }

  if (!matchedBlock) {
    throw new Error(
      `Missing release notes in kBuiltInReleaseHistory for version ${versionName}.`,
    );
  }
  const releaseChunk = matchedBlock;

  const features = extractBracketedList(releaseChunk, 'newFeatures');
  const fixes = extractBracketedList(releaseChunk, 'bugFixes');
  const notes = extractBracketedList(releaseChunk, 'notes');

  const allItems = [...features, ...fixes, ...notes];
  return allItems.length > 0 ? allItems : null;
}

function extractFromGit() {
  try {
    const raw = execSync('git log -n 10 --oneline', { cwd: repoRoot, encoding: 'utf8' });
    const lines = raw
      .split('\n')
      .map((l) => l.trim().replace(/^[a-f0-9]+\s+/, ''))
      .filter((l) => l.length > 0 && !l.startsWith('Merge'));

    const items = [];
    for (const line of lines) {
      const clean = line.replace(/^(feat|fix|perf|refactor|chore|style)\([^)]*\):\s*/i, '');
      items.push(clean.charAt(0).toUpperCase() + clean.slice(1));
    }
    return items;
  } catch {
    return [];
  }
}

function buildPlayStoreWhatsNew(items, maxChars = 500) {
  const lines = [];
  let currentLength = 0;

  for (const item of items) {
    const bullet = `- ${item.trim()}`;
    const addedLength = lines.length === 0 ? bullet.length : 1 + bullet.length; // +1 for newline

    if (currentLength + addedLength <= maxChars) {
      lines.push(bullet);
      currentLength += addedLength;
    } else {
      // If we cannot fit this item, stop adding
      break;
    }
  }

  if (lines.length === 0 && items.length > 0) {
    // If even the first item was too long, truncate it
    const first = truncateGraphemes(items[0].trim(), maxChars - 5) + '...';
    return `- ${first}`;
  }

  return lines.join('\n');
}

// Cuts between user-perceived characters so an emoji is never split into a lone surrogate (U+FFFD).
function truncateGraphemes(text, maxLength) {
  if (text.length <= maxLength) return text;
  let out = '';
  for (const { segment } of new Intl.Segmenter('en', { granularity: 'grapheme' }).segment(text)) {
    if (out.length + segment.length > maxLength) break;
    out += segment;
  }
  return out;
}

function main() {
  const { versionName, versionCode } = readPubspecVersion();
  console.log(`Configuring release notes for version ${versionName} (build ${versionCode})...`);

  let items = [];

  const envNotes = (process.env.RELEASE_NOTES || process.env.INPUT_RELEASE_NOTES || '').trim();
  if (envNotes) {
    console.log('Using release notes provided via environment / workflow input.');
    items = envNotes.split(/\r?\n/).map((l) => l.replace(/^[-*]\s*/, '').trim()).filter(Boolean);
  }

  if (items.length === 0) {
    console.log('Extracting release notes from app_update_provider.dart...');
    items = extractChangelogFromDart(versionName) || [];
  }

  if (items.length === 0) {
    console.log('Falling back to recent git commit messages...');
    items = extractFromGit();
  }

  if (items.length === 0) {
    items = [
      'Performance and visual polish improvements',
      'Stability enhancements and bug fixes across all platforms',
    ];
  }

  const whatsNewText = buildPlayStoreWhatsNew(items, 500);

  if (whatsNewText.length > 500) {
    throw new Error(`Google Play release notes exceed 500 characters (${whatsNewText.length} chars)`);
  }

  console.log(`Generated release notes (${whatsNewText.length} / 500 chars):\n${whatsNewText}\n`);

  // 1. Output for r0adkll/upload-google-play (distribution/whatsnew/whatsnew-en-US)
  const whatsNewDir = path.join(repoRoot, 'distribution', 'whatsnew');
  fs.mkdirSync(whatsNewDir, { recursive: true });
  const whatsNewFile = path.join(whatsNewDir, 'whatsnew-en-US');
  fs.writeFileSync(whatsNewFile, whatsNewText, 'utf8');
  console.log(`Wrote ${whatsNewFile}`);

  // 2. Output for Fastlane metadata
  const fastlaneChangelogDir = path.join(
    repoRoot,
    'android',
    'fastlane',
    'metadata',
    'android',
    'en-US',
    'changelogs',
  );
  fs.mkdirSync(fastlaneChangelogDir, { recursive: true });
  const versionedFastlaneFile = path.join(fastlaneChangelogDir, `${versionCode}.txt`);
  fs.writeFileSync(versionedFastlaneFile, whatsNewText, 'utf8');
  console.log(`Wrote ${versionedFastlaneFile}`);

  const defaultFastlaneFile = path.join(fastlaneChangelogDir, 'default.txt');
  fs.writeFileSync(defaultFastlaneFile, whatsNewText, 'utf8');
  console.log(`Wrote ${defaultFastlaneFile}`);
}

main();
