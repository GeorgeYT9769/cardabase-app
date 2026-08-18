package e2e

import (
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"github.com/wim07101993/cardabase-app/backend/internal/api"
	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/test/e2e/helpers"
)

func TestSaveCard(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("new card should be saved", func(t *testing.T) {
		t.Parallel()

		start := time.Now()

		id := uuid.New()
		text := "test shop"
		tp := "ean13"
		colour := map[string]int{"r": 255, "g": 0, "b": 0}

		card, err := api.MapAnyToMapJXRaw(map[string]any{
			"text":   text,
			"type":   tp,
			"colour": colour,
		})
		require.NoError(t, err)

		res, err := client.SaveCard(t.Context(), card, generated.SaveCardParams{ID: id})
		require.NoError(t, err)
		assert.IsType(t, &generated.SaveCardNoContent{}, res, helpers.MustMarshal(t, res))

		gotCard := client.MustGetCard(t, id)

		helpers.AssertCardField(t, gotCard, "id", id)
		helpers.AssertCardField(t, gotCard, "text", text)
		helpers.AssertCardField(t, gotCard, "type", tp)
		helpers.AssertCardField(t, gotCard, "colour", colour)

		gotLastModifiedAt := helpers.MustGetCardField[time.Time](t, gotCard, "lastModifiedAt")
		assert.Greater(t, gotLastModifiedAt, start)
	})

	t.Run("existing card should be overwritten", func(t *testing.T) {
		t.Parallel()

		from := time.Now().Add(-time.Minute)

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "before", "type": "ean13", "extra": "gone"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		old := client.MustGetCard(t, id)
		before := helpers.MustGetCardField[time.Time](t, old, "lastModifiedAt")

		card, err = api.MapAnyToMapJXRaw(map[string]any{"text": "after", "type": "qr"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)
		gotCard := client.MustGetCard(t, id)

		helpers.AssertCardField(t, gotCard, "text", "after")
		helpers.AssertCardField(t, gotCard, "type", "qr")
		assert.NotContains(t, gotCard, "extra")

		gotLastModifiedAt := helpers.MustGetCardField[time.Time](t, gotCard, "lastModifiedAt")
		assert.WithinRange(t, gotLastModifiedAt, before.Add(time.Nanosecond), time.Now().UTC())

		// ensure the old card is replaced, not two cards can exist with the same id
		cards := client.MustListCards(t, from, time.Now().Add(time.Minute))
		cards = helpers.FilterCardsByID(t, cards, id)
		assert.Len(t, cards, 1)
	})
}

func TestGetCard(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("new card should be saved", func(t *testing.T) {
		t.Parallel()

		start := time.Now()

		id := uuid.New()
		text := "test shop"
		tp := "ean13"
		colour := map[string]int{"r": 255, "g": 0, "b": 0}

		card, err := api.MapAnyToMapJXRaw(map[string]any{
			"text":   text,
			"type":   tp,
			"colour": colour,
		})
		require.NoError(t, err)

		res, err := client.SaveCard(t.Context(), card, generated.SaveCardParams{ID: id})
		require.NoError(t, err)
		assert.IsType(t, &generated.SaveCardNoContent{}, res, helpers.MustMarshal(t, res))

		gotCard := client.MustGetCard(t, id)

		helpers.AssertCardField(t, gotCard, "id", id)
		helpers.AssertCardField(t, gotCard, "text", text)
		helpers.AssertCardField(t, gotCard, "type", tp)
		helpers.AssertCardField(t, gotCard, "colour", colour)

		gotLastModifiedAt := helpers.MustGetCardField[time.Time](t, gotCard, "lastModifiedAt")
		assert.Greater(t, gotLastModifiedAt, start)
	})

	t.Run("unknown card returns 404", func(t *testing.T) {
		t.Parallel()

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: uuid.New()})

		require.NoError(t, err)
		assert.IsType(t, &generated.GetCardNotFound{}, res, helpers.MustMarshal(t, res))
	})
}

func TestListCards(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("cards within the change window should be returned", func(t *testing.T) {
		t.Parallel()

		start := time.Now().Add(-time.Minute)

		firstID := uuid.New()
		first, err := api.MapAnyToMapJXRaw(map[string]any{"text": "first", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, firstID, first)
		secondID := uuid.New()
		second, err := api.MapAnyToMapJXRaw(map[string]any{"text": "second", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, secondID, second)

		res, err := client.ListCards(t.Context(), generated.ListCardsParams{
			ChangesSince: start,
			ChangesUntil: time.Now().Add(time.Minute),
		})
		require.NoError(t, err)
		require.IsType(t, &generated.ListCardsOKApplicationJSON{}, res)

		cards := helpers.FilterCardsByID(t, *(res.(*generated.ListCardsOKApplicationJSON)), firstID, secondID)
		require.Len(t, cards, 2)

		// the most recently changed card comes first, which is what lets a client
		// walk the list until it recognises where it left off.
		gotSecondID := helpers.MustGetCardField[uuid.UUID](t, cards[0], "id")
		gotFirstID := helpers.MustGetCardField[uuid.UUID](t, cards[1], "id")

		assert.Equal(t, firstID, gotFirstID)
		assert.Equal(t, secondID, gotSecondID)

		gotSecondLastCreatedAt := helpers.MustGetCardField[time.Time](t, cards[0], "lastModifiedAt")
		gotFirstLastCreatedAt := helpers.MustGetCardField[time.Time](t, cards[1], "lastModifiedAt")
		assert.GreaterOrEqual(t, gotSecondLastCreatedAt.UnixNano(), gotFirstLastCreatedAt.UnixNano())
	})

	t.Run("cards outside the change window should not be returned", func(t *testing.T) {
		t.Parallel()

		start := time.Now()

		id := uuid.New()
		// ensure at least one card exists in the db
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		res, err := client.ListCards(t.Context(), generated.ListCardsParams{
			ChangesSince: time.Now().Add(-1 * time.Hour),
			ChangesUntil: start,
		})
		require.NoError(t, err)
		require.IsType(t, &generated.ListCardsOKApplicationJSON{}, res)

		cards := helpers.FilterCardsByID(t, *(res.(*generated.ListCardsOKApplicationJSON)), id)
		assert.Empty(t, cards)
	})

	t.Run("cards should be added again after changes", func(t *testing.T) {
		t.Parallel()

		// create initial cards
		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "before", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		// over json, time is truncated, so we need to ensure we round the time up
		afterCreation := time.Now().Add(time.Second).Truncate(time.Second)
		time.Sleep(time.Until(afterCreation))

		// ensure there are no cards which changed after creation
		cards := client.MustListCards(t, afterCreation, time.Now().Add(time.Minute))
		assert.Empty(t, helpers.FilterCardsByID(t, cards, id))

		// update the card
		card, err = api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		// ensure the card now exists
		res, err := client.ListCards(t.Context(), generated.ListCardsParams{
			ChangesSince: afterCreation,
			ChangesUntil: time.Now().Add(time.Minute),
		})
		require.NoError(t, err)
		require.IsType(t, &generated.ListCardsOKApplicationJSON{}, res)

		cards = helpers.FilterCardsByID(t, *(res.(*generated.ListCardsOKApplicationJSON)), id)
		assert.Len(t, helpers.FilterCardsByID(t, cards, id), 1)
	})
}
