import { createGzip } from 'node:zlib';
import type { IncomingMessage, ServerResponse } from 'node:http';

/**
 * Makes the websites load faster, with no extra library:
 * 1. text answers (pages, scripts, styles, JSON) are sent gzip-compressed (about 4 times smaller);
 * 2. built files with a hash in their name (/assets/index-AbC123xy.js) are kept by the browser
 *    for a year, so a second visit does not download them again.
 */
const COMPRESSIBLE = /^(text\/(?!event-stream)|application\/(json|javascript|xml)|image\/svg\+xml)/i;
const HASHED_ASSET = /\/assets\/[^/?]+-[A-Za-z0-9_-]{8,}\.(js|css|woff2?|svg|png|jpe?g|webp)(\?|$)/;

type Next = () => void;
type Chunk = string | Uint8Array;

export function speedUp(req: IncomingMessage, res: ServerResponse, next: Next): void {
  const wantsGzip = /\bgzip\b/.test(String(req.headers['accept-encoding'] ?? ''));
  if (req.method === 'GET' && HASHED_ASSET.test(req.url ?? '')) {
    const setHeader = res.setHeader.bind(res);
    // sendFile sets its own Cache-Control just before sending: ours must win.
    res.setHeader = (name: string, value: number | string | readonly string[]) =>
      setHeader(
        name,
        name.toLowerCase() === 'cache-control' && res.statusCode === 200
          ? 'public, max-age=31536000, immutable'
          : value,
      );
  }
  if (!wantsGzip || req.method === 'HEAD') return next();

  const write = res.write.bind(res) as (c: Chunk, ...a: unknown[]) => boolean;
  const end = res.end.bind(res) as (c?: Chunk, ...a: unknown[]) => ServerResponse;
  let gz: ReturnType<typeof createGzip> | null = null;
  let decided = false;

  const decide = (): void => {
    decided = true;
    const type = String(res.getHeader('Content-Type') ?? '');
    const length = Number(res.getHeader('Content-Length') ?? 0);
    const skip =
      res.getHeader('Content-Encoding') !== undefined ||
      res.statusCode === 204 ||
      res.statusCode === 304 ||
      !COMPRESSIBLE.test(type) ||
      (length > 0 && length < 1024) ||
      /no-transform/i.test(String(res.getHeader('Cache-Control') ?? ''));
    if (skip) return;
    res.setHeader('Content-Encoding', 'gzip');
    res.removeHeader('Content-Length');
    const vary = String(res.getHeader('Vary') ?? '');
    if (!/accept-encoding/i.test(vary)) res.setHeader('Vary', vary ? `${vary}, Accept-Encoding` : 'Accept-Encoding');
    gz = createGzip({ level: 5 });
    gz.on('data', (c: Buffer) => write(c));
    gz.on('end', () => end());
    // A big file is piped in pieces: the sender waits for "drain" on the response, so pass on
    // the compressor's "drain" (without it a file bigger than ~16 KB never finished loading).
    gz.on('drain', () => res.emit('drain'));
  };

  res.write = ((chunk: Chunk, ...args: unknown[]): boolean => {
    if (!decided) decide();
    return gz ? gz.write(chunk) : write(chunk, ...args);
  }) as typeof res.write;

  res.end = ((chunk?: Chunk, ...args: unknown[]): ServerResponse => {
    if (!decided) decide();
    if (!gz) return end(chunk, ...args);
    if (chunk && typeof chunk !== 'function') gz.write(chunk);
    gz.end();
    return res;
  }) as typeof res.end;

  next();
}
