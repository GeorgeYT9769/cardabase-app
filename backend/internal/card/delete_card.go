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

// Delete marks the card with the given id as deleted.
//
// The card is not removed: it stays behind, without its data, so the other
// devices see the deletion when they list what changed. Deleting a card the
// server does not have leaves such a marker too, which is what makes
// deleting idempotent: a device which deletes a card that never reached the
// server still tells the other devices about it. user is who deletes it: it is
// recorded as the creator only when the marker is all there is of the card.
func Delete(
	ctx context.Context,
	db *pgxpool.Conn,
	user string,
	cardId uuid.UUID,
) error {
	slogctx.Info(ctx, "deleting card", slog.Any("cardId", cardId))

	now := time.Now().UTC().Truncate(time.Microsecond)

	const deleteCardQuery = `
		INSERT INTO cards ( id, last_modified_at, deleted, data, created_by )
		VALUES ( @id, @last_modified_at, TRUE, NULL, @user )
		ON CONFLICT (id) DO UPDATE SET
			last_modified_at = EXCLUDED.last_modified_at,
			deleted = TRUE,
			data = NULL
	`

	_, err := db.Exec(ctx, deleteCardQuery, pgx.NamedArgs{
		"id":               cardId,
		"last_modified_at": now,
		"user":             user,
	})

	return err
}
