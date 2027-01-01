// Needs its own process: the Firebase settings are read once, at import.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { startApp } from './testing/appHarness.mjs';

const app = await startApp({ env: {} });

test('config: a build without Firebase settings says so and offers no sign-in', async () => {
  await app.render((await import('../App.tsx')).default);
  assert.match(app.alerts().join(), /Firebase web configuration is missing/);
  assert.equal(app.hasButton('Continue with Google'), false);
  assert.deepEqual(app.fake.log, []);
  await app.close();
});