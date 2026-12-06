import { AlertTriangle, CheckCircle2, RefreshCw } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import { useWalletData } from '../context/WalletDataContext';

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

  return (
    <div className="section-panel">
      <header className="section-header">
        <div>
          <h1>Settings</h1>
          <p>Account status and cloud synchronization for your wallet.</p>
        </div>
      </header>

      <div className="glass-card" style={{ marginBottom: 20 }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 16, flexWrap: 'wrap' }}>
          <div>
            <h3 style={{ fontSize: 18, fontWeight: 700, marginBottom: 6 }}>Cloud Sync</h3>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 6 }}>
              {isFailed ? (
                <AlertTriangle size={18} color="#f87171" />
              ) : (
                <CheckCircle2 size={18} color={isWorking ? 'var(--primary)' : '#4ade80'} />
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
    </div>
  );
}
