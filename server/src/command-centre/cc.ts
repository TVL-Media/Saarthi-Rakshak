import { createHash, randomBytes } from 'node:crypto';
import { z } from 'zod';
import type { CcOutcome, CcRole } from '../database/types';

/** Security limits for the Command Centre website. Fixed in code on purpose (see docs/decisions.md). */
export const CC_COOKIE = '__Host-sr_cc';
export const CC_IDLE_MINUTES = 30;
export const CC_SESSION_MAX_HOURS = 12;
export const CC_LOCKOUT_FAILURES = 5;
export const CC_LOCKOUT_MINUTES = 15;
export const CC_TEMP_PASSWORD_HOURS = 24;
export const CC_LOGIN_FAILED = 'Login failed. Check your details or try again later.';

export const CC_ROLES = ['operator', 'supervisor', 'auditor'] as const satisfies readonly CcRole[];
export const CC_OUTCOMES = [
  'resolved',
  'false_alarm',
  'cancelled',
  'called_112',
  'unreachable',
] as const satisfies readonly CcOutcome[];

export interface AuthedOperator {
  id: string;
  loginId: string;
  name: string;
  role: CcRole;
  region: string;
  sessionId: string;
  stage: 'change_password' | 'full';
}

export function hashToken(token: string): string {
  return createHash('sha256').update(token).digest('hex');
}

export function newToken(): string {
  return randomBytes(32).toString('base64url');
}

export function ccCookie(token: string, maxAgeSeconds: number): string {
  return `${CC_COOKIE}=${token}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=${maxAgeSeconds}`;
}

export const loginIdSchema = z
  .string()
  .trim()
  .toLowerCase()
  .regex(/^[a-z0-9][a-z0-9._-]{3,31}$/, {
    error: 'Login ID: 4 to 32 letters, numbers, dot, dash or underscore',
  });

export const nameSchema = z.string().trim().min(2, { error: 'Enter a name' }).max(80);

export const CC_PASSWORD_MIN = 12;
export function ccPasswordProblem(password: string, loginId: string): string | null {
  if (password.length < CC_PASSWORD_MIN) {
    return `Password must be at least ${CC_PASSWORD_MIN} characters`;
  }
  if (password.length > 128) return 'Password must be at most 128 characters';
  if (password.toLowerCase().includes(loginId.toLowerCase())) {
    return 'Password must not contain your login ID';
  }
  return null;
}
