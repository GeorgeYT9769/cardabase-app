package card

import (
	"context"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	slogctx "github.com/veqryn/slog-context"
)

// List retrieves all cards from the database which have been change within
// a given time-window.
func List(
	ctx context.Context,
	db *pgxpool.Conn,
	changesSince time.Time,
	changesUntil time.Time,
) ([]Card, error) {
	slogctx.Info(ctx, "getting cards",
		slog.Time("changesSince", changesSince),
		slog.Time("changesUntil", changesUntil),
	)

	// define the query which will retrieve the cards from the database.
	const getCardsQuery = `
		SELECT
			card.last_modified_at,
			card.data
		FROM cards AS card
		WHERE card.last_modified_at >= @changes_since AND card.last_modified_at <= @changes_until
		ORDER BY card.last_modified_at DESC
	`

	// execute the query with the parameters
	rows, err := db.Query(ctx, getCardsQuery, pgx.NamedArgs{
		"changes_since": changesSince,
		"changes_until": changesUntil,
	})

	if err != nil {
		return nil, err
	}

	// ensure w close the result stream in the end
	defer rows.Close()

	// define a list of results. Each result is a dynamic object so that the
	// backend does not need to know the schema of the frontend.
	var cards = make([]Card, 0)

	// iterate over all the results and ad them to the cards
	for rows.Next() {
		var (
			lastModifiedAt time.Time
			data           Card
		)
		err := rows.Scan(&lastModifiedAt, &data)

		if err != nil {
			return nil, err
		}

		cards = append(cards, data)
	}

	// check whether reos.Next is false because of error, or because there were
	// no more items
	if err := rows.Err(); err != nil {
		return nil, err
	}

	return cards, nil
}
