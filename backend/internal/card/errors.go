package card

import "errors"

// ErrNotFound is the error which is returned when a card was not found.
var ErrNotFound = errors.New("no card found with the given id")
