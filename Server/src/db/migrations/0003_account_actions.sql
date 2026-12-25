-- Durable explicit intentions. Binding includes credential revision so an old
-- account/offline queue can never write into a newly linked account.
CREATE TABLE account_action (
  user_id uuid NOT NULL REFERENCES hub_user(id) ON DELETE CASCADE,
  binding text NOT NULL,
  entity text NOT NULL CHECK(entity ~ '^(subject|episode):[1-9][0-9]*$'),
  revision bigint NOT NULL CHECK(revision > 0),
  value integer NOT NULL CHECK(value BETWEEN 0 AND 5),
  status text NOT NULL CHECK(status IN ('pending','succeeded','failed')),
  attempts integer NOT NULL DEFAULT 0,
  retry_at timestamptz NOT NULL DEFAULT now(),
  error_code text,
  PRIMARY KEY(user_id,binding,entity)
);
CREATE TABLE account_action_receipt (
  user_id uuid NOT NULL REFERENCES hub_user(id) ON DELETE CASCADE,
  event_id uuid NOT NULL,
  binding text NOT NULL,
  entity text NOT NULL,
  value integer NOT NULL,
  revision bigint NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,event_id)
);
CREATE INDEX account_action_pending ON account_action(retry_at) WHERE status='pending';
