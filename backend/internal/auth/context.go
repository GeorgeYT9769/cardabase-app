package auth

import "context"

// tokenContextKey is the key under which the validated token is stored on the
// request context. It has an unexported type so that no other package can
// collide with it.
type tokenContextKey struct{}

// TokenToContext returns a copy of the context which carries the token.
func TokenToContext(ctx context.Context, token *Token) context.Context {
	return context.WithValue(ctx, tokenContextKey{}, token)
}

// TokenFromContext returns the validated token of the current request, if there
// is one. There is none when authentication is disabled.
func TokenFromContext(ctx context.Context) (*Token, bool) {
	token, ok := ctx.Value(tokenContextKey{}).(*Token)
	return token, ok
}
