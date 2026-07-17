CREATE TABLE IF NOT EXISTS sales_events (
  id TEXT PRIMARY KEY,
  event_name TEXT NOT NULL,
  funnel TEXT,
  source TEXT,
  analytics_session_id TEXT,
  stripe_session_id TEXT,
  checkout_status TEXT,
  payment_status TEXT,
  order_id TEXT,
  license_id TEXT,
  trial_id TEXT,
  amount_total INTEGER,
  currency TEXT,
  app_version TEXT,
  path TEXT,
  landing_path TEXT,
  referrer TEXT,
  utm_source TEXT,
  utm_medium TEXT,
  utm_campaign TEXT,
  utm_term TEXT,
  utm_content TEXT,
  country TEXT,
  metadata_json TEXT,
  dedupe_key TEXT UNIQUE,
  occurred_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_sales_events_event_time ON sales_events(event_name, occurred_at);
CREATE INDEX IF NOT EXISTS idx_sales_events_funnel_time ON sales_events(funnel, occurred_at);
CREATE INDEX IF NOT EXISTS idx_sales_events_stripe_session ON sales_events(stripe_session_id);
CREATE INDEX IF NOT EXISTS idx_sales_events_analytics_session ON sales_events(analytics_session_id);
CREATE INDEX IF NOT EXISTS idx_sales_events_trial_id ON sales_events(trial_id);
CREATE INDEX IF NOT EXISTS idx_sales_events_license_id ON sales_events(license_id);
CREATE INDEX IF NOT EXISTS idx_sales_events_utm_campaign ON sales_events(utm_campaign, occurred_at);
CREATE INDEX IF NOT EXISTS idx_sales_events_landing_path ON sales_events(landing_path, occurred_at);
