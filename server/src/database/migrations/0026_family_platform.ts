import { sql, type Kysely } from 'kysely';

/**
 * Family-safety platform: Safe Meetings, child device pairing and permission status, screen time
 * and gaming limits, website protection, and the rules-based AI risk pipeline.
 * Only structure and configuration (the first AI rule set) are added. Nothing is pre-filled:
 * no meetings, devices, usage, blocked domains, indicators, alerts or test cases.
 */
export async function up(db: Kysely<unknown>): Promise<void> {
  await sql`
    -- ---- Safe Meetings ----
    CREATE TABLE safe_meetings (
      id               uuid PRIMARY KEY,
      user_id          uuid NOT NULL REFERENCES users ON DELETE CASCADE,
      title            text NOT NULL,
      place_label      text,
      meet_at          timestamptz NOT NULL,
      check_in_by      timestamptz NOT NULL,
      status           text NOT NULL DEFAULT 'scheduled'
                       CHECK (status IN ('scheduled', 'checked_in', 'missed', 'cancelled')),
      notify_guardians boolean NOT NULL DEFAULT true,
      shared_at        timestamptz,
      checked_in_at    timestamptz,
      missed_alerted_at timestamptz,
      created_at       timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX safe_meetings_user_idx ON safe_meetings (user_id, meet_at DESC);
    CREATE INDEX safe_meetings_due_idx ON safe_meetings (check_in_by) WHERE status = 'scheduled';

    -- ---- Child devices: pairing and permission status ----
    CREATE TABLE pairing_codes (
      code_hash  text PRIMARY KEY,
      link_id    uuid NOT NULL REFERENCES child_links ON DELETE CASCADE,
      created_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
      expires_at timestamptz NOT NULL,
      used_at    timestamptz,
      created_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE TABLE child_devices (
      id           uuid PRIMARY KEY,
      link_id      uuid NOT NULL REFERENCES child_links ON DELETE CASCADE,
      device_key   text NOT NULL,
      platform     text NOT NULL CHECK (platform IN ('android', 'ios')),
      model        text,
      app_version  text,
      status       text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'revoked')),
      paired_at    timestamptz NOT NULL DEFAULT now(),
      last_seen_at timestamptz NOT NULL DEFAULT now(),
      revoked_at   timestamptz,
      UNIQUE (link_id, device_key)
    );
    CREATE TABLE device_permissions (
      device_id  uuid NOT NULL REFERENCES child_devices ON DELETE CASCADE,
      permission text NOT NULL,
      status     text NOT NULL CHECK (status IN ('granted', 'denied', 'restricted', 'unknown')),
      updated_at timestamptz NOT NULL DEFAULT now(),
      PRIMARY KEY (device_id, permission)
    );

    -- ---- Screen time and gaming ----
    CREATE TABLE usage_daily (
      device_id      uuid NOT NULL REFERENCES child_devices ON DELETE CASCADE,
      day            date NOT NULL,
      app_identifier text NOT NULL,
      app_label      text,
      category       text NOT NULL DEFAULT 'other',
      seconds        integer NOT NULL CHECK (seconds >= 0 AND seconds <= 86400),
      updated_at     timestamptz NOT NULL DEFAULT now(),
      PRIMARY KEY (device_id, day, app_identifier)
    );
    CREATE TABLE screen_time_rules (
      id             uuid PRIMARY KEY,
      link_id        uuid NOT NULL REFERENCES child_links ON DELETE CASCADE,
      rule_type      text NOT NULL CHECK (rule_type IN ('daily_limit', 'category_limit', 'app_limit', 'bedtime')),
      category       text,
      app_identifier text,
      limit_minutes  integer CHECK (limit_minutes BETWEEN 1 AND 1440),
      start_time     time,
      end_time       time,
      enabled        boolean NOT NULL DEFAULT true,
      created_at     timestamptz NOT NULL DEFAULT now(),
      CONSTRAINT rule_shape CHECK (
        (rule_type = 'bedtime' AND start_time IS NOT NULL AND end_time IS NOT NULL) OR
        (rule_type = 'daily_limit' AND limit_minutes IS NOT NULL) OR
        (rule_type = 'category_limit' AND limit_minutes IS NOT NULL AND category IS NOT NULL) OR
        (rule_type = 'app_limit' AND limit_minutes IS NOT NULL AND app_identifier IS NOT NULL))
    );
    CREATE INDEX screen_time_rules_link_idx ON screen_time_rules (link_id);

    -- ---- Website protection: only blocked attempts are kept, never browsing history ----
    CREATE TABLE web_rules (
      id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      link_id    uuid REFERENCES child_links ON DELETE CASCADE,
      domain     text NOT NULL CHECK (domain = lower(domain)),
      action     text NOT NULL CHECK (action IN ('block', 'allow')),
      source     text NOT NULL CHECK (source IN ('parent', 'admin')),
      created_by uuid,
      created_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE UNIQUE INDEX web_rules_unique ON web_rules
      (coalesce(link_id, '00000000-0000-0000-0000-000000000000'::uuid), domain);
    CREATE TABLE web_events (
      id          bigserial PRIMARY KEY,
      device_id   uuid NOT NULL REFERENCES child_devices ON DELETE CASCADE,
      link_id     uuid NOT NULL REFERENCES child_links ON DELETE CASCADE,
      domain      text NOT NULL,
      reason      text NOT NULL,
      occurred_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX web_events_link_idx ON web_events (link_id, occurred_at DESC);
    CREATE TABLE threat_indicators (
      id         bigserial PRIMARY KEY,
      indicator  text NOT NULL CHECK (indicator = lower(indicator)),
      kind       text NOT NULL CHECK (kind IN ('domain', 'url')),
      category   text NOT NULL,
      confidence smallint NOT NULL CHECK (confidence BETWEEN 1 AND 100),
      source     text NOT NULL,
      expires_at timestamptz,
      created_at timestamptz NOT NULL DEFAULT now(),
      UNIQUE (indicator, source)
    );

    -- ---- AI risk pipeline (rules first; a classifier can be added behind the same schema) ----
    CREATE TABLE ai_rule_sets (
      version    text PRIMARY KEY,
      config     jsonb NOT NULL,
      active     boolean NOT NULL DEFAULT false,
      created_by uuid,
      created_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE UNIQUE INDEX ai_rule_sets_one_active ON ai_rule_sets ((true)) WHERE active;
    -- A prediction is never a verified incident: status says what a person decided.
    CREATE TABLE ai_alerts (
      id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      user_id       uuid NOT NULL REFERENCES users ON DELETE CASCADE,
      link_id       uuid REFERENCES child_links ON DELETE SET NULL,
      kind          text NOT NULL,
      band          text NOT NULL CHECK (band IN ('low', 'moderate', 'high', 'critical')),
      risk_score    smallint NOT NULL,
      confidence    text NOT NULL CHECK (confidence IN ('low', 'medium', 'high')),
      model_version text NOT NULL,
      signals       jsonb NOT NULL,
      excerpt       text,
      status        text NOT NULL DEFAULT 'new'
                    CHECK (status IN ('new', 'reviewed', 'false_positive', 'confirmed_by_person')),
      reviewed_by   uuid,
      reviewed_at   timestamptz,
      created_at    timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX ai_alerts_queue_idx ON ai_alerts (created_at DESC) WHERE status = 'new';
    CREATE TABLE ai_feedback (
      id         uuid PRIMARY KEY,
      alert_id   uuid NOT NULL REFERENCES ai_alerts ON DELETE CASCADE,
      user_id    uuid NOT NULL REFERENCES users ON DELETE CASCADE,
      verdict    text NOT NULL CHECK (verdict IN ('correct', 'false_positive', 'missed')),
      created_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE TABLE ai_test_cases (
      id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      text          text NOT NULL,
      expected_kind text,
      expected_band text NOT NULL CHECK (expected_band IN ('low', 'moderate', 'high', 'critical')),
      note          text,
      created_by    uuid,
      created_at    timestamptz NOT NULL DEFAULT now()
    );

    -- The first rule set is configuration, not sample data. Thresholds are also admin settings.
    INSERT INTO ai_rule_sets (version, config, active) VALUES ('rules-v1', '{}', true);
  `.execute(db);
}

export async function down(db: Kysely<unknown>): Promise<void> {
  await sql`
    DROP TABLE IF EXISTS ai_test_cases, ai_feedback, ai_alerts, ai_rule_sets, threat_indicators,
      web_events, web_rules, screen_time_rules, usage_daily, device_permissions, child_devices,
      pairing_codes, safe_meetings CASCADE;
  `.execute(db);
}
