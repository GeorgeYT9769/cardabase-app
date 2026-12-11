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

// Get retrieves the card with the given cardId from the database. If there is
// no such card, or it was deleted, ErrNotFound is returned.
func Get(
	ctx context.Context,
	db *pgxpool.Conn,
	cardId uuid.UUID,
) (Card, error) {
	slogctx.Info(ctx, "getting card", slog.Any("cardId", cardId))

	const getCardQuery = `
		SELECT card.data
		FROM cards AS card
		WHERE card.id = @id AND NOT card.deleted`

	row := db.QueryRow(ctx, getCardQuery, pgx.NamedArgs{
		"id": cardId,
	})

	var data Card
	err := row.Scan(&data)

	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}

	return data, nil
}
