import type { INestApplication } from '@nestjs/common';
import type { IncomingMessage, ServerResponse } from 'node:http';
import type { Env } from './config/env.schema';
import { speedUp } from './http-speed';

interface SecurityResponse {
  setHeader(name: string, value: string): void;
}

/** Settings shared by the real server (main.ts) and the end-to-end tests. */
export function configureApp(app: INestApplication, env: Env): void {
  // Strict CORS: only the admin panel's and the Command Centre website's origins may call the API from a browser, with cookies.
  app.enableCors({
    origin: (origin: string | undefined, callback: (err: Error | null, allow?: boolean) => void) =>
      callback(null, origin === env.ADMIN_PANEL_ORIGIN || origin === env.COMMAND_CENTRE_ORIGIN),
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
    allowedHeaders: ['Content-Type'],
    maxAge: 600,
  });

  // Behind DigitalOcean's load balancer (or Render) the client's address comes from
  // X-Forwarded-For.
  const hops = env.TRUST_PROXY_HOPS ?? (env.NODE_ENV === 'production' ? 1 : 0);
  if (hops > 0) {
    const express = app.getHttpAdapter().getInstance() as {
      set(key: string, value: unknown): void;
    };
    express.set('trust proxy', hops);
  }

  // Basic security headers on every answer (OWASP "security misconfiguration"). No library is needed.
  // No Content-Security-Policy here: the admin panel and guardian pages are built files that load
  // Google Maps, so a policy for them belongs with the hosting set-up.
  const express2 = app.getHttpAdapter().getInstance() as {
    disable(key: string): void;
    use(fn: (req: unknown, res: SecurityResponse, next: () => void) => void): void;
  };
  express2.disable('x-powered-by');
  // Smaller, cacheable answers: the Command Centre and admin sites load much faster.
  (express2 as unknown as { use(fn: (req: IncomingMessage, res: ServerResponse, next: () => void) => void): void }).use(
    speedUp,
  );
  express2.use((_req, res, next) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('X-Frame-Options', 'DENY');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
    res.setHeader('Cross-Origin-Resource-Policy', 'same-site');
    if (env.NODE_ENV === 'production') {
      res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    }
    next();
  });
}
