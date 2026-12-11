package api

import (
	"context"
	"errors"
	"time"

	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/internal/auth"
	"github.com/wim07101993/cardabase-app/backend/internal/card"
)

func (h *Handler) SaveCard(ctx context.Context, req generated.Card, params generated.SaveCardParams) (generated.SaveCardRes, error) {
	token, ok := auth.TokenFromContext(ctx)
	if !ok {
		return nil, ErrNoUserInfo
	}

	// Parse the response. Because the card model is not typed, ogen does not
	// parse the entire request body, only the first layer of properties.
	c, err := MapJXRawToMapAny(req)
	if err != nil {
		return nil, err
	}

	// Establish a connection to the database
	dbConn, err := h.db.Acquire(ctx)
	if err != nil {
		return nil, ErrSaveCard.WithParent(err)
	}
	defer dbConn.Release()

	// Save the card to the database
	err = card.SaveCard(ctx, dbConn, token.Subject, params.ID, c)
	if err != nil {
		if errors.Is(err, card.ErrOutdated) {
			return nil, ErrCardOutdated
		}
		return nil, ErrSaveCard.WithParent(err)
	}

	return &generated.SaveCardNoContent{}, nil
}

func (h *Handler) DeleteCard(ctx context.Context, params generated.DeleteCardParams) (generated.DeleteCardRes, error) {
	token, ok := auth.TokenFromContext(ctx)
	if !ok {
		return nil, ErrNoUserInfo
	}

	// Establish a connection to the database
	dbConn, err := h.db.Acquire(ctx)
	if err != nil {
		return nil, ErrDeleteCard.WithParent(err)
	}
	defer dbConn.Release()

	err = card.Delete(ctx, dbConn, token.Subject, params.ID)
	if err != nil {
		return nil, ErrDeleteCard.WithParent(err)
	}

	return &generated.DeleteCardNoContent{}, nil
}

func (h *Handler) GetCard(ctx context.Context, params generated.GetCardParams) (generated.GetCardRes, error) {
	// Establish a connection to the database
	dbConn, err := h.db.Acquire(ctx)
	if err != nil {
		return nil, ErrGetCard.WithParent(err)
	}
	defer dbConn.Release()

	// Search for the card in the database
	c, err := card.Get(ctx, dbConn, params.ID)
	if err != nil {
		if errors.Is(err, card.ErrNotFound) {
			return nil, ErrCardNotFound
		}
		return nil, ErrGetCard.WithParent(err)
	}

	// The database returns a map[string]any, it needs to become a map[string]jx.Raw
	m, err := MapAnyToMapJXRaw(c)
	if err != nil {
		return nil, ErrGetCard.WithParent(err)
	}

	return new(generated.Card(m)), nil
}

func (h *Handler) ListCards(ctx context.Context, params generated.ListCardsParams) (generated.ListCardsRes, error) {
	// Establish a connection to the database
	dbConn, err := h.db.Acquire(ctx)
	if err != nil {
		return nil, ErrListCards.WithParent(err)
	}
	defer dbConn.Release()

	// Without a Changes-Since the zero time is passed, which lists everything.
	changes, cursor, err := card.ListChanges(ctx, dbConn, params.ChangesSince.Or(time.Time{}))
	if err != nil {
		return nil, ErrListCards.WithParent(err)
	}

	resp := &generated.CardChanges{
		Changes: make([]generated.CardChange, len(changes)),
		Cursor:  cursor,
	}
	for i, change := range changes {
		resp.Changes[i] = generated.CardChange{
			ID:         change.ID,
			ModifiedAt: change.ModifiedAt,
			Deleted:    change.Deleted,
		}
		if change.Deleted {
			continue
		}

		// The database returns a map[string]any, it needs to become a
		// map[string]jx.Raw
		data, err := MapAnyToMapJXRaw(change.Data)
		if err != nil {
			return nil, ErrListCards.WithParent(err)
		}
		resp.Changes[i].Data = generated.NewOptCard(data)
	}

	return resp, nil
}
