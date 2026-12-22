import { useCallback, useEffect, useMemo, useState } from 'react';
import type { ApiError, CaseRow, MapData, Me, QueueData } from '../api';
import {
  ALERT_LABEL,
  OUTCOME_LABEL,
  PRIORITY_LABEL,
  TRIGGER_LABEL,
  ago,
  caseId,
  caseNumberFrom,
  clock,
  elapsed,
  startedParts,
} from '../format';
import { Icon } from '../icons';
import { MapView } from '../map/MapView';
import { usePoll } from '../usePoll';
import { CasePanel } from './CasePanel';

interface Props {
  me: Me;
  onSessionLost: (e: ApiError) => void;
  onDegraded: (since: number | null) => void;
}

function matches(r: CaseRow, q: string): boolean {
  const text = q.trim().toLowerCase();
  if (!text) return true;
  const n = caseNumberFrom(text);
  if (n !== null && r.caseNo === n) return true;
  return (
    caseId(r.caseNo).toLowerCase().includes(text) ||
    (r.phone ?? '').toLowerCase().includes(text) ||
    (r.owner?.name ?? '').toLowerCase().includes(text) ||
    (TRIGGER_LABEL[r.trigger] ?? r.trigger).toLowerCase().includes(text)
  );
}

/** The main screen: numbers, the live map, the queue, and the case beside it. */
export function QueuePage({ me, onSessionLost, onDegraded }: Props) {
  const [view, setView] = useState<'open' | 'closed'>('open');
  const [selected, setSelected] = useState<string | null>(null);
  const [search, setSearch] = useState('');
  const queue = usePoll<QueueData>(`/cc/queue?view=${view}`, onSessionLost);
  // No Maps key: the map cannot be drawn, so do not ask the server for pins every 5 seconds.
  const map = usePoll<MapData>(
    import.meta.env.VITE_GOOGLE_MAPS_API_KEY ? '/cc/map' : null,
    onSessionLost,
  );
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
  const all = queue.data?.rows;
  const rows = useMemo(() => (all ?? []).filter((r) => matches(r, search)), [all, search]);
  const pins = map.data?.pins;

  return (
    <div className="cc-main">
      <section className="cc-kpis" aria-label="Right now">
        <Kpi label="Active SOS" value={counts?.activeSos} tone="sos" icon="alert" />
        <Kpi
          label="Nobody on it"
          value={counts?.unclaimed}
          tone={counts?.unclaimed ? 'warn' : undefined}
          icon="user"
        />
        <Kpi
          label="Critical"
          value={counts?.critical}
          tone={counts?.critical ? 'sos' : undefined}
          icon="alert"
        />
        <Kpi label="Need closing" value={counts?.awaitingClosure} icon="clock" />
        <Kpi label="Closed in 24 h" value={counts?.closedToday} tone="ok" icon="check" />
      </section>

      <div className={`cc-grid ${selected ? 'cc-with-panel' : ''}`}>
        <div className="cc-left">
          <MapView pins={pins ?? []} selectedId={selected} onSelect={select} />

          <div className="cc-card cc-queue-card">
            <div className="cc-toolbar">
              <div className="cc-tabs" role="tablist" aria-label="Queue view">
                <button role="tab" aria-selected={view === 'open'} onClick={() => setView('open')}>
                  Open cases
                </button>
                <button
                  role="tab"
                  aria-selected={view === 'closed'}
                  onClick={() => setView('closed')}
                >
                  Closed (7 days)
                </button>
              </div>
              <label className="cc-search">
                <Icon name="search" size={16} />
                <input
                  value={search}
                  onChange={(e) => setSearch(e.target.value)}
                  placeholder="Search CC-0007, phone or owner"
                  aria-label="Search cases"
                />
              </label>
              <span className={`cc-live ${stopped ? 'cc-live-off' : ''}`}>
                <i aria-hidden="true" />
                {queue.lastOkAt
                  ? `${stopped ? 'Stopped' : 'Live'} · updated ${clock(new Date(queue.lastOkAt))}`
                  : 'Loading…'}
              </span>
            </div>

            {queue.data && (all ?? []).length === 0 ? (
              <div className="cc-empty">
                <span className="cc-empty-icon" aria-hidden="true">
                  <Icon name={view === 'open' ? 'check' : 'log'} size={26} />
                </span>
                <b>{view === 'open' ? 'No open cases' : 'No closed cases yet'}</b>
                <span>
                  {view === 'open'
                    ? 'When someone presses SOS, the case appears here within seconds.'
                    : 'Cases closed in the last 7 days will be listed here.'}
                </span>
              </div>
            ) : queue.data && rows.length === 0 ? (
              <div className="cc-empty">
                <span className="cc-empty-icon" aria-hidden="true">
                  <Icon name="search" size={26} />
                </span>
                <b>No case matches “{search}”</b>
                <span>Try a case number such as CC-0007, part of a phone number, or an owner.</span>
              </div>
            ) : (
              <div className="cc-table-wrap">
                <table className="cc-table">
                  <thead>
                    <tr>
                      <th>Priority</th>
                      <th>Case</th>
                      <th>Started</th>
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
                        className={`cc-pri-${r.priority} ${r.id === selected ? 'cc-row-selected' : ''}`}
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
                          <span className="cc-caseid">{caseId(r.caseNo)}</span>
                          <div className="cc-muted cc-small">
                            {TRIGGER_LABEL[r.trigger] ?? r.trigger}
                          </div>
                        </td>
                        <td className="cc-mono">
                          {startedParts(r.startedAt).time}
                          <div className="cc-muted cc-small">{startedParts(r.startedAt).day}</div>
                        </td>
                        <td className="cc-mono">{r.phone ?? '—'}</td>
                        <td className="cc-mono">
                          {view === 'open'
                            ? r.sosStatus === 'active'
                              ? elapsed(
                                  r.elapsedSeconds +
                                    Math.max(0, (now - (queue.lastOkAt ?? now)) / 1000),
                                )
                              : 'over'
                            : r.closed
                              ? OUTCOME_LABEL[r.closed.outcome]
                              : ''}
                        </td>
                        <td>
                          <span className="cc-guardians">
                            <Icon name="users" size={14} />
                            {r.guardians.responding}/{r.guardians.accepted}
                          </span>
                        </td>
                        <td className={r.locationStale ? 'cc-stale' : ''}>
                          {r.sosStatus === 'active' ? ago(r.lastLocationAt) : '—'}
                        </td>
                        <td>{r.owner ? r.owner.name : <span className="cc-muted">nobody</span>}</td>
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
              </div>
            )}
          </div>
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

function Kpi(props: {
  label: string;
  value: number | undefined;
  tone?: 'sos' | 'warn' | 'ok';
  icon: string;
}) {
  return (
    <div className={`cc-kpi ${props.tone ? `cc-kpi-${props.tone}` : ''}`}>
      <span className="cc-kpi-icon">
        <Icon name={props.icon} size={20} />
      </span>
      <div>
        <div className="cc-kpi-value">{props.value ?? '–'}</div>
        <div className="cc-kpi-label">{props.label}</div>
      </div>
    </div>
  );
}
