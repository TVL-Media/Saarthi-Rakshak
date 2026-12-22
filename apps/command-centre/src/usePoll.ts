import { useCallback, useEffect, useRef, useState } from 'react';
import { api, ApiError } from './api';

/**
 * Loads a path now and then every few seconds. The first load is a real "opened" visit (the server
 * writes it to the audit log); the refreshes add ?refresh=1 so they are not logged.
 * `lastOkAt` lets the page show a "live updates stopped" banner when the server cannot be reached.
 */
export function usePoll<T>(
  path: string | null,
  onSessionLost: (error: ApiError) => void,
  everyMs = 5000,
) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<ApiError | Error | null>(null);
  const [lastOkAt, setLastOkAt] = useState<number | null>(null);
  const first = useRef(true);
  const lost = useRef(onSessionLost);
  lost.current = onSessionLost;

  const load = useCallback(
    async (refresh: boolean) => {
      if (!path) return;
      const sep = path.includes('?') ? '&' : '?';
      try {
        const result = await api<T>(refresh ? `${path}${sep}refresh=1` : path);
        setData(result);
        setError(null);
        setLastOkAt(Date.now());
      } catch (e) {
        if (e instanceof ApiError && e.sessionReason) lost.current(e);
        setError(e instanceof Error ? e : new Error('Failed'));
      }
    },
    [path],
  );

  useEffect(() => {
    setData(null);
    setError(null);
    first.current = true;
    if (!path) return;
    void load(false);
    // No refresh while the tab is in the background; one at once when it comes back.
    const timer = setInterval(() => {
      if (!document.hidden) void load(true);
    }, everyMs);
    const onVisible = () => {
      if (!document.hidden) void load(true);
    };
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [path, load, everyMs]);

  return { data, error, lastOkAt, reload: () => load(true) };
}
