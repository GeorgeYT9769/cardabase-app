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

// SaveCard ensures there is a card with the given cardId and data. A card which
// already has that id, deleted or not, is overwritten. user is who saves it: it
// is recorded as the creator when the card is new, and left alone otherwise.
//
// The data is a map[string]any. This represents a dynamic object so that the
// backend does not need to know the schema of the frontend.
func SaveCard(
	ctx context.Context,
	db *pgxpool.Conn,
	user string,
	cardId uuid.UUID,
	card Card,
) error {
	slogctx.Info(ctx, "adding/updating card", slog.Any("cardId", cardId))

	now := time.Now().UTC().Truncate(time.Microsecond)

	// the id in the data is made to match the id the card is saved under, so
	// the two cannot disagree. Everything else in it, the `lastModifiedAt` of
	// the app included, is the app's business and kept as it was sent.
	card.SetID(cardId)

	const upsertCardQuery = `
		INSERT INTO cards ( id, last_modified_at, deleted, data, created_by )
		VALUES ( @id, @last_modified_at, FALSE, @data::jsonb, @user )
		ON CONFLICT (id) DO UPDATE SET
			last_modified_at = EXCLUDED.last_modified_at,
			deleted = FALSE,
			data = EXCLUDED.data
    `

	_, err := db.Exec(ctx, upsertCardQuery, pgx.NamedArgs{
		"id":               cardId,
		"last_modified_at": now,
		"data":             card,
		"user":             user,
	})

	return err
}
