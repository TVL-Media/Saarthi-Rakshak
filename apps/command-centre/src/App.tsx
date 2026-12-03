import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { api, ApiError, post, type EndReason, type Me } from './api';
import { clock } from './format';
import { QueuePage } from './pages/QueuePage';
import { ActivityPage, ReportsPage, ShiftPage } from './pages/OtherPages';

const END_TEXT: Record<EndReason, string> = {
  no_session: '',
  idle: 'You were signed out after 30 minutes without activity.',
  expired: 'Your 12-hour session ended. Sign in again.',
  ended: 'You were signed out. Sign in again.',
  password_change_required: '',
};

type Tab = 'queue' | 'shift' | 'reports' | 'activity';

export function App() {
  // undefined = checking, null = not signed in
  const [me, setMe] = useState<Me | null | undefined>(undefined);
  const [notice, setNotice] = useState('');

  const loadMe = useCallback(async () => {
    try {
      setMe(await api<Me>('/cc/me'));
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) {
        setNotice('The Command Centre is not switched on yet. Ask a Super Admin.');
      }
      setMe(null);
    }
  }, []);
  useEffect(() => {
    void loadMe();
  }, [loadMe]);

  const lost = useCallback((e: ApiError) => {
    setNotice(END_TEXT[e.sessionReason ?? 'ended']);
    setMe(null);
  }, []);

  if (me === undefined) return <div className="cc-center cc-muted">Loading…</div>;
  if (me === null) return <Login notice={notice} onDone={() => void loadMe()} />;
  if (me.mustChangePassword)
    return <ChangePassword me={me} onDone={() => void loadMe()} onSessionLost={lost} />;
  return (
    <Shell
      me={me}
      onSessionLost={lost}
      onSignedOut={() => {
        setNotice('You signed out.');
        setMe(null);
      }}
    />
  );
}

function Login({ notice, onDone }: { notice: string; onDone: () => void }) {
  const [loginId, setLoginId] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      await post('/cc/auth/login', { loginId: loginId.trim().toLowerCase(), password });
      setPassword('');
      onDone();
    } catch (err) {
      if (err instanceof ApiError && err.status === 404)
        setError('The Command Centre is not switched on yet. Ask a Super Admin.');
      else if (err instanceof ApiError && err.status === 429)
        setError('Too many attempts. Try again in a few minutes.');
      else if (err instanceof ApiError && err.status === 401)
        setError('Login failed. Check your login ID and password, or try again later.');
      else setError('Could not reach the server. Check your internet connection and try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="cc-center">
      <form className="cc-login" onSubmit={(e) => void submit(e)}>
        <div className="cc-brand">SARTHI RAKSHAK</div>
        <h1>Command Centre</h1>
        <p className="cc-muted">For authorised staff only. Every sign-in and action is recorded.</p>
        {notice && (
          <p className="cc-notice" role="status">
            {notice}
          </p>
        )}
        {error && (
          <p className="cc-error" role="alert">
            {error}
          </p>
        )}
        <label>
          Login ID
          <input
            value={loginId}
            onChange={(e) => setLoginId(e.target.value)}
            autoComplete="username"
            autoFocus
          />
        </label>
        <label>
          Password
          <input
            type="password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            autoComplete="current-password"
          />
        </label>
        <button className="cc-btn cc-primary" disabled={busy || !loginId || !password}>
          {busy ? 'Signing in…' : 'Sign in'}
        </button>
        <p className="cc-muted cc-small">
          Your login ID and first password come from a Super Admin. Locked out? Ask a Super Admin to
          reset it.
        </p>
      </form>
    </main>
  );
}

