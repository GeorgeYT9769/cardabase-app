package api

import (
	"context"

	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
)

// GetHealth answers as long as the server serves requests. It is what an app
// asks first when a user adds the server, to tell a typo in the url apart from
// a server which is down.
func (h *Handler) GetHealth(context.Context) (*generated.Health, error) {
	return &generated.Health{Status: "ok"}, nil
}
