// In-memory stand-in for the parts of `firebase/app`, `firebase/auth` and
// `firebase/firestore` the web app uses. `appHarness.mjs` redirects those
// three imports here, so the real `walletSync.ts`, `WalletDataContext.tsx`
// and pages run unmodified without a network or a Firebase project.

type Data = Record<string, unknown>;

interface Ref {
  path: string;
  id: string;
}

interface Query extends Ref {
  orderField?: string;
}

interface Listener {
  path: string;
  next: (snap: unknown) => void;
  error?: (error: Error) => void;
}

export interface FakeUser {
  uid: string;
  email: string | null;
  displayName: string | null;
  getIdToken: (force?: boolean) => Promise<string>;
}

export type Operation = 'getDoc' | 'getDocs' | 'count' | 'transaction' | 'commit' | 'signIn' | 'reauthenticate';

const docs = new Map<string, Data>();
const listeners = new Set<Listener>();
const authListeners = new Set<{ next: (user: FakeUser | null) => void; error: (e: Error) => void }>();
let currentUser: FakeUser | null = null;
let clock = 0;

export class Timestamp {
  readonly seconds: number;
  readonly nanoseconds: number;

  constructor(seconds: number, nanoseconds: number) {
    this.seconds = seconds;
    this.nanoseconds = nanoseconds;
  }

  /** Strictly increasing by one microsecond, so every write has its own token. */
  static now(): Timestamp {
    clock += 1;
    return new Timestamp(1_770_000_000, clock * 1000);
  }

  toMillis(): number {
    return this.seconds * 1000 + Math.floor(this.nanoseconds / 1e6);
  }

  toDate(): Date {
    return new Date(this.toMillis());
  }
}

export class Bytes {
  private readonly value: Uint8Array;

  constructor(value: Uint8Array) {
    this.value = value;
  }

  static fromUint8Array(value: Uint8Array): Bytes {
    return new Bytes(value.slice());
  }

  toUint8Array(): Uint8Array {
    return this.value.slice();
  }
}

/** Test controls. Nothing in the app imports this. */
export const fake = {
  /** Every operation in order, such as `getDoc users/a`. */
  log: [] as string[],
  /** Runs before each operation. Throw to fail it, or return a promise to hold it. */
  before: null as ((op: Operation, path: string) => void | Promise<void>) | null,

  reset(): void {
    docs.clear();
    listeners.clear();
    authListeners.clear();
    currentUser = null;
    clock = 0;
    fake.log.length = 0;
    fake.before = null;
  },

  /** Writes documents as another client would and notifies listeners. */
  write(changes: Record<string, Data | null>): void {
    for (const [path, data] of Object.entries(changes)) {
      if (data === null) docs.delete(path);
      else docs.set(path, data);
    }
    Object.keys(changes).forEach(notify);
  },

  read(path: string): Data | undefined {
    return docs.get(path);
  },

  /** Ids of the documents directly inside `collectionPath`, sorted. */
  ids(collectionPath: string): string[] {
    return childPaths(collectionPath).map((path) => path.slice(collectionPath.length + 1)).sort();
  },

  commits(): number {
    return fake.log.filter((entry) => entry.startsWith('commit')).length;
  },

  listenerPaths(): string[] {
    return [...listeners].map((listener) => listener.path).sort();
  },

  failListener(path: string, error: Error): void {
    for (const listener of listeners) if (listener.path === path) listener.error?.(error);
  },

  signInAs(user: FakeUser | null): void {
    currentUser = user;
    for (const listener of authListeners) listener.next(user);
  },

  failAuth(error: Error): void {
    for (const listener of authListeners) listener.error(error);
  },
};

export function fakeUser(uid: string, overrides: Partial<FakeUser> = {}): FakeUser {
  return {
    uid,
    email: `${uid}@example.test`,
    displayName: `User ${uid}`,
    getIdToken: async () => `token-${uid}`,
    ...overrides,
  };
}

async function run(op: Operation, path: string): Promise<void> {
  fake.log.push(`${op} ${path}`);
  await fake.before?.(op, path);
}

