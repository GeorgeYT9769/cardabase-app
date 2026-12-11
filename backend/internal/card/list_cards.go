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

// ListChanges retrieves the changes made to the cards at or after changesSince,
// deletions included, oldest change first. A zero changesSince returns every
// card.
//
// The returned cursor is the changesSince to pass on the next call to see
// only what changed after this one. No change is ever skipped by doing so:
//
//   - SaveCard and Delete take the time of their change from the clock of the
//     database while their statement holds a ROW EXCLUSIVE lock on the table,
//     which it keeps until it commits.
//   - The list takes a SHARE lock on the table first, which waits for every
//     write that holds that lock to commit, and keeps new ones out until the
//     list is read. Only then is the cursor taken, from the same clock.
//
// So every change from before the cursor was committed before the list was
// read and is in it, and every change the list does not show is from after the
// cursor and is in the next one.
func ListChanges(
	ctx context.Context,
	db *pgxpool.Conn,
	changesSince time.Time,
) (changes []Change, cursor time.Time, err error) {
	slogctx.Info(ctx, "listing card changes", slog.Time("changesSince", changesSince))

	err = pgx.BeginFunc(ctx, db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `LOCK TABLE cards IN SHARE MODE`); err != nil {
			return err
		}

		if err := tx.QueryRow(ctx, `SELECT clock_timestamp()`).Scan(&cursor); err != nil {
			return err
		}

		changes, err = listChangesSince(ctx, tx, changesSince)
		return err
	})
	if err != nil {
		return nil, time.Time{}, err
	}

	return changes, cursor, nil
}

func listChangesSince(ctx context.Context, tx pgx.Tx, changesSince time.Time) ([]Change, error) {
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

	rows, err := tx.Query(ctx, listChangesQuery, pgx.NamedArgs{
		"changes_since": changesSince,
	})
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	changes := make([]Change, 0)
	for rows.Next() {
		var (
			id     string
			change Change
		)
		if err := rows.Scan(&id, &change.ModifiedAt, &change.Deleted, &change.Data); err != nil {
			return nil, err
		}

		// the column is text, but only uuids are ever written to it: the api
		// takes the id as a uuid.
		change.ID, err = uuid.Parse(id)
		if err != nil {
			return nil, err
		}

		changes = append(changes, change)
	}

	// rows.Next also returns false when reading failed half-way.
	if err := rows.Err(); err != nil {
		return nil, err
	}

	return changes, nil
}
