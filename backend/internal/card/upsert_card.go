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

// SaveCard ensures a card exists in the database with the given cardId and
// data. If an entry already exists with the given cardId, it is overwritten.
//
// The data is a map[string]any. This represents a dynamic object so that the
// backend does not need to know the schema of the frontend.
func SaveCard(
	ctx context.Context,
	db *pgxpool.Conn,
	cardId uuid.UUID,
	card Card,
) error {
	slogctx.Info(ctx, "adding/updating card", slog.Any("cardId", cardId))

	now := time.Now().UTC().Truncate(time.Microsecond)

	// add the `id` and `lastModifiedAt` properties to the data. This ensures
	// they are correctly set in the data and the columns to keep things consistent.
	card.SetID(cardId)
	card.SetLastModifiedAt(now)

	// define the SQL query which will upsert the card in the database.
	const upsertCardQuery = `
		INSERT INTO cards ( id, last_modified_at, data )
		VALUES ( @id, @last_modified_at, @data::jsonb )
		ON CONFLICT (id) DO UPDATE SET
			last_modified_at = EXCLUDED.last_modified_at,
			data = EXCLUDED.data
    `

	// execute the query with the parameters.
	_, err := db.Exec(ctx, upsertCardQuery, pgx.NamedArgs{
		"id":               cardId,
		"last_modified_at": now,
		"data":             card,
	})

	return err
}
