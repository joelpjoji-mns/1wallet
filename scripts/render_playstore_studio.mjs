import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const ROOT = process.cwd();
const OUT_DIR = path.join(ROOT, 'android/fastlane/metadata/android/en-US/images/promo_cards');
const CHROME = [
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
].find((p) => fs.existsSync(p));

if (!CHROME) {
  console.error('No Chrome/Edge binary found.');
  process.exit(1);
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.png': 'image/png',
  '.ttf': 'font/ttf',
  '.svg': 'image/svg+xml',
  '.css': 'text/css',
  '.js': 'text/javascript',
};

const server = http.createServer((req, res) => {
  const urlPath = decodeURIComponent((req.url || '/').split('?')[0]);
  const safePath = path.normalize(urlPath).replace(/^(\.\.[/\\])+/, '');
  const fullPath = path.join(ROOT, safePath);
  if (!fs.existsSync(fullPath) || fs.statSync(fullPath).isDirectory()) {
    res.writeHead(404);
    res.end('Not found');
    return;
  }
  const ext = path.extname(fullPath).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Cache-Control': 'no-store',
  });
  fs.createReadStream(fullPath).pipe(res);
});

fs.mkdirSync(OUT_DIR, { recursive: true });

await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const { port } = server.address();
const baseUrl = `http://127.0.0.1:${port}/scripts/playstore_studio.html`;
console.log(`Play Store Studio serving at ${baseUrl} via ${path.basename(CHROME)}`);

const only = process.argv.slice(2).map(Number).filter((n) => n >= 1 && n <= 8);
const cards = only.length ? only : [1, 2, 3, 4, 5, 6, 7, 8];
const tmpProfile = fs.mkdtempSync(path.join(os.tmpdir(), '1w-chrome-'));

try {
  for (const idx of cards) {
    const outFile = path.join(OUT_DIR, `playstore_promo_${idx}.png`);
    const url = `${baseUrl}?card=${idx}`;
    console.log(`Rendering card ${idx} -> ${path.basename(outFile)}...`);
    await execFileAsync(
      CHROME,
      [
        '--headless=new',
        '--no-sandbox',
        '--disable-gpu',
        '--hide-scrollbars',
        '--force-device-scale-factor=1',
        `--user-data-dir=${tmpProfile}`,
        '--window-size=1280,2856',
        '--virtual-time-budget=2000',
        `--screenshot=${outFile}`,
        url,
      ],
      { timeout: 30000 },
    );
  }
  console.log('Done! All Play Store cards rendered at 1280x2856.');
} finally {
  server.close();
  fs.rmSync(tmpProfile, { recursive: true, force: true });
}
