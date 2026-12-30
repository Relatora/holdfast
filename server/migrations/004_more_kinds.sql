-- Allow "sample" events (soil and radiation readings), which the check has
-- refused until now, and "sign" events: a traffic light or a stop sign that the
-- map doesn't have. Idempotent.
ALTER TABLE events DROP CONSTRAINT IF EXISTS events_kind_check;
ALTER TABLE events ADD CONSTRAINT events_kind_check
    CHECK (kind IN ('report', 'vote', 'credential', 'sample', 'sign'));
