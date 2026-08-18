package card

import (
	"context"
	"errors"
	"log/slog"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	slogctx "github.com/veqryn/slog-context"
)

// Get retrieves the card with the given cardId from the database. If the
// card does not exist a ErrNotFound is returned.
func Get(
	ctx context.Context,
	db *pgxpool.Conn,
	cardId uuid.UUID,
) (Card, error) {
	slogctx.Info(ctx, "getting card", slog.Any("cardId", cardId))

	// define the query which will retrieve the card from the database
	const getCardQuery = `
		SELECT card.id, card.data
		FROM cards AS card
		WHERE card.id = @id`

	// execute the query with the parameters
	rows := db.QueryRow(ctx, getCardQuery, pgx.NamedArgs{"id": cardId})

	var (
		id   string
		data Card
	)

	// read the first row of the received result-set.
	err := rows.Scan(&id, &data)

	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}

	return data, nil
}
