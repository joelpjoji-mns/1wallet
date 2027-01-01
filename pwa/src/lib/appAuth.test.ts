import assert from 'node:assert/strict';
import { after, beforeEach, mock, test } from 'node:test';

import { startApp } from './testing/appHarness.mjs';
import { makeAccount, makeSnapshot } from './testing/fixtures.ts';

const app = await startApp();
const { fake, firebase } = app;
await import('../Workspace.tsx');
await import('../pages/HomePage.tsx');
const App = (await import('../App.tsx')).default;
const { writeWallet } = await import('./testing/cloudWallet.ts');

beforeEach(() => app.reset());
after(() => app.close());

test('sign-in: shows no screen before the session is known, then the sign-in button', async () => {
  await app.render(App);
  assert.equal(app.text(), 'Loading...');
  await app.settle(() => fake.signInAs(null));
  assert.equal(app.button('Continue with Google').disabled, false);
  assert.deepEqual(fake.log, [], 'a signed-out visitor must not read the database');
});

test('sign-in: a failed popup explains itself and lets the user try again', async () => {
  const logged = mock.method(console, 'error', () => {});
  await app.render(App);
  await app.settle(() => fake.signInAs(null));
  let reject!: (error: Error) => void;
  fake.before = () => new Promise<void>((_, fail) => (reject = fail));
  await app.click(app.button('Continue with Google'));
  assert.equal(app.button('Signing in…').disabled, true);
  await app.settle(() => reject(new Error('auth/popup-closed-by-user')));
  assert.match(app.text(), /Sign-in was cancelled or failed. Please try again./);
  assert.doesNotMatch(app.text(), /popup-closed/);
  assert.equal(app.button('Continue with Google').disabled, false);
  logged.mock.restore();
});

test('sign-in: an authentication error is shown instead of an endless loading screen', async () => {
  await app.render(App);
  await app.settle(() => fake.failAuth(new Error('Synthetic auth outage')));
  assert.match(app.text(), /Synthetic auth outage/);
  assert.ok(app.hasButton('Continue with Google'));
});

test('sign-in: switching user and signing out leave nothing of the previous wallet on screen', async () => {
  const walletNamed = (name: string) => makeSnapshot({
    accounts: [makeAccount({ id: name, type: 'bank', openingBalance: { amountMinor: name.length * 100_00, currency: 'USD' } })],
  });
  await writeWallet('a', walletNamed('aaa'));
  await writeWallet('b', walletNamed('bbbbb'));
  await app.render(App);
  await app.settle(() => fake.signInAs(firebase.fakeUser('a')));
  assert.match(app.text(), /User a/);
  assert.match(app.text(), /\$300\.00/);
  await app.settle(() => fake.signInAs(firebase.fakeUser('b')));
  assert.match(app.text(), /\$500\.00/);
  assert.doesNotMatch(app.text(), /User a|\$300\.00/);
  await app.click(app.find('.sidebar [aria-label="Sign out"]'));
  assert.ok(app.hasButton('Continue with Google'));
  assert.doesNotMatch(app.text(), /User b|\$/);
});