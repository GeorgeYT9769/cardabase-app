package card

import (
	"context"
	"log/slog"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	slogctx "github.com/veqryn/slog-context"
)

// cursorOverlap is how far before the moment of listing the returned cursor
// lies. A save takes its timestamp before it commits, so a save which is still
// committing while the list is read carries a timestamp from before the read
// and only becomes visible after it. Starting the next list a little earlier
// picks it up; the changes made in the overlap are returned twice, which is
// harmless because applying a change twice changes nothing.
const cursorOverlap = 10 * time.Second

// ListChanges retrieves the changes made to the cards at or after changesSince,
// deletions included, oldest change first. A zero changesSince returns every
// card.
//
// The returned cursor is the changesSince to pass on the next call to see
// only what changed after this one.
func ListChanges(
	ctx context.Context,
	db *pgxpool.Conn,
	changesSince time.Time,
) (changes []Change, cursor time.Time, err error) {
	slogctx.Info(ctx, "listing card changes", slog.Time("changesSince", changesSince))

	cursor = time.Now().UTC().Add(-cursorOverlap)

	const listChangesQuery = `
		SELECT
			card.id,
			card.last_modified_at,
			card.deleted,
			card.data
		FROM cards AS card
		WHERE card.last_modified_at >= @changes_since
		ORDER BY card.last_modified_at ASC
	`

	rows, err := db.Query(ctx, listChangesQuery, pgx.NamedArgs{
		"changes_since": changesSince,
	})
	if err != nil {
		return nil, time.Time{}, err
	}
	defer rows.Close()

	changes = make([]Change, 0)
	for rows.Next() {
		var (
			id     string
			change Change
		)
		if err := rows.Scan(&id, &change.ModifiedAt, &change.Deleted, &change.Data); err != nil {
			return nil, time.Time{}, err
		}

		// the column is text, but only uuids are ever written to it: the api
		// takes the id as a uuid.
		change.ID, err = uuid.Parse(id)
		if err != nil {
			return nil, time.Time{}, err
		}

		changes = append(changes, change)
	}

	// rows.Next also returns false when reading failed half-way.
	if err := rows.Err(); err != nil {
		return nil, time.Time{}, err
	}

	return changes, cursor, nil
}
