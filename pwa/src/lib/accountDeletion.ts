const DEFAULT_BASE_URL = 'https://onewallet-mcp.vercel.app';

function newReceipt(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
}

/**
 * Same endpoint the Flutter app uses. The receipt is kept until deletion
 * succeeds because a retry must present the one the job was created with.
 */
export async function requestAccountDeletion(
  uid: string,
  idToken: string,
  storage: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> = localStorage,
  baseUrl: string = import.meta.env?.VITE_ACCOUNT_DELETION_BASE_URL || DEFAULT_BASE_URL,
): Promise<void> {
  const key = `onewallet.deletion.receipt.${uid}`;
  const receipt = storage.getItem(key) ?? newReceipt();
  storage.setItem(key, receipt);
  const response = await fetch(`${baseUrl.replace(/\/+$/, '')}/requestAccountDeletion`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${idToken}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ receipt }),
  });
  if (!response.ok) {
    throw new Error(`Account deletion failed (HTTP ${response.status}). Please try again.`);
  }
  storage.removeItem(key);
}
