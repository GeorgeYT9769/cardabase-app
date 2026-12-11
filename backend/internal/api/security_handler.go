package api

import (
	"context"

	"github.com/go-faster/errors"
	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/internal/auth"
)

type SecurityHandler struct {
	tokenVerifier TokenVerifier
}

var _ generated.SecurityHandler = (*SecurityHandler)(nil)

type TokenVerifier interface {
	Verify(ctx context.Context, token string) (*auth.Token, error)
}

func NewSecurityHandler(tokenVerifier TokenVerifier) *SecurityHandler {
	return &SecurityHandler{tokenVerifier: tokenVerifier}
}

func (h *SecurityHandler) HandleOAuth2(
	ctx context.Context,
	operationName generated.OperationName,
	t generated.OAuth2) (context.Context, error) {
	if t.Token == "" {
		return ctx, ErrMalformedAuthorization
	}

	token, err := h.tokenVerifier.Verify(ctx, t.Token)
	if err != nil {
		if errors.Is(err, auth.ErrInvalidToken) {
			return nil, ErrTokenNotValid.WithParent(err)
		}
		return nil, ErrUnknown.WithParent(err)
	}

	return auth.TokenToContext(ctx, token), nil
}
