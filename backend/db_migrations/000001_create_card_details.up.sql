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
    created_by       TEXT        NOT NULL,
    -- the `lastModifiedAt` of the card as the app sent it: when the card was
    -- last edited on a device. A save of an older edit than this is refused,
    -- so two devices which upload at the same time cannot have the older edit
    -- win. NULL when the app did not say; such a card can be overwritten by
    -- anything.
    edited_at        TIMESTAMPTZ
);

-- "What changed since..." is the query every sync starts with.
CREATE INDEX IF NOT EXISTS cards_last_modified_at ON cards (last_modified_at);
