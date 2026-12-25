import { LogIn, Wallet } from 'lucide-react';
import { Component, lazy, Suspense, useState, type ErrorInfo, type ReactNode } from 'react';
import { signInWithPopup } from 'firebase/auth';
import { auth, firebaseConfigured, googleProvider } from './lib/firebase';
import { AuthProvider, useAuth } from './context/AuthContext';

// `Workspace` (everything rendered once a user is signed in) is lazy-loaded
// as its own chunk specifically so the login screen's critical path never
// has to fetch it.
const Workspace = lazy(() => import('./Workspace').then((module) => ({ default: module.Workspace })));

interface ErrorBoundaryState {
  hasError: boolean;
  message: string;
}

class ErrorBoundary extends Component<{ children: ReactNode }, ErrorBoundaryState> {
  state: ErrorBoundaryState = { hasError: false, message: '' };

  static getDerivedStateFromError(error: Error): ErrorBoundaryState {
    return {
      hasError: true,
      message: error?.message || 'An unexpected error occurred.',
    };
  }

  componentDidCatch(error: Error, info: ErrorInfo): void {
    console.error('Unhandled PWA error:', error, info);
  }

  render() {
    if (this.state.hasError) {
      return (
        <div className="login-container">
          <div className="glass-card login-box" role="alert">
            <h1 style={{ fontSize: '24px', marginBottom: '12px' }}>Something went wrong</h1>
            <p style={{ color: 'var(--text-muted)', marginBottom: '20px', fontSize: '14px' }}>
              {this.state.message}
            </p>
            <button
              type="button"
              className="btn-primary"
              onClick={() => window.location.reload()}
              style={{ width: '100%' }}
            >
              Reload app
            </button>
          </div>
        </div>
      );
    }
    return this.props.children;
  }
}

function ConfigMissingScreen() {
  return (
    <div className="login-container">
      <div className="glass-card login-box" role="alert">
        <div style={{ marginBottom: '24px' }}>
          <Wallet size={48} color="var(--primary)" style={{ margin: '0 auto' }} />
        </div>
        <h1 style={{ fontSize: '24px', marginBottom: '8px' }}>1Wallet Web</h1>
        <p style={{ color: 'var(--text-muted)', fontSize: '14px' }}>
          Firebase web configuration is missing. Set <code>VITE_FIREBASE_API_KEY</code>,{' '}
          <code>VITE_FIREBASE_AUTH_DOMAIN</code>, <code>VITE_FIREBASE_PROJECT_ID</code>, and{' '}
          <code>VITE_FIREBASE_APP_ID</code> in <code>pwa/.env</code> and rebuild.
        </p>
      </div>
    </div>
  );
}

function LoginScreen({ authError }: { authError: string | null }) {
  const [signingIn, setSigningIn] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleLogin = async () => {
    if (!auth || !googleProvider) {
      setError('Firebase authentication is not configured.');
      return;
    }
    setSigningIn(true);
    setError(null);
    try {
      await signInWithPopup(auth, googleProvider);
    } catch (e) {
      console.error(e);
      setError('Sign-in was cancelled or failed. Please try again.');
    } finally {
      setSigningIn(false);
    }
  };

  const visibleError = error ?? authError;

  return (
    <div className="login-container">
      <div className="glass-card login-box">
        <div style={{ marginBottom: '24px' }}>
          <Wallet size={48} color="var(--primary)" style={{ margin: '0 auto' }} />
        </div>
        <h1 style={{ fontSize: '28px', marginBottom: '8px' }}>1Wallet Web</h1>
        <p style={{ color: 'var(--text-muted)', marginBottom: '32px' }}>Sign in to access your dashboard</p>
        <button className="btn-primary" onClick={handleLogin} disabled={signingIn} style={{ width: '100%' }}>
          <LogIn size={20} /> {signingIn ? 'Signing in…' : 'Continue with Google'}
        </button>
        {visibleError && <p style={{ color: '#f87171', marginTop: 16, fontSize: 14 }}>{visibleError}</p>}
      </div>
    </div>
  );
}

function AppShell() {
  const { user, loading, authError } = useAuth();

  if (!firebaseConfigured) {
    return <ConfigMissingScreen />;
  }

  if (loading) {
    return <div className="login-container">Loading...</div>;
  }

  if (!user) {
    return <LoginScreen authError={authError} />;
  }

  return (
    <Suspense fallback={<div className="login-container">Loading...</div>}>
      <Workspace />
    </Suspense>
  );
}

function App() {
  return (
    <ErrorBoundary>
      <AuthProvider>
        <AppShell />
      </AuthProvider>
    </ErrorBoundary>
  );
}

export default App;
