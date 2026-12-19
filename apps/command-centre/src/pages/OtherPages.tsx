import { useState } from 'react';
import { ApiError, post, type AuditPage, type Me, type ShiftState, type Summary } from '../api';
import { ACTION_LABEL, OUTCOME_LABEL, caseId, clock, dateTime } from '../format';
import { Icon } from '../icons';
import { usePoll } from '../usePoll';

interface Props {
  me: Me;
  onSessionLost: (e: ApiError) => void;
}

/** Start and end a shift, write the handover, and acknowledge the one left by the last shift. */
export function ShiftPage({ onSessionLost }: Props) {
  const { data, reload } = usePoll<ShiftState>('/cc/shifts', onSessionLost, 10_000);
  const [note, setNote] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function run(path: string, body?: unknown, done?: () => void) {
    setBusy(true);
    setProblem(null);
    try {
      await post(path, body);
      done?.();
      await reload();
    } catch (e) {
      if (e instanceof ApiError && e.sessionReason) onSessionLost(e);
      else
        setProblem(
          e instanceof ApiError
            ? (e.serverMessage ?? 'That did not work.')
            : 'Could not reach the server.',
        );
    } finally {
      setBusy(false);
    }
  }

  if (!data)
    return (
      <div className="cc-page">
        <p className="cc-muted">
          <span className="cc-spinner" aria-hidden="true" /> Loading…
        </p>
      </div>
    );
  return (
    <div className="cc-page">
      <div className="cc-page-head">
        <h2>My shift</h2>
        <span className={`cc-pill ${data.current ? 'cc-pill-ok' : ''}`}>
          {data.current ? 'On shift' : 'Off shift'}
        </span>
      </div>
      {problem && (
        <p className="cc-error" role="alert">
          {problem}
        </p>
      )}
      {data.current ? (
        <div className="cc-card">
          <p>
            Your shift started at <b>{clock(data.current.startedAt)}</b>.
          </p>
          <form
            className="cc-form"
            onSubmit={(e) => {
              e.preventDefault();
              void run('/cc/shifts/end', { note }, () => setNote(''));
            }}
          >
            <label>
              Handover note for the next shift (required). Cases you took go back to the queue.
              <textarea
                value={note}
                onChange={(e) => setNote(e.target.value)}
                rows={4}
                maxLength={3000}
              />
            </label>
            <button className="cc-btn cc-primary" disabled={busy || note.trim().length < 5}>
              End shift
            </button>
          </form>
        </div>
      ) : (
        <div className="cc-card">
          <p>You are not on a shift.</p>
          <button
            className="cc-btn cc-primary"
            disabled={busy}
            onClick={() => void run('/cc/shifts/start')}
          >
            Start shift
          </button>
        </div>
      )}

      <h2>Handovers waiting</h2>
      {data.handovers.length === 0 ? (
        <div className="cc-empty">
          <span className="cc-empty-icon" aria-hidden="true">
            <Icon name="check" size={26} />
          </span>
          <b>No handovers waiting</b>
          <span>
            When a colleague ends a shift, their note appears here until you acknowledge it.
          </span>
        </div>
      ) : (
        data.handovers.map((h) => (
          <div className="cc-card" key={h.id}>
            <p>
              <b>{h.from}</b> <span className="cc-muted">ended {dateTime(h.endedAt)}</span>
            </p>
            <p className="cc-pre">{h.note}</p>
            <button
              className="cc-btn"
              disabled={busy}
              onClick={() => void run(`/cc/handovers/${h.id}/acknowledge`)}
            >
              I have read this
            </button>
          </div>
        ))
      )}
    </div>
  );
}

export function ReportsPage({ onSessionLost }: Props) {
  const { data } = usePoll<Summary>('/cc/reports/summary', onSessionLost, 60_000);
  if (!data)
    return (
      <div className="cc-page">
        <p className="cc-muted">
          <span className="cc-spinner" aria-hidden="true" /> Loading…
        </p>
      </div>
    );
  return (
    <div className="cc-page">
      <h2>Last {data.days} days</h2>
      {data.closed === 0 ? (
        <div className="cc-empty">
          <span className="cc-empty-icon" aria-hidden="true">
            <Icon name="chart" size={26} />
          </span>
          <b>No closed cases yet</b>
          <span>
            Numbers appear after operators close their first cases. TEST SOS are not counted.
          </span>
        </div>
      ) : (
        <div className="cc-cards">
          <Stat label="Cases closed" value={String(data.closed)} />
          <Stat label="Reopened" value={String(data.reopened)} />
          <Stat
            label="Average time to first action"
            value={
              data.avgFirstActionSeconds === null
                ? '—'
                : `${Math.round(data.avgFirstActionSeconds / 60)} min`
            }
          />
          <Stat
            label="Average time to close"
            value={data.avgCloseMinutes === null ? '—' : `${data.avgCloseMinutes} min`}
          />
          {Object.entries(data.byOutcome).map(([k, v]) => (
            <Stat
              key={k}
              label={OUTCOME_LABEL[k as keyof typeof OUTCOME_LABEL]}
              value={String(v)}
            />
          ))}
        </div>
      )}
      <p className="cc-muted">Counts only. No names or locations appear in reports.</p>
    </div>
  );
}

function Stat(props: { label: string; value: string }) {
  return (
    <div className="cc-card cc-stat">
      <div className="cc-kpi-value">{props.value}</div>
      <div className="cc-kpi-label">{props.label}</div>
    </div>
  );
}

export function ActivityPage({ onSessionLost }: Props) {
  const { data } = usePoll<AuditPage>('/cc/audit', onSessionLost, 30_000);
  if (!data)
    return (
      <div className="cc-page">
        <p className="cc-muted">
          <span className="cc-spinner" aria-hidden="true" /> Loading…
        </p>
      </div>
    );
  return (
    <div className="cc-page">
      <h2>Activity log</h2>
      <p className="cc-muted">Every sign-in, view and action. It cannot be edited or deleted.</p>
      {data.entries.length === 0 ? (
        <div className="cc-empty">
          <span className="cc-empty-icon" aria-hidden="true">
            <Icon name="log" size={26} />
          </span>
          <b>No activity yet</b>
        </div>
      ) : (
        <div className="cc-card cc-table-wrap">
          <table className="cc-table">
            <thead>
              <tr>
                <th>When</th>
                <th>Who</th>
                <th>What</th>
                <th>Case</th>
              </tr>
            </thead>
            <tbody>
              {data.entries.map((e) => (
                <tr key={e.id}>
                  <td className="cc-mono">{dateTime(e.created_at)}</td>
                  <td>{e.operator ?? e.login_id ?? 'Unknown'}</td>
                  <td>
                    {(ACTION_LABEL[e.action] ?? e.action) + (e.reason ? ` (${e.reason})` : '')}
                  </td>
                  <td>
                    {e.case_no !== null && e.case_no !== undefined ? (
                      <span className="cc-caseid">{caseId(e.case_no)}</span>
                    ) : (
                      ''
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