function childPaths(collectionPath: string): string[] {
  const depth = collectionPath.split('/').length + 1;
  return [...docs.keys()].filter(
    (path) => path.startsWith(`${collectionPath}/`) && path.split('/').length === depth,
  );
}

function snapshotOf(path: string) {
  const data = docs.get(path);
  return {
    id: path.slice(path.lastIndexOf('/') + 1),
    exists: () => data !== undefined,
    data: () => data,
    metadata: { hasPendingWrites: false },
  };
}

function notify(path: string): void {
  for (const listener of listeners) if (listener.path === path) listener.next(snapshotOf(path));
}

function refFor(segments: string[]): Ref {
  return { path: segments.join('/'), id: segments[segments.length - 1]! };
}

// firebase/firestore
export const getFirestore = () => ({});
export const collection = (_db: unknown, ...segments: string[]): Ref => refFor(segments);
export const doc = (_db: unknown, ...segments: string[]): Ref => refFor(segments);
export const orderBy = (orderField: string) => ({ orderField });
export const query = (ref: Ref, order: { orderField: string }): Query => ({ ...ref, ...order });

export async function getDocFromServer(ref: Ref) {
  await run('getDoc', ref.path);
  return snapshotOf(ref.path);
}

export async function getDocsFromServer(ref: Query) {
  await run('getDocs', ref.path);
  const field = ref.orderField;
  const found = childPaths(ref.path)
    .map(snapshotOf)
    // Firestore leaves out documents that do not have the ordered field.
    .filter((snap) => field === undefined || snap.data()![field] !== undefined);
  if (field !== undefined) {
    found.sort((a, b) => Number(a.data()![field]) - Number(b.data()![field]));
  }
  return { docs: found, empty: found.length === 0 };
}

export async function getCountFromServer(ref: Ref) {
  await run('count', ref.path);
  return { data: () => ({ count: childPaths(ref.path).length }) };
}

export async function runTransaction<T>(
  _db: unknown,
  body: (transaction: {
    get: (ref: Ref) => Promise<ReturnType<typeof snapshotOf>>;
    set: (ref: Ref, data: Data) => void;
    delete: (ref: Ref) => void;
  }) => Promise<T>,
): Promise<T> {
  await run('transaction', '');
  for (let attempt = 0; attempt < 5; attempt++) {
    const reads = new Map<string, Data | undefined>();
    const writes = new Map<string, Data | null>();
    const result = await body({
      get: async (ref) => {
        reads.set(ref.path, docs.get(ref.path));
        return snapshotOf(ref.path);
      },
      set: (ref, data) => void writes.set(ref.path, data),
      delete: (ref) => void writes.set(ref.path, null),
    });
    await run('commit', [...writes.keys()].join(' '));
    // Like Firestore, re-run the body when a document it read has changed.
    if ([...reads].some(([path, seen]) => docs.get(path) !== seen)) continue;
    fake.write(Object.fromEntries(writes));
    return result;
  }
  throw new Error('failed-precondition: too much contention');
}

export function onSnapshot(
  ref: Ref,
  next: (snap: unknown) => void,
  error?: (error: Error) => void,
): () => void {
  const listener: Listener = { path: ref.path, next, error };
  listeners.add(listener);
  queueMicrotask(() => {
    if (listeners.has(listener)) next(snapshotOf(ref.path));
  });
  return () => void listeners.delete(listener);
}

// firebase/app and firebase/auth
export const initializeApp = (config: unknown) => ({ config });
export const getAuth = () => ({});
export class GoogleAuthProvider {
  readonly providerId = 'google.com';
}

export function onAuthStateChanged(
  _auth: unknown,
  next: (user: FakeUser | null) => void,
  error: (e: Error) => void,
): () => void {
  const listener = { next, error };
  authListeners.add(listener);
  return () => void authListeners.delete(listener);
}

export async function signOut(): Promise<void> {
  fake.log.push('signOut');
  fake.signInAs(null);
}

export async function signInWithPopup(): Promise<void> {
  await run('signIn', '');
}

export async function reauthenticateWithPopup(): Promise<void> {
  await run('reauthenticate', currentUser?.uid ?? '');
}