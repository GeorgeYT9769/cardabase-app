package card

import (
	"context"
	"log/slog"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	slogctx "github.com/veqryn/slog-context"
)

// RemoveCard removes the card with the given id from the database.
func RemoveCard(
	ctx context.Context,
	db pgxpool.Conn,
	cardId uuid.UUID,
) error {
	slogctx.Info(ctx, "removing card", slog.Any("cardId", cardId))

	// define the query which will remove the card from the database
	const query = `
		DELETE FROM cards AS card
		WHERE card.id = @id
	`

	// execute the query with the parameters
	_, err := db.Exec(ctx, query, pgx.NamedArgs{
		"id": cardId,
	})

	return err
}
