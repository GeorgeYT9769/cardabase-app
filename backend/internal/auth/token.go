package auth

// Token describes an access token which passed validation.
type Token struct {
	// Subject is the `sub` claim: the user the token was issued for.
	Subject string
	// Audience is the list of audiences the token was issued for.
	Audience []string
	// Format records how the token was validated ("jwt" or "opaque"). It is
	// only used for logging.
	Format string
}
