import { useState } from 'react';
import { reauthenticateWithPopup } from 'firebase/auth';
import { AlertTriangle, CheckCircle2, RefreshCw } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import { useWalletData } from '../context/WalletDataContext';
import { requestAccountDeletion } from '../lib/accountDeletion';
import { googleProvider } from '../lib/firebase';

function formatSyncTime(iso: string | null): string {
  if (!iso) return 'Never synced';
  const parsed = Date.parse(iso);
  if (Number.isNaN(parsed)) return 'Never synced';
  return new Date(parsed).toLocaleString(undefined, {
    dateStyle: 'medium',
    timeStyle: 'short',
  });
}

export function SettingsPage() {
  const { user } = useAuth();
  const {
    snapshot,
    phase,
    error,
    lastSyncedAt,
    isOnline,
    hasUnsyncedChanges,
    refresh,
  } = useWalletData();

  const isWorking = phase === 'loading' || phase === 'saving';
  const isFailed = phase === 'error' || phase === 'conflict' || !isOnline;

  const statusLabel = isWorking
    ? 'Syncing…'
    : isFailed
      ? 'Sync failed'
      : hasUnsyncedChanges
        ? 'Pending sync'
        : 'Synced';

  const { preferences } = snapshot;

  return (
    <div className="section-panel">
      <header className="section-header">
        <div>
          <h1>Settings</h1>
          <p>General preferences, wallet sync, and account details.</p>
        </div>
      </header>

      <div className="glass-card" style={{ marginBottom: 20 }}>
        <h3 style={{ fontSize: 16, fontWeight: 700, marginBottom: 12 }}>General</h3>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 180px), 1fr))', gap: 16 }}>
          <div>
            <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>Base currency</div>
            <div style={{ fontSize: 15, fontWeight: 700 }}>{(preferences.baseCurrency || 'USD').toUpperCase()}</div>
          </div>
          <div>
            <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>Display currency</div>
            <div style={{ fontSize: 15, fontWeight: 700 }}>{(preferences.displayCurrency || 'USD').toUpperCase()}</div>
          </div>
          <div>
            <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>Locale</div>
            <div style={{ fontSize: 15, fontWeight: 700 }}>{preferences.locale || 'en-US'}</div>
          </div>
        </div>
      </div>

      <div className="glass-card" style={{ marginBottom: 20 }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 16, flexWrap: 'wrap' }}>
          <div>
            <h3 style={{ fontSize: 16, fontWeight: 700, marginBottom: 6 }}>Cloud sync</h3>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 6 }}>
              {isFailed ? (
                <AlertTriangle size={18} color="var(--negative)" />
              ) : (
                <CheckCircle2 size={18} color={isWorking ? 'var(--primary)' : 'var(--positive)'} />
              )}
              <span style={{ fontWeight: 700 }}>{statusLabel}</span>
            </div>
            <p style={{ fontSize: 13, color: 'var(--text-muted)' }}>
              Last synced: {formatSyncTime(lastSyncedAt)}
            </p>
            {user?.email && (
              <p style={{ fontSize: 13, color: 'var(--text-muted)', marginTop: 4 }}>
                Account: {user.email}
              </p>
            )}
          </div>

          <button
            type="button"
            className="btn-primary"
            disabled={isWorking}
            onClick={() => void refresh()}
          >
            <RefreshCw size={16} className={isWorking ? 'spin' : undefined} />
            {isWorking ? 'Syncing…' : 'Sync now'}
          </button>
        </div>

        {(error || !isOnline) && (
          <div className="hint-banner" style={{ marginTop: 16 }}>
            {!isOnline
              ? 'You are currently offline. Totals shown may be stale until you reconnect and sync.'
              : error}
          </div>
        )}
      </div>

      <DeleteAccountCard />
    </div>
  );
}

function DeleteAccountCard() {
  const { user, signOutUser } = useAuth();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  if (!user || !googleProvider) return null;
  const provider = googleProvider;

  const deleteAccount = async () => {
    if (!window.confirm('Permanently delete your account and cloud wallet? This cannot be undone.')) return;
    setBusy(true);
    setFailure(null);
    try {
      // The server only accepts a recent sign-in.
      await reauthenticateWithPopup(user, provider);
      await requestAccountDeletion(user.uid, await user.getIdToken(true));
      await signOutUser();
    } catch (e) {
      setFailure(e instanceof Error ? e.message : 'Account deletion failed. Please try again.');
      setBusy(false);
    }
  };

  return (
    <div className="glass-card">
      <h3 style={{ fontSize: 16, fontWeight: 700, marginBottom: 6 }}>Delete account</h3>
      <p style={{ fontSize: 13, color: 'var(--text-muted)', marginBottom: 12 }}>
        Removes your sign-in, cloud wallet and connected AI tokens.
      </p>
      <button type="button" className="btn-danger" disabled={busy} onClick={() => void deleteAccount()}>
        {busy ? 'Deleting…' : 'Delete account'}
      </button>
      {failure && (
        <div className="hint-banner" role="alert" style={{ marginTop: 12 }}>
          {failure}
        </div>
      )}
    </div>
  );
}
