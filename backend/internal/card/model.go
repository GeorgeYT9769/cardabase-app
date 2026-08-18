package card

import (
	"time"

	"github.com/google/uuid"
)

type Card map[string]any

func (c Card) SetID(id uuid.UUID) {
	c["id"] = id
}
func (c Card) SetLastModifiedAt(t time.Time) {
	c["lastModifiedAt"] = t
}
