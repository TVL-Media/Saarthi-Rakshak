import { useCallback, useEffect, useState, type FormEvent, type ReactNode } from 'react';
import { api, ApiError, post, type EndReason, type Me } from './api';
import { clock, initials } from './format';
import { Icon, Logo } from './icons';
import { useTheme, type Theme } from './theme';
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
  const [theme, toggleTheme] = useTheme();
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

  if (me === undefined)
    return (
      <div className="cc-center cc-muted">
        <span className="cc-spinner" aria-hidden="true" /> Loading…
      </div>
    );
  if (me === null)
    return (
      <Login notice={notice} theme={theme} onTheme={toggleTheme} onDone={() => void loadMe()} />
    );
  if (me.mustChangePassword)
    return (
      <ChangePassword
        me={me}
        theme={theme}
        onTheme={toggleTheme}
        onDone={() => void loadMe()}
        onSessionLost={lost}
      />
    );
  return (
    <Shell
      me={me}
      theme={theme}
      onTheme={toggleTheme}
      onSessionLost={lost}
      onSignedOut={() => {
        setNotice('You signed out.');
        setMe(null);
      }}
    />
  );
}

function ThemeButton(props: { theme: Theme; onTheme: () => void }) {
  const dark = props.theme === 'dark';
  return (
    <button
      type="button"
      className="cc-icon-btn"
      onClick={props.onTheme}
      aria-label={dark ? 'Switch to light theme' : 'Switch to dark theme'}
      title={dark ? 'Light theme' : 'Dark theme'}
    >
      <Icon name={dark ? 'sun' : 'moon'} />
    </button>
  );
}

/** The sign-in pages share one frame: a brand panel on the left, the form on the right. */
function AuthFrame(props: { theme: Theme; onTheme: () => void; children: ReactNode }) {
  return (
    <main className="cc-auth">
      <aside className="cc-auth-brand">
        <div className="cc-auth-logo">
          <Logo size={44} />
          <div>
            <div className="cc-brand-name">SARTHI RAKSHAK</div>
            <div className="cc-brand-sub">Command Centre</div>
          </div>
        </div>
        <div className="cc-auth-pitch">
          <h2>Every SOS, in one place.</h2>
          <p>
            Watch active cases, see who is on them and what has been done, and close each one with a
            clear record.
          </p>
          <ul>
            <li>
              <Icon name="alert" size={16} /> Live queue sorted by how urgent each case is
            </li>
            <li>
              <Icon name="pin" size={16} /> Location shown only while an SOS is active
            </li>
            <li>
              <Icon name="log" size={16} /> Every view and action is written to a log
            </li>
          </ul>
        </div>
        <div className="cc-auth-foot">
          Sarthi Rakshak alerts guardians and helps people call 112. It is not a 24/7 monitoring
          service.
        </div>
      </aside>
      <section className="cc-auth-form">
        <div className="cc-auth-theme">
          <ThemeButton theme={props.theme} onTheme={props.onTheme} />
        </div>
        {props.children}
      </section>
    </main>
  );
}

function Login(props: { notice: string; theme: Theme; onTheme: () => void; onDone: () => void }) {
  const { notice, onDone } = props;
  const [loginId, setLoginId] = useState('');
  const [password, setPassword] = useState('');
  const [show, setShow] = useState(false);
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
      else if (err instanceof ApiError && err.status === 400)
        setError(
          'That login ID is not valid. It is 4 to 32 letters, numbers, dots, dashes or underscores (not an email address). Your Super Admin gave it to you.',
        );
      else setError('Could not reach the server. Check your internet connection and try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <AuthFrame theme={props.theme} onTheme={props.onTheme}>
      <form className="cc-login" onSubmit={(e) => void submit(e)}>
        <div className="cc-eyebrow">Staff sign-in</div>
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
            placeholder="for example noida.op1"
            autoFocus
          />
        </label>
        <label>
          Password
          <span className="cc-pass">
            <input
              type={show ? 'text' : 'password'}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              autoComplete="current-password"
            />
            <button
              type="button"
              className="cc-pass-toggle"
              onClick={() => setShow((v) => !v)}
              aria-label={show ? 'Hide characters' : 'Show characters'}
            >
              <Icon name="eye" size={17} />
            </button>
          </span>
        </label>
        <button className="cc-btn cc-primary cc-block" disabled={busy || !loginId || !password}>
          {busy ? 'Signing in…' : 'Sign in'}
        </button>
        <p className="cc-muted cc-small">
          Your login ID and first password come from a Super Admin. Locked out? Ask a Super Admin to
          reset it.
        </p>
      </form>
    </AuthFrame>
  );
}

