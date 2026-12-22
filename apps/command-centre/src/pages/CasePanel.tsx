import { useState } from 'react';
import { ApiError, post, type CaseDetails, type Me, type Outcome } from '../api';
import {
  ALERT_LABEL,
  OUTCOME_LABEL,
  PRIORITY_LABEL,
  TRIGGER_LABEL,
  ago,
  caseId,
  clock,
  elapsed,
  initials,
  mapsLink,
  startedParts,
} from '../format';
import { Icon } from '../icons';
import { usePoll } from '../usePoll';

interface Props {
  id: string;
  me: Me;
  onClose: () => void;
  onChanged: () => void;
  onSessionLost: (e: ApiError) => void;
}

const OUTCOMES = Object.keys(OUTCOME_LABEL) as Outcome[];

/** One case in full: who, where, guardians, what was done, and the actions allowed for this role. */
export function CasePanel({ id, me, onClose, onChanged, onSessionLost }: Props) {
  const { data: c, error, reload } = usePoll<CaseDetails>(`/cc/cases/${id}`, onSessionLost);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [note, setNote] = useState('');
  const [closing, setClosing] = useState(false);
  const [outcome, setOutcome] = useState<Outcome>('resolved');
  const [summary, setSummary] = useState('');
  const [reopening, setReopening] = useState(false);
  const [reason, setReason] = useState('');

  async function act(path: string, body?: unknown, done?: () => void) {
    setBusy(true);
    setProblem(null);
    try {
      await post(`/cc/cases/${id}/${path}`, body);
      done?.();
      await reload();
      onChanged();
    } catch (e) {
      if (e instanceof ApiError && e.sessionReason) onSessionLost(e);
      else if (e instanceof ApiError) setProblem(e.serverMessage ?? 'That did not work.');
      else setProblem('Could not reach the server. Try again.');
    } finally {
      setBusy(false);
    }
  }

  if (error && !c) {
    return (
      <aside className="cc-panel" aria-label="Case">
        <button className="cc-link" onClick={onClose}>
          Close panel
        </button>
        <p className="cc-error" role="alert">
          {error instanceof ApiError && error.serverMessage
            ? error.serverMessage
            : 'Could not load this case.'}
        </p>
      </aside>
    );
  }
  if (!c) {
    return (
      <aside className="cc-panel" aria-label="Case">
        <p className="cc-muted">Loading case…</p>
      </aside>
    );
  }

  const canAct = me.role !== 'auditor';
  const mine = c.owner?.id === me.id;
  const active = c.sosStatus === 'active';

  return (
    <aside className="cc-panel" aria-label="Case">
      <div className="cc-panel-head">
        <div>
          <div className="cc-eyebrow">Case</div>
          <div className="cc-id">{caseId(c.caseNo)}</div>
          <div className="cc-muted">
            {TRIGGER_LABEL[c.trigger] ?? c.trigger} · started {startedParts(c.startedAt).day},{' '}
            {startedParts(c.startedAt).time} ·{' '}
            {active ? `running ${elapsed(c.elapsedSeconds)}` : 'over'}
          </div>
        </div>
        <button
          className="cc-icon-btn"
          onClick={onClose}
          aria-label="Close panel"
          title="Close panel"
        >
          <Icon name="close" />
        </button>
      </div>

      <div className="cc-chips">
        <span className={`cc-badge cc-${c.priority}`}>{PRIORITY_LABEL[c.priority]}</span>
        {c.isTest && <span className="cc-badge cc-test">TEST SOS</span>}
        {c.closed && (
          <span className="cc-badge cc-closed">Closed: {OUTCOME_LABEL[c.closed.outcome]}</span>
        )}
      </div>
      {c.alerts.length > 0 && (
        <ul className="cc-alerts">
          {c.alerts.map((a) => (
            <li key={a}>{ALERT_LABEL[a]}</li>
          ))}
        </ul>
      )}

      <section>
        <h3>
          <Icon name="user" size={15} /> Person
        </h3>
        <div className="cc-person">
          <span className="cc-avatar cc-avatar-lg" aria-hidden="true">
            {initials(c.user.name ?? '?')}
          </span>
          <div>
            <b>{c.user.name ?? 'Name not shared'}</b>
            <div className="cc-mono">{c.user.phone ?? ''}</div>
          </div>
        </div>
        <p className="cc-muted">
          Phone numbers are partly hidden. Calling the user from here is not available yet.
        </p>
      </section>

      <section>
        <h3>
          <Icon name="pin" size={15} /> Location
        </h3>
        {c.location ? (
          <>
            <p>
              <span className="cc-mono">
                {c.location.lat.toFixed(5)}, {c.location.lng.toFixed(5)}
              </span>{' '}
              · accuracy {c.location.accuracyM ?? '?'} m ·{' '}
              <span className={c.locationStale ? 'cc-stale' : ''}>
                updated {ago(c.location.at)}
                {c.locationStale ? ' (stale)' : ''}
              </span>
            </p>
            <p className="cc-muted">
              Battery {c.location.battery ?? '?'}% · {c.location.network ?? 'network unknown'}
            </p>
            <a
              href={mapsLink(c.location.lat, c.location.lng)}
              target="_blank"
              rel="noreferrer noopener"
            >
              Open in Google Maps
            </a>
          </>
        ) : (
          <p className="cc-muted">
            {active
              ? 'No location has come in yet.'
              : 'Location is shown only while the SOS is active.'}
          </p>
        )}
      </section>

      <section>
        <h3>
          <Icon name="users" size={15} /> Guardians ({c.guardians.responding} responding of{' '}
          {c.guardians.accepted})
        </h3>
        {c.guardianList.length === 0 ? (
          <p className="cc-muted">This user has no accepted guardians.</p>
        ) : (
          <ul className="cc-list">
            {c.guardianList.map((g) => (
              <li key={g.label}>
                {g.label}
                <span className="cc-muted">
                  {' '}
                  · SMS {g.sms ?? 'not sent'} · push {g.push ?? 'not sent'} ·{' '}
                  {g.respondingAt
                    ? `responding since ${clock(g.respondingAt)}`
                    : g.openedAt
                      ? 'opened the link'
                      : 'no reply'}
                </span>
              </li>
            ))}
          </ul>
        )}
        <p className="cc-muted">
          Audio: {c.audio.clips} clip{c.audio.clips === 1 ? '' : 's'} stored. Audio cannot be played
          or downloaded here.
        </p>
      </section>

      {canAct && (
        <section>
          <h3>
            <Icon name="check" size={15} /> Actions
          </h3>
          {problem && (
            <p className="cc-error" role="alert">
              {problem}
            </p>
          )}
          <p className="cc-muted">
            {c.owner ? `Taken by ${mine ? 'you' : c.owner.name}.` : 'Nobody has taken this case.'}
          </p>
          {!c.closed && (
            <div className="cc-actions">
              {!mine && (
                <button
                  className="cc-btn cc-primary"
                  disabled={busy}
                  onClick={() => void act('claim')}
                >
                  {c.owner ? 'Take over' : 'Take this case'}
                </button>
              )}
              {c.owner && (mine || me.role === 'supervisor') && (
                <button className="cc-btn" disabled={busy} onClick={() => void act('release')}>
                  Release
                </button>
              )}
              <button
                className="cc-btn"
                disabled={busy || active}
                title={
                  active
                    ? 'The SOS is still running. Close the case after it has ended.'
                    : undefined
                }
                onClick={() => setClosing((v) => !v)}
              >
                Close case…
              </button>
            </div>
          )}
          {active && !c.closed && (
            <p className="cc-muted">The SOS is still running, so the case cannot be closed yet.</p>
          )}
          {c.closed && (
            <button className="cc-btn" disabled={busy} onClick={() => setReopening((v) => !v)}>
              Reopen…
            </button>
          )}
          {closing && !c.closed && (
            <form
              className="cc-form"
              onSubmit={(e) => {
                e.preventDefault();
                void act('close', { outcome, summary }, () => {
                  setClosing(false);
                  setSummary('');
                });
              }}
            >
              <label>
                Outcome
                <select value={outcome} onChange={(e) => setOutcome(e.target.value as Outcome)}>
                  {OUTCOMES.map((o) => (
                    <option key={o} value={o}>
                      {OUTCOME_LABEL[o]}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Closing summary (required)
                <textarea
                  value={summary}
                  onChange={(e) => setSummary(e.target.value)}
                  rows={3}
                  maxLength={2000}
                />
              </label>
              <p className="cc-muted">
                The SOS record itself is never changed. This adds a closure beside it.
              </p>
              <button className="cc-btn cc-primary" disabled={busy || summary.trim().length < 5}>
                Close case
              </button>
            </form>
          )}
          {reopening && c.closed && (
            <form
              className="cc-form"
              onSubmit={(e) => {
                e.preventDefault();
                void act('reopen', { reason }, () => {
                  setReopening(false);
                  setReason('');
                });
              }}
            >
              <label>
                Reason to reopen (required)
                <textarea
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                  rows={2}
                  maxLength={1000}
                />
              </label>
              <button className="cc-btn cc-primary" disabled={busy || reason.trim().length < 5}>
                Reopen case
              </button>
            </form>
          )}
          <form
            className="cc-form"
            onSubmit={(e) => {
              e.preventDefault();
              void act('notes', { body: note }, () => setNote(''));
            }}
          >
            <label>
              Internal note (never sent to the user)
              <textarea
                value={note}
                onChange={(e) => setNote(e.target.value)}
                rows={2}
                maxLength={2000}
              />
            </label>
            <button className="cc-btn" disabled={busy || note.trim().length < 2}>
              Add note
            </button>
          </form>
        </section>
      )}

      <section>
        <h3>
          <Icon name="clock" size={15} /> Timeline
        </h3>
        <ol className="cc-timeline">
          {c.timeline.map((t, i) => (
            <li key={`${t.at}-${i}`} className={`cc-src-${t.source}`}>
              <span className="cc-mono">{clock(t.at)}</span> {t.text}
            </li>
          ))}
        </ol>
        {c.notes.length > 0 && (
          <>
            <h3>Notes</h3>
            <ul className="cc-list">
              {c.notes.map((n) => (
                <li key={n.id}>
                  <b>{n.operator ?? 'Operator'}</b> <span className="cc-muted">{clock(n.at)}</span>
                  <div>{n.body}</div>
                </li>
              ))}
            </ul>
          </>
        )}
      </section>
    </aside>
  );
}
