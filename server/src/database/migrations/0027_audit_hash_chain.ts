import { sql, type Kysely } from 'kysely';

/**
 * Tamper-evident audit log. Every new row stores the hash of the row before it and its own hash,
 * so changing, removing or re-ordering an old row breaks the chain from that point on.
 * The append-only trigger already refuses UPDATE and DELETE; this lets a Super Admin prove that
 * nothing was changed by someone with direct database access. Rows written before this migration
 * have no hash and are left alone: the chain starts at the first new row.
 * The hash is made inside the database, so no code path can write an audit row without it.
 */
export async function up(db: Kysely<unknown>): Promise<void> {
  await sql`
    ALTER TABLE audit_log ADD COLUMN chain_no bigint, ADD COLUMN prev_hash text, ADD COLUMN row_hash text;
    CREATE UNIQUE INDEX audit_log_chain_no_idx ON audit_log (chain_no) WHERE chain_no IS NOT NULL;

    CREATE FUNCTION audit_row_hash(
      prev text, id text, admin_id text, action text, target_type text, target_id text, reason text,
      ip text, user_agent text, session_id text, status_code text, details text, created_at timestamptz
    ) RETURNS text LANGUAGE sql STABLE AS $$
      SELECT encode(sha256(convert_to(
        concat_ws('|', coalesce(prev, 'GENESIS'), id, coalesce(admin_id, ''), action, coalesce(target_type, ''),
                  coalesce(target_id, ''), coalesce(reason, ''), coalesce(ip, ''), coalesce(user_agent, ''),
                  coalesce(session_id, ''), coalesce(status_code, ''), coalesce(details, ''),
                  to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')),
        'UTF8')), 'hex')
    $$;

    CREATE FUNCTION audit_log_chain() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE last_no bigint; last_hash text;
    BEGIN
      -- One writer at a time, so two rows can never claim the same place in the chain.
      PERFORM pg_advisory_xact_lock(727401);
      SELECT chain_no, row_hash INTO last_no, last_hash FROM audit_log
       WHERE chain_no IS NOT NULL ORDER BY chain_no DESC LIMIT 1;
      NEW.chain_no := coalesce(last_no, 0) + 1;
      NEW.prev_hash := last_hash;
      NEW.row_hash := audit_row_hash(NEW.prev_hash, NEW.id::text, NEW.admin_id::text, NEW.action, NEW.target_type,
        NEW.target_id, NEW.reason, NEW.ip::text, NEW.user_agent, NEW.session_id::text, NEW.status_code::text,
        NEW.details::text, NEW.created_at);
      RETURN NEW;
    END;
    $$;
    CREATE TRIGGER audit_log_chain BEFORE INSERT ON audit_log
      FOR EACH ROW EXECUTE FUNCTION audit_log_chain();
  `.execute(db);
}

export async function down(db: Kysely<unknown>): Promise<void> {
  await sql`
    DROP TRIGGER audit_log_chain ON audit_log;
    DROP FUNCTION audit_log_chain();
    DROP FUNCTION audit_row_hash(text, text, text, text, text, text, text, text, text, text, text, text, timestamptz);
    DROP INDEX audit_log_chain_no_idx;
    ALTER TABLE audit_log DROP COLUMN chain_no, DROP COLUMN prev_hash, DROP COLUMN row_hash;
  `.execute(db);
}
