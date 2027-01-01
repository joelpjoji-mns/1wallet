// Lets `node --test` import the real app modules, which normally need Vite:
// - compiles `.tsx`/`.ts` with the Oxc transform Vite itself uses,
// - resolves the app's extensionless relative imports,
// - supplies `import.meta.env`,
// - redirects `firebase/*` to `fakeFirebase.ts`.
//
// Plain `.mjs` on purpose: everything else under `src/` is type-checked for
// the browser, and Node types would leak into that check.

import { existsSync, readFileSync } from 'node:fs';
import { createRequire, registerHooks } from 'node:module';
import { fileURLToPath } from 'node:url';
import { JSDOM } from 'jsdom';

const { transformSync } = createRequire(createRequire(import.meta.url).resolve('vite'))(
  'rolldown/experimental',
);
const SRC = new URL('../../', import.meta.url).href;
const FAKE_FIREBASE = new URL('./fakeFirebase.ts', import.meta.url).href;

/** Obviously fake values, so nothing could reach a real project. */
const TEST_ENV = {
  VITE_FIREBASE_API_KEY: 'test-key',
  VITE_FIREBASE_AUTH_DOMAIN: 'test.invalid',
  VITE_FIREBASE_PROJECT_ID: 'test-project',
  VITE_FIREBASE_APP_ID: 'test-app',
  VITE_ACCOUNT_DELETION_BASE_URL: 'https://deletion.test.invalid/',
};

function installModuleHooks(env) {
  registerHooks({
    resolve(specifier, context, nextResolve) {
      if (specifier.startsWith('firebase/')) return { url: FAKE_FIREBASE, shortCircuit: true };
      if (/^\.\.?\//.test(specifier) && context.parentURL?.startsWith(SRC)) {
        const base = new URL(specifier, context.parentURL).href;
        for (const extension of ['.ts', '.tsx']) {
          if (existsSync(fileURLToPath(base + extension))) {
            return { url: base + extension, shortCircuit: true };
          }
        }
      }
      return nextResolve(specifier, context);
    },
    load(url, context, nextLoad) {
      const isAppModule = url.startsWith(SRC) && /\.tsx?$/.test(url) && !url.endsWith('.test.ts');
      if (!isAppModule) return nextLoad(url, context);
      const path = fileURLToPath(url);
      const { code, errors } = transformSync(path, readFileSync(path, 'utf8'), {
        jsx: { runtime: 'automatic', development: false },
      });
      if (errors.length > 0) throw new Error(`Could not compile ${path}: ${errors[0].message}`);
      const source = code.includes('import.meta.env')
        ? `import.meta.env = ${JSON.stringify(env)}; ${code}`
        : code;
      return { format: 'module', source, shortCircuit: true };
    },
  });
}

function setGlobal(name, value) {
  Object.defineProperty(globalThis, name, { value, configurable: true, writable: true });
}

// A full macrotask runs after every queued microtask, so a few turns drain any
// chain of already-resolved promises without waiting on the clock.
const nextTurn = setImmediate;
async function drain() {
  for (let i = 0; i < 4; i++) await new Promise((resolve) => nextTurn(resolve));
}

/**
 * Installs the module hooks and a jsdom window, and returns helpers for
 * rendering and driving the real components. Call once at the top of a test
 * file: Node runs each file in its own process.
 */
export async function startApp({ env = TEST_ENV } = {}) {
  installModuleHooks(env);
  const dom = new JSDOM('<!doctype html><html><body></body></html>', { url: 'http://localhost/' });
  const { window } = dom;
  let online = true;
  Object.defineProperty(window.navigator, 'onLine', { configurable: true, get: () => online });
  // jsdom reports prerender, which the app treats as a hidden tab.
  Object.defineProperty(window.document, 'visibilityState', { configurable: true, get: () => 'visible' });
  for (const name of ['document', 'navigator', 'HTMLElement', 'localStorage']) {
    setGlobal(name, window[name]);
  }
  setGlobal('window', window);
  setGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  setGlobal('fetch', async () => {
    throw new Error('Tests must not use the network.');
  });

  const { createElement, act } = await import('react');
  const { createRoot } = await import('react-dom/client');
  const firebase = await import('./fakeFirebase.ts');

  let root = null;
  let confirmAnswer = false;
  const confirmMessages = [];
  window.confirm = (message) => {
    confirmMessages.push(message);
    return confirmAnswer;
  };

  /** Applies `action`, then lets React and all resolved promises settle. */
  const settle = (action) =>
    act(async () => {
      await action?.();
      await drain();
    });

  const all = (selector) => [...window.document.querySelectorAll(selector)];
  const textOf = (element) => element.textContent.replace(/\s+/g, ' ').trim();
  const nameOf = (element) => element.getAttribute('aria-label') ?? textOf(element);
  const only = (matches, what) => {
    if (matches.length !== 1) {
      throw new Error(`Expected one ${what}, found ${matches.length} in: ${textOf(window.document.body)}`);
    }
    return matches[0];
  };

  const app = {
    window,
    firebase,
    fake: firebase.fake,
    settle,
    confirmMessages,
    answerConfirm: (answer) => {
      confirmAnswer = answer;
    },

    async render(component, props) {
      await app.unmount();
      const container = window.document.body.appendChild(window.document.createElement('div'));
      root = createRoot(container);
      await settle(() => root.render(createElement(component, props)));
    },
    async unmount() {
      if (!root) return;
      const mounted = root;
      root = null;
      await settle(() => mounted.unmount());
      window.document.body.replaceChildren();
    },
    /** Unmounts and clears every piece of state a test could leave behind. */
    async reset() {
      await app.unmount();
      firebase.fake.reset();
      window.localStorage.clear();
      confirmMessages.length = 0;
      confirmAnswer = false;
      online = true;
    },

    text: () => textOf(window.document.body),
    texts: (selector) => all(selector).map(textOf),
    alerts: () => all('[role="alert"]').map(textOf),
    dialog: () => {
      const dialog = window.document.querySelector('[role="dialog"]');
      if (!dialog) return null;
      const title = window.document.getElementById(dialog.getAttribute('aria-labelledby'));
      return { title: title && textOf(title), modal: dialog.getAttribute('aria-modal') };
    },
    find: (selector) => only(all(selector), selector),
    /** The button whose accessible name matches `name` exactly, or the pattern. */
    button: (name) =>
      only(
        all('button').filter((b) => (name instanceof RegExp ? name.test(nameOf(b)) : nameOf(b) === name)),
        `button "${name}"`,
      ),
    hasButton: (name) => all('button').some((b) => nameOf(b) === name),
    /** The control labelled by the `<label>` whose caption is `caption`. */
    field: (caption) => {
      const label = only(
        all('label').filter((l) => textOf(l.querySelector('span') ?? l) === caption),
        `label "${caption}"`,
      );
      return label.control;
    },
    hasField: (caption) =>
      all('label').some((l) => textOf(l.querySelector('span') ?? l) === caption),

    click: (element) => settle(() => element.click()),
    async type(element, value) {
      const proto = Object.getPrototypeOf(element);
      await settle(() => {
        Object.getOwnPropertyDescriptor(proto, 'value').set.call(element, value);
        element.dispatchEvent(
          new window.Event(element.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true }),
        );
      });
    },
    press: (key) =>
      settle(() => window.dispatchEvent(new window.KeyboardEvent('keydown', { key, bubbles: true }))),
    async setOnline(value) {
      online = value;
      await settle(() => window.dispatchEvent(new window.Event(value ? 'online' : 'offline')));
    },

    async close() {
      await app.reset();
      window.close();
    },
  };
  return app;
}