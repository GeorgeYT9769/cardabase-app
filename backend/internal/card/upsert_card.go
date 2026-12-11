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
// Of two edits of a card the more recent one wins, by the LastModifiedAt the
// app keeps in the card: saving an edit which is older than the one the server
// has fails with ErrOutdated. Two devices which both fetched a card and both
// edited it can upload in either order, and the older edit cannot overwrite
// the newer one on the way. A deleted card, a card without a LastModifiedAt,
// and saving a card without one, are not compared: an edit always wins from a
// deletion, and there is nothing to compare the others by.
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

	// the id in the data is made to match the id the card is saved under, so
	// the two cannot disagree. Everything else in it is the app's business and
	// kept as it was sent.
	card.SetID(cardId)

	var editedAt *time.Time
	if lastModifiedAt, ok := card.LastModifiedAt(); ok {
		editedAt = &lastModifiedAt
	}

	// The time of the change is the clock of the database at the moment the
	// row is written, while this statement holds its lock on the table. That
	// is what makes the cursor of ListChanges safe; see there.
	const upsertCardQuery = `
		INSERT INTO cards ( id, last_modified_at, edited_at, deleted, data, created_by )
		VALUES ( @id, clock_timestamp(), @edited_at, FALSE, @data::jsonb, @user )
		ON CONFLICT (id) DO UPDATE SET
			last_modified_at = EXCLUDED.last_modified_at,
			edited_at = EXCLUDED.edited_at,
			deleted = FALSE,
			data = EXCLUDED.data
		WHERE cards.deleted
			OR cards.edited_at IS NULL
			OR EXCLUDED.edited_at IS NULL
			OR cards.edited_at <= EXCLUDED.edited_at
    `

	tag, err := db.Exec(ctx, upsertCardQuery, pgx.NamedArgs{
		"id":        cardId,
		"edited_at": editedAt,
		"data":      card,
		"user":      user,
	})
	if err != nil {
		return err
	}

	// the WHERE of the update turned it down.
	if tag.RowsAffected() == 0 {
		return ErrOutdated
	}

	return nil
}
