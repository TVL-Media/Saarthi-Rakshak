import { sql, type Kysely } from 'kysely';

/**
 * Case numbers for the Command Centre: CC-0001, CC-0002, ... instead of a random code.
 * Every SOS gets the next number when it starts. SOS that already exist are numbered once, in the
 * order they started. The number is only a label: ids and all other facts are unchanged.
 */
export async function up(db: Kysely<unknown>): Promise<void> {
  await sql`
    CREATE SEQUENCE sos_case_no_seq;
    ALTER TABLE sos_events ADD COLUMN case_no bigint;

    WITH numbered AS (
      SELECT id, row_number() OVER (ORDER BY started_at, id) AS n FROM sos_events
    )
    UPDATE sos_events s SET case_no = numbered.n FROM numbered WHERE s.id = numbered.id;

    SELECT setval('sos_case_no_seq', coalesce((SELECT max(case_no) FROM sos_events), 0) + 1, false);
    ALTER TABLE sos_events
      ALTER COLUMN case_no SET DEFAULT nextval('sos_case_no_seq'),
      ALTER COLUMN case_no SET NOT NULL;
    ALTER SEQUENCE sos_case_no_seq OWNED BY sos_events.case_no;
    CREATE UNIQUE INDEX sos_events_case_no_idx ON sos_events (case_no);
  `.execute(db);
}

export async function down(db: Kysely<unknown>): Promise<void> {
  await sql`
    DROP INDEX sos_events_case_no_idx;
    ALTER TABLE sos_events DROP COLUMN case_no;
    DROP SEQUENCE IF EXISTS sos_case_no_seq;
  `.execute(db);
}