function ChangePassword(props: {
  me: Me;
  theme: Theme;
  onTheme: () => void;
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
    <AuthFrame theme={props.theme} onTheme={props.onTheme}>
      <form className="cc-login" onSubmit={(e) => void submit(e)}>
        <div className="cc-eyebrow">First sign-in</div>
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
          className="cc-btn cc-primary cc-block"
          disabled={busy || !current || next.length < 12 || !again}
        >
          Save password
        </button>
      </form>
    </AuthFrame>
  );
}

function useNow(everyMs = 1000) {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const t = setInterval(() => setNow(new Date()), everyMs);
    return () => clearInterval(t);
  }, [everyMs]);
  return now;
}

function Shell(props: {
  me: Me;
  theme: Theme;
  onTheme: () => void;
  onSessionLost: (e: ApiError) => void;
  onSignedOut: () => void;
}) {
  const { me, onSessionLost } = props;
  const [tab, setTab] = useState<Tab>('queue');
  const [degradedSince, setDegradedSince] = useState<number | null>(null);
  const now = useNow();
  const tabs: { id: Tab; label: string; icon: string; show: boolean }[] = [
    { id: 'queue', label: 'Live queue', icon: 'queue', show: true },
    { id: 'shift', label: 'My shift', icon: 'clock', show: me.role !== 'auditor' },
    { id: 'reports', label: 'Reports', icon: 'chart', show: me.role !== 'operator' },
    { id: 'activity', label: 'Activity log', icon: 'log', show: me.role !== 'operator' },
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
          <Logo size={30} />
          <div>
            <div className="cc-brand-name">SARTHI RAKSHAK</div>
            <div className="cc-brand-sub">Command Centre</div>
          </div>
        </div>
        <nav aria-label="Sections">
          {tabs
            .filter((t) => t.show)
            .map((t) => (
              <button
                key={t.id}
                className={tab === t.id ? 'cc-nav-on' : ''}
                aria-current={tab === t.id ? 'page' : undefined}
                onClick={() => setTab(t.id)}
              >
                <Icon name={t.icon} size={16} />
                {t.label}
              </button>
            ))}
        </nav>
        <div className="cc-top-right">
          <div className="cc-clock" title="India time">
            <b>{clock(now)}</b>
            <span>IST</span>
          </div>
          <ThemeButton theme={props.theme} onTheme={props.onTheme} />
          <div className="cc-who">
            <span className="cc-avatar" aria-hidden="true">
              {initials(me.name)}
            </span>
            <span className="cc-who-text">
              <span className="cc-who-name">{me.name}</span>
              <span className="cc-role">
                {me.role} · {me.region}
              </span>
            </span>
          </div>
          <button
            className="cc-icon-btn"
            onClick={() => void signOut()}
            aria-label="Sign out"
            title="Sign out"
          >
            <Icon name="logout" />
          </button>
        </div>
      </header>
      {degradedSince && (
        <div className="cc-degraded" role="alert">
          <Icon name="alert" size={18} />
          <span>
            Live updates have stopped. Last update at {clock(new Date(degradedSince))}. Do not rely
            on this screen: use your fallback procedure and try again shortly.
          </span>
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
