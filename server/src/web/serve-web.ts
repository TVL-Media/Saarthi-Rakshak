import { existsSync, statSync } from 'node:fs';
import { join, resolve } from 'node:path';
import type { INestApplication } from '@nestjs/common';

/** Server routes; everything else can be a page. */
const API = /^\/(v1|admin|g|cc|health)(\/|$)/;
/** Guardian pages from SMS links: /i/<code> (invite) and /l/<code> (live). */
const GUARDIAN_PAGE = /^\/(i|l)\/[A-Za-z0-9_-]+\/?$/;
/** The guardian page is built with `--base=/gw/`, so its files never mix with the admin panel's. */
const GUARDIAN_BASE = '/gw/';
/** The Command Centre website is built with `--base=/ccw/` (its API lives under /cc/). */
const CC_BASE = '/ccw/';
/** Public landing site files (styles, logo) live under /lp/. */
const LANDING_BASE = '/lp/';
/** Pretty addresses for the landing site's pages. */
const LANDING_PAGES: Record<string, string> = {
  '/privacy': 'privacy.html',
  '/terms': 'terms.html',
};
/** An admin who is logged in keeps getting the admin dashboard at "/". */
const ADMIN_COOKIE = /(?:^|;\s*)__Host-sr_admin=/;

export interface WebDirs {
  /** apps/admin/dist */
  admin: string;
  /** apps/guardian-web/dist (built with --base=/gw/) */
  guardian: string;
  /** apps/command-centre/dist (built with --base=/ccw/). Optional: skipped if not built. */
  commandCentre?: string;
  /** apps/landing (plain HTML, no build). Optional: skipped if missing. */
  landing?: string;
}

/** Where the built pages are when the server runs from server/dist. */
export const DEFAULT_WEB_DIRS: WebDirs = {
  admin: resolve(__dirname, '../../../apps/admin/dist'),
  guardian: resolve(__dirname, '../../../apps/guardian-web/dist'),
  commandCentre: resolve(__dirname, '../../../apps/command-centre/dist'),
  landing: resolve(__dirname, '../../../apps/landing'),
};

interface Req {
  method: string;
  path: string;
  headers?: { cookie?: string };
}
interface Res {
  setHeader(name: string, value: string): void;
  sendFile(
    path: string,
    options: { root: string; dotfiles: 'deny' },
    done: (err?: unknown) => void,
  ): void;
}

const isFile = (path: string) => existsSync(path) && statSync(path).isFile();

/**
 * Serves the built admin panel and guardian page from this server (SERVE_WEB=on), so a single
 * address works for everything: the admin login cookie (SameSite=Strict) and the guardian page's
 * live updates need the pages and the API on one site. Server routes always win; unknown page
 * addresses get the admin panel (it shows its own "not found" handling).
 */
export function serveWeb(app: INestApplication, dirs: WebDirs = DEFAULT_WEB_DIRS): void {
  for (const dir of [dirs.admin, dirs.guardian]) {
    if (!isFile(join(dir, 'index.html'))) {
      throw new Error(`SERVE_WEB=on but ${dir}/index.html is missing: build the web pages first.`);
    }
  }
  const cc =
    dirs.commandCentre && isFile(join(dirs.commandCentre, 'index.html'))
      ? dirs.commandCentre
      : undefined;
  const landing =
    dirs.landing && isFile(join(dirs.landing, 'index.html')) ? dirs.landing : undefined;
  app.use((req: Req, res: Res, next: (err?: unknown) => void) => {
    if ((req.method !== 'GET' && req.method !== 'HEAD') || API.test(req.path)) return next();

    let root = dirs.admin;
    let file = 'index.html';
    const landingPage = landing ? LANDING_PAGES[req.path.replace(/(.)\/$/, '$1')] : undefined;
    if (landing && landingPage) {
      root = landing;
      file = landingPage;
    } else if (landing && req.path === '/' && !ADMIN_COOKIE.test(req.headers?.cookie ?? '')) {
      // Visitors land on the public site; a logged-in admin still gets the dashboard.
      root = landing;
      res.setHeader('Vary', 'Cookie');
    } else if (landing && req.path.startsWith(LANDING_BASE)) {
      root = landing;
      file = req.path.slice(LANDING_BASE.length);
      res.setHeader('Cache-Control', 'no-cache');
      return res.sendFile(file, { root, dotfiles: 'deny' }, (err) => {
        if (err) next();
      });
    } else if (GUARDIAN_PAGE.test(req.path)) {
      root = dirs.guardian;
    } else if (cc && (req.path === '/ccw' || req.path.startsWith(CC_BASE))) {
      root = cc;
      const name = req.path.slice(CC_BASE.length);
      // Files with an extension are built files; anything else is the page itself.
      if (name && /\.[A-Za-z0-9]+$/.test(name)) file = name;
    } else if (req.path.startsWith(GUARDIAN_BASE)) {
      root = dirs.guardian;
      file = req.path.slice(GUARDIAN_BASE.length);
    } else if (req.path !== '/' && isFile(join(dirs.admin, req.path))) {
      file = req.path.slice(1);
    }
    // Pages must always be fresh; built files have a hash in their name.
    res.setHeader(
      'Cache-Control',
      file === 'index.html' || root === landing ? 'no-cache' : 'public, max-age=31536000, immutable',
    );
    // sendFile with `root` refuses paths that leave the folder ("..").
    res.sendFile(file, { root, dotfiles: 'deny' }, (err) => {
      if (err) next();
    });
  });
}
