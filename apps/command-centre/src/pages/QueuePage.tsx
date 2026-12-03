import { useCallback, useEffect, useState } from 'react';
import type { ApiError, MapData, Me, QueueData } from '../api';
import {
  ALERT_LABEL,
  OUTCOME_LABEL,
  PRIORITY_LABEL,
  TRIGGER_LABEL,
  ago,
  clock,
  elapsed,
} from '../format';
import { MapView } from '../map/MapView';
import { usePoll } from '../usePoll';
import { CasePanel } from './CasePanel';

interface Props {
  me: Me;
  onSessionLost: (e: ApiError) => void;
  onDegraded: (since: number | null) => void;
}

/** The main screen: numbers, the live map, the queue, and the case beside it. */
export function QueuePage({ me, onSessionLost, onDegraded }: Props) {
  const [view, setView] = useState<'open' | 'closed'>('open');
  const [selected, setSelected] = useState<string | null>(null);
  const queue = usePoll<QueueData>(`/cc/queue?view=${view}`, onSessionLost);
  const map = usePoll<MapData>('/cc/map', onSessionLost);
  const [now, setNow] = useState(Date.now());

  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);
  const lastOk = Math.max(queue.lastOkAt ?? 0, 0);
  const stopped = queue.error !== null && lastOk > 0 && now - lastOk > 15_000;
  useEffect(() => {
    onDegraded(stopped ? lastOk : null);
  }, [stopped, lastOk, onDegraded]);

  const select = useCallback((id: string) => setSelected(id), []);
  const counts = queue.data?.counts;
  const rows = queue.data?.rows ?? [];

  return (
    <div className="cc-main">
      <section className="cc-kpis" aria-label="Right now">
        <Kpi label="Active SOS" value={counts?.activeSos} tone="sos" />
        <Kpi
          label="Nobody on it"
          value={counts?.unclaimed}
          tone={counts?.unclaimed ? 'warn' : undefined}
        />
        <Kpi
          label="Critical"
          value={counts?.critical}
          tone={counts?.critical ? 'sos' : undefined}
        />
        <Kpi label="Need closing" value={counts?.awaitingClosure} />
        <Kpi label="Closed in 24 h" value={counts?.closedToday} />
      </section>

      <div className={`cc-grid ${selected ? 'cc-with-panel' : ''}`}>
        <div className="cc-left">
          <MapView pins={map.data?.pins ?? []} selectedId={selected} onSelect={select} />

          <div className="cc-tabs" role="tablist" aria-label="Queue view">
            <button role="tab" aria-selected={view === 'open'} onClick={() => setView('open')}>
              Open cases
            </button>
            <button role="tab" aria-selected={view === 'closed'} onClick={() => setView('closed')}>
              Closed (7 days)
            </button>
            <span className="cc-muted cc-updated">
              {queue.lastOkAt ? `Updated ${clock(new Date(queue.lastOkAt))}` : 'Loading…'}
            </span>
          </div>

          {queue.data && rows.length === 0 ? (
            <div className="cc-empty">
              <b>{view === 'open' ? 'No open cases' : 'No closed cases yet'}</b>
              <span>
                {view === 'open'
                  ? 'When someone presses SOS, the case appears here within seconds.'
                  : 'Cases closed in the last 7 days will be listed here.'}
              </span>
            </div>
          ) : (
            <table className="cc-table">
              <thead>
                <tr>
                  <th>Priority</th>
                  <th>Case</th>
                  <th>Person</th>
                  <th>{view === 'open' ? 'Elapsed' : 'Closed'}</th>
                  <th>Guardians</th>
                  <th>Location</th>
                  <th>Owner</th>
                  <th>Flags</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr
                    key={r.id}
                    className={r.id === selected ? 'cc-row-selected' : ''}
                    onClick={() => setSelected(r.id)}
                    tabIndex={0}
                    onKeyDown={(e) => e.key === 'Enter' && setSelected(r.id)}
                  >
                    <td>
                      <span className={`cc-badge cc-${r.priority}`}>
                        {PRIORITY_LABEL[r.priority]}
                      </span>
                      {r.isTest && <span className="cc-badge cc-test">TEST</span>}
                    </td>
                    <td>
                      <span className="cc-mono">{r.id.slice(0, 8)}</span>
                      <div className="cc-muted">{TRIGGER_LABEL[r.trigger] ?? r.trigger}</div>
                    </td>
                    <td className="cc-mono">{r.phone ?? '—'}</td>
                    <td>
                      {view === 'open'
                        ? r.sosStatus === 'active'
                          ? elapsed(r.elapsedSeconds)
                          : 'over'
                        : r.closed
                          ? OUTCOME_LABEL[r.closed.outcome]
                          : ''}
                    </td>
                    <td>
                      {r.guardians.responding}/{r.guardians.accepted}
                    </td>
                    <td className={r.locationStale ? 'cc-stale' : ''}>
                      {r.sosStatus === 'active' ? ago(r.lastLocationAt) : '—'}
                    </td>
                    <td>{r.owner?.name ?? <span className="cc-muted">nobody</span>}</td>
                    <td>
                      {r.alerts.map((a) => (
                        <span key={a} className="cc-flag">
                          {ALERT_LABEL[a]}
                        </span>
                      ))}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>

        {selected && (
          <CasePanel
            key={selected}
            id={selected}
            me={me}
            onClose={() => setSelected(null)}
            onChanged={() => {
              void queue.reload();
              void map.reload();
            }}
            onSessionLost={onSessionLost}
          />
        )}
      </div>
    </div>
  );
}

function Kpi(props: { label: string; value: number | undefined; tone?: 'sos' | 'warn' }) {
  return (
    <div className={`cc-kpi ${props.tone ? `cc-kpi-${props.tone}` : ''}`}>
      <div className="cc-kpi-value">{props.value ?? '–'}</div>
      <div className="cc-kpi-label">{props.label}</div>
    </div>
  );
}