function ChangePassword(props: {
  me: Me;
  onDone: () => void;
  onSessionLost: (e: ApiError) => void;
}) {
  const [current, setCurrent] = useState('');
  const [next, setNext] = useState('');
  const [again, setAgain] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const short = next.length > 0 && next.length < 12;

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (next !== again) return setError('The two new passwords are not the same.');
    setBusy(true);
    setError('');
    try {
      await post('/cc/auth/change-password', { currentPassword: current, newPassword: next });
      props.onDone();
    } catch (err) {
      if (err instanceof ApiError && err.sessionReason) props.onSessionLost(err);
      else
        setError(
          err instanceof ApiError
            ? (err.serverMessage ?? 'That did not work.')
            : 'Could not reach the server.',
        );
    } finally {
      setBusy(false);
    }
  }
  return (
    <main className="cc-center">
      <form className="cc-login" onSubmit={(e) => void submit(e)}>
        <div className="cc-brand">SARTHI RAKSHAK</div>
        <h1>Choose your own password</h1>
        <p className="cc-muted">
          Hello {props.me.name}. Replace the temporary password before you continue. At least 12
          characters, and not your login ID.
        </p>
        {error && (
          <p className="cc-error" role="alert">
            {error}
          </p>
        )}
        <label>
          Temporary password
          <input
            type="password"
            value={current}
            onChange={(e) => setCurrent(e.target.value)}
            autoComplete="current-password"
          />
        </label>
        <label>
          New password
          <input
            type="password"
            value={next}
            onChange={(e) => setNext(e.target.value)}
            autoComplete="new-password"
          />
        </label>
        {short && <span className="cc-error">Use at least 12 characters.</span>}
        <label>
          New password again
          <input
            type="password"
            value={again}
            onChange={(e) => setAgain(e.target.value)}
            autoComplete="new-password"
          />
        </label>
        <button
          className="cc-btn cc-primary"
          disabled={busy || !current || next.length < 12 || !again}
        >
          Save password
        </button>
      </form>
    </main>
  );
}

function Shell(props: { me: Me; onSessionLost: (e: ApiError) => void; onSignedOut: () => void }) {
  const { me, onSessionLost } = props;
  const [tab, setTab] = useState<Tab>('queue');
  const [degradedSince, setDegradedSince] = useState<number | null>(null);
  const tabs: { id: Tab; label: string; show: boolean }[] = [
    { id: 'queue', label: 'Live queue', show: true },
    { id: 'shift', label: 'My shift', show: me.role !== 'auditor' },
    { id: 'reports', label: 'Reports', show: me.role !== 'operator' },
    { id: 'activity', label: 'Activity log', show: me.role !== 'operator' },
  ];

  async function signOut() {
    try {
      await post('/cc/auth/logout');
    } finally {
      props.onSignedOut();
    }
  }

  return (
    <div className="cc-shell">
      <header className="cc-top">
        <div className="cc-brand">
          SARTHI RAKSHAK <span>Command Centre</span>
        </div>
        <nav aria-label="Sections">
          {tabs
            .filter((t) => t.show)
            .map((t) => (
              <button
                key={t.id}
                className={tab === t.id ? 'cc-nav-on' : ''}
                onClick={() => setTab(t.id)}
              >
                {t.label}
              </button>
            ))}
        </nav>
        <div className="cc-who">
          <span>{me.name}</span>
          <span className="cc-role">
            {me.role} · {me.region}
          </span>
          <button className="cc-link" onClick={() => void signOut()}>
            Sign out
          </button>
        </div>
      </header>
      {degradedSince && (
        <div className="cc-degraded" role="alert">
          Live updates have stopped. Last update at {clock(new Date(degradedSince))}. Do not rely on
          this screen: use your fallback procedure and try again shortly.
        </div>
      )}
      <div className="cc-body">
        {tab === 'queue' && (
          <QueuePage me={me} onSessionLost={onSessionLost} onDegraded={setDegradedSince} />
        )}
        {tab === 'shift' && <ShiftPage me={me} onSessionLost={onSessionLost} />}
        {tab === 'reports' && <ReportsPage me={me} onSessionLost={onSessionLost} />}
        {tab === 'activity' && <ActivityPage me={me} onSessionLost={onSessionLost} />}
      </div>
    </div>
  );
}
