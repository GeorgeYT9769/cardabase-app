package api

import (
	"context"
	"errors"

	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/internal/card"
)

func (h *Handler) SaveCard(ctx context.Context, req generated.Card, params generated.SaveCardParams) (generated.SaveCardRes, error) {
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
	err = card.SaveCard(ctx, dbConn, params.ID, c)
	if err != nil {
		return nil, ErrSaveCard.WithParent(err)
	}

	return &generated.SaveCardNoContent{}, nil
}

func (h *Handler) GetCard(ctx context.Context, params generated.GetCardParams) (generated.GetCardRes, error) {
	// Establish a connection to the database
	dbConn, err := h.db.Acquire(ctx)
	if err != nil {
		return nil, ErrSaveCard.WithParent(err)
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
		return nil, ErrSaveCard.WithParent(err)
	}
	defer dbConn.Release()

	// Fetch the cards from the database
	cs, err := card.List(ctx, dbConn, params.ChangesSince, params.ChangesUntil)
	if err != nil {
		return nil, ErrListCards.WithParent(err)
	}

	// The database returns a list of map[string]any, the elements of the list
	// need to be a map[string]jx.Raw
	resp := make(generated.ListCardsOKApplicationJSON, len(cs), len(cs))
	for i, card := range cs {
		resp[i], err = MapAnyToMapJXRaw(card)
		if err != nil {
			return nil, err
		}
	}

	return new(resp), ErrListCards.WithParent(err)
}
