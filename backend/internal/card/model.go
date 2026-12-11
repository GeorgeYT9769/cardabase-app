package card

import (
	"time"

	"github.com/google/uuid"
)

// Card is a card in whatever shape the app stores it in. The backend does not
// need to know the schema of the frontend, save for the few fields it has
// methods for.
type Card map[string]any

func (c Card) SetID(id uuid.UUID) {
	c["id"] = id
}

// LastModifiedAt is when the card was last edited on a device, as the app
// keeps it in the card. ok is false when the card does not say, or says it in
// a form that is not an RFC 3339 time.
func (c Card) LastModifiedAt() (lastModifiedAt time.Time, ok bool) {
	s, isString := c["lastModifiedAt"].(string)
	if !isString {
		return time.Time{}, false
	}

	lastModifiedAt, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		return time.Time{}, false
	}

	return lastModifiedAt, true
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
