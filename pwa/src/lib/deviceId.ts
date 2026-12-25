// Stable per-browser-profile device identifier, mirroring the role of
// `CloudSyncMetadata.deviceId` on the Flutter side (used as `lastWriterDeviceId`
// so peers can tell whether the latest cloud write came from this device).

const STORAGE_KEY = '1wallet:web-device-id';
const MIN_DEVICE_ID_LENGTH = 8;
const MAX_DEVICE_ID_LENGTH = 80;

let ephemeralDeviceId: string | null = null;

function randomId(): string {
  const raw =
    typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function'
      ? `web-${crypto.randomUUID()}`
      : `web-${Math.random().toString(36).slice(2)}${Date.now().toString(36)}`;
  return raw.slice(0, MAX_DEVICE_ID_LENGTH);
}

export function isValidDeviceId(value: string | null | undefined): value is string {
  return (
    typeof value === 'string' &&
    value.length >= MIN_DEVICE_ID_LENGTH &&
    value.length <= MAX_DEVICE_ID_LENGTH
  );
}

export function readOrCreateDeviceId(
  storage?: Pick<Storage, 'getItem' | 'setItem'> | null,
): string {
  const store =
    storage !== undefined
      ? storage
      : typeof localStorage !== 'undefined'
        ? localStorage
        : null;
  if (store) {
    try {
      const existing = store.getItem(STORAGE_KEY);
      if (isValidDeviceId(existing)) return existing;
      const created = randomId();
      store.setItem(STORAGE_KEY, created);
      return created;
    } catch {
      // Fall through to in-memory session-scoped fallback below.
    }
  }
  if (!ephemeralDeviceId) {
    ephemeralDeviceId = randomId();
  }
  return ephemeralDeviceId;
}

export function getDeviceId(): string {
  return readOrCreateDeviceId();
}
