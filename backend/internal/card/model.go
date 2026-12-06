package card

import (
	"time"

	"github.com/google/uuid"
)

// Card is a card in whatever shape the app stores it in. The backend does not
// need to know the schema of the frontend.
type Card map[string]any

func (c Card) SetID(id uuid.UUID) {
	c["id"] = id
}

// Change is the last thing that happened to a card: it was saved, or it was
// deleted.
type Change struct {
	ID uuid.UUID
	// ModifiedAt is when the server saved or deleted the card.
	ModifiedAt time.Time
	Deleted    bool
	// Data is the card as it was saved. It is nil when the card was deleted.
	Data Card
}
