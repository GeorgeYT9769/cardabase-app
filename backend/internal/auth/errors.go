package auth

import "errors"

// ErrInvalidToken is returned when a request carries no usable access token:
// the token is missing, malformed, expired, signed by someone else, or meant
// for another audience.
var ErrInvalidToken = errors.New("invalid token")
