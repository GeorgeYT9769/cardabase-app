CREATE TABLE IF NOT EXISTS cards
(
    id               TEXT PRIMARY KEY,
    last_modified_at TIMESTAMPTZ NOT NULL,
    -- a deleted card is remembered as deleted rather than forgotten, so the
    -- other devices learn about the deletion when they ask what changed. Its
    -- data is gone.
    deleted          BOOLEAN     NOT NULL DEFAULT FALSE,
    data             JSONB,
    -- the `sub` of the token the card was first saved (or deleted) with. Set
    -- once and never changed. Nothing reads it yet: it is kept to tell who
    -- added a card, and for e.g. private cards later on.
    created_by       TEXT        NOT NULL
);

-- "What changed since..." is the query every sync starts with.
CREATE INDEX IF NOT EXISTS cards_last_modified_at ON cards (last_modified_at);
