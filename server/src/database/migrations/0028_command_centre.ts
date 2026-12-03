import { sql, type Kysely } from 'kysely';

/**
 * Command Centre (a separate website for staff who watch active SOS cases).
 * Only structure is added. Nothing is pre-filled: no operators, no notes, no shifts.
 * The first operator is created by a Super Admin in the admin panel.
 *
 * - cc_operators / cc_sessions: sign-in for staff (login ID and password). Separate from admins,
 *   so an operator can never open the admin panel.
 * - cc_case_events: what operators did on a case (claim, note, close, reopen). The SOS record
 *   itself is never changed; a closure is a new row beside it.
 * - cc_shifts: shift start/end with a handover note the next shift acknowledges.
 * - cc_audit_log: every view and action by an operator. Append-only, like the admin audit log.
 */
export async function up(db: Kysely<unknown>): Promise<void> {
  await sql`
    CREATE TABLE cc_operators (
      id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      login_id             text NOT NULL UNIQUE CHECK (login_id ~ '^[a-z0-9][a-z0-9._-]{3,31}$'),
      name                 text NOT NULL,
      role                 text NOT NULL CHECK (role IN ('operator', 'supervisor', 'auditor')),
      region               text NOT NULL DEFAULT 'noida',
      status               text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'disabled')),
      password_hash        text NOT NULL,
      must_change_password boolean NOT NULL DEFAULT true,
      password_expires_at  timestamptz,
      failed_attempts      integer NOT NULL DEFAULT 0,
      locked_until         timestamptz,
      last_login_at        timestamptz,
      created_by           uuid REFERENCES admins ON DELETE SET NULL,
      created_at           timestamptz NOT NULL DEFAULT now(),
      updated_at           timestamptz NOT NULL DEFAULT now()
    );

    CREATE TABLE cc_sessions (
      id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      operator_id  uuid NOT NULL REFERENCES cc_operators ON DELETE CASCADE,
      token_hash   text NOT NULL UNIQUE,
      stage        text NOT NULL DEFAULT 'full' CHECK (stage IN ('change_password', 'full')),
      ip           text,
      user_agent   text,
      created_at   timestamptz NOT NULL DEFAULT now(),
      last_seen_at timestamptz NOT NULL DEFAULT now(),
      expires_at   timestamptz NOT NULL,
      revoked_at   timestamptz
    );
    CREATE INDEX cc_sessions_operator_idx ON cc_sessions (operator_id) WHERE revoked_at IS NULL;

    CREATE TABLE cc_case_events (
      id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      sos_event_id uuid NOT NULL REFERENCES sos_events ON DELETE CASCADE,
      operator_id  uuid REFERENCES cc_operators ON DELETE SET NULL,
      kind         text NOT NULL CHECK (kind IN ('claimed', 'released', 'note', 'closed', 'reopened')),
      outcome      text CHECK (outcome IN ('resolved', 'false_alarm', 'cancelled', 'called_112', 'unreachable')),
      body         text,
      created_at   timestamptz NOT NULL DEFAULT now(),
      CHECK (kind <> 'closed' OR (outcome IS NOT NULL AND body IS NOT NULL)),
      CHECK (kind NOT IN ('note', 'reopened') OR body IS NOT NULL)
    );
    CREATE INDEX cc_case_events_sos_idx ON cc_case_events (sos_event_id, created_at);

    CREATE TABLE cc_shifts (
      id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      operator_id     uuid NOT NULL REFERENCES cc_operators ON DELETE CASCADE,
      started_at      timestamptz NOT NULL DEFAULT now(),
      ended_at        timestamptz,
      handover_note   text,
      acknowledged_by uuid REFERENCES cc_operators ON DELETE SET NULL,
      acknowledged_at timestamptz
    );
    CREATE UNIQUE INDEX cc_shifts_one_open_idx ON cc_shifts (operator_id) WHERE ended_at IS NULL;

    CREATE TABLE cc_audit_log (
      id          bigserial PRIMARY KEY,
      operator_id uuid REFERENCES cc_operators ON DELETE SET NULL,
      login_id    text,
      action      text NOT NULL,
      target_type text,
      target_id   text,
      reason      text,
      ip          text,
      user_agent  text,
      details     jsonb,
      created_at  timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX cc_audit_log_created_idx ON cc_audit_log (created_at DESC);

    CREATE FUNCTION cc_audit_log_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'cc_audit_log is append-only';
    END;
    $$;
    CREATE TRIGGER cc_audit_log_append_only BEFORE UPDATE OR DELETE ON cc_audit_log
      FOR EACH ROW EXECUTE FUNCTION cc_audit_log_append_only();
  `.execute(db);
}

export async function down(db: Kysely<unknown>): Promise<void> {
  await sql`
    DROP TABLE cc_audit_log;
    DROP FUNCTION cc_audit_log_append_only();
    DROP TABLE cc_shifts;
    DROP TABLE cc_case_events;
    DROP TABLE cc_sessions;
    DROP TABLE cc_operators;
  `.execute(db);
}
