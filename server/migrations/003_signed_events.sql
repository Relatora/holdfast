-- What a phone signed, to the letter. Kept as TEXT beside the payload: JSONB
-- puts keys in an order of its own, and the signature would no longer fit.
-- NULL for events from before signing, and for the official feeds.
ALTER TABLE events ADD COLUMN IF NOT EXISTS signed TEXT;
ALTER TABLE events ADD COLUMN IF NOT EXISTS sig    TEXT;
ALTER TABLE events ADD COLUMN IF NOT EXISTS signer TEXT;
