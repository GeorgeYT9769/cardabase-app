package card

import "errors"

// ErrNotFound is the error which is returned when a card was not found.
var ErrNotFound = errors.New("no card found with the given id")

// ErrOutdated is the error which is returned when a card is saved with an
// edit which is older than the edit the server already has of it.
var ErrOutdated = errors.New("a more recent edit of the card was saved already")
