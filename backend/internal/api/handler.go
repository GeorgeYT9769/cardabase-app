package api

import (
	"context"

	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/internal/storage"
)

type Handler struct {
	db storage.DBConnProvider
}

var _ generated.Handler = (*Handler)(nil)

func New(db storage.DBConnProvider) *Handler {
	return &Handler{
		db: db,
	}
}

func (h *Handler) NewError(ctx context.Context, err error) *generated.ErrorResponseStatusCode {
	problemDetails := withInstance(ctx, errToProblemDetails(err))

	problemDetails.Log(ctx)

	return &generated.ErrorResponseStatusCode{
		StatusCode: problemDetails.Status,
		Response:   problemDetails.ProblemDetails(ctx),
	}
}
