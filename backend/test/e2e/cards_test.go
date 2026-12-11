package e2e

import (
	"net/http"
	"strings"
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

		id := uuid.New()
		text := "test shop"
		tp := "ean13"
		colour := map[string]int{"r": 255, "g": 0, "b": 0}
		// the app keeps its own edit time in the card, which it needs to tell
		// which of two edits is the newer one. The server leaves it alone.
		lastModifiedAt := "2024-01-02T03:04:05.678Z"

		card, err := api.MapAnyToMapJXRaw(map[string]any{
			"text":           text,
			"type":           tp,
			"colour":         colour,
			"lastModifiedAt": lastModifiedAt,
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
		helpers.AssertCardField(t, gotCard, "lastModifiedAt", lastModifiedAt)
	})

	t.Run("the id in the url wins from the one in the card", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"id": uuid.New(), "text": "test shop"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		helpers.AssertCardField(t, client.MustGetCard(t, id), "id", id)
	})

	t.Run("existing card should be overwritten", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "before", "type": "ean13", "extra": "gone"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		before := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, before, 1)

		card, err = api.MapAnyToMapJXRaw(map[string]any{"text": "after", "type": "qr"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)
		gotCard := client.MustGetCard(t, id)

		helpers.AssertCardField(t, gotCard, "text", "after")
		helpers.AssertCardField(t, gotCard, "type", "qr")
		assert.NotContains(t, gotCard, "extra")

		// the old card is replaced: there are not two cards with the same id.
		after := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, after, 1)
		// over json the time has a precision of a second, so the two saves may
		// well carry the same one.
		assert.False(t, after[0].ModifiedAt.Before(before[0].ModifiedAt),
			"saving again should not move the card back in the change feed")
	})
}

// Two devices which both fetched a card and both edited it can upload in either
// order; the edit which was made last has to win regardless.
func TestSaveCardKeepsTheMostRecentEdit(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	const (
		older = "2024-01-01T00:00:00.000Z"
		newer = "2024-01-02T00:00:00.000Z"
	)
	mustCard := func(t *testing.T, text string, lastModifiedAt string) generated.Card {
		t.Helper()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": text, "lastModifiedAt": lastModifiedAt})
		require.NoError(t, err)
		return card
	}

	t.Run("an older edit is refused", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		client.MustSaveCard(t, id, mustCard(t, "newer", newer))

		res, err := client.SaveCard(t.Context(), mustCard(t, "older", older), generated.SaveCardParams{ID: id})

		require.NoError(t, err)
		assert.IsType(t, &generated.SaveCardConflict{}, res, helpers.MustMarshal(t, res))
		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "newer")
	})

	t.Run("a newer edit is saved", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		client.MustSaveCard(t, id, mustCard(t, "older", older))
		client.MustSaveCard(t, id, mustCard(t, "newer", newer))

		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "newer")
	})

	t.Run("saving the same edit again succeeds", func(t *testing.T) {
		t.Parallel()

		// e.g. a device which retries a save it did not hear back from.
		id := uuid.New()
		client.MustSaveCard(t, id, mustCard(t, "edit", newer))
		client.MustSaveCard(t, id, mustCard(t, "edit", newer))
	})

	t.Run("any edit wins from a deletion", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		client.MustSaveCard(t, id, mustCard(t, "newer", newer))
		client.MustDeleteCard(t, id)
		client.MustSaveCard(t, id, mustCard(t, "older", older))

		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "older")
	})

	t.Run("a card without lastModifiedAt is not compared", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		withoutTime, err := api.MapAnyToMapJXRaw(map[string]any{"text": "without"})
		require.NoError(t, err)

		client.MustSaveCard(t, id, mustCard(t, "newer", newer))
		client.MustSaveCard(t, id, withoutTime)
		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "without")

		client.MustSaveCard(t, id, mustCard(t, "older", older))
		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "older")
	})
}

func TestSaveCardRefusesTooLargeBodies(t *testing.T) {
	t.Parallel()

	// larger than the 10MB the server reads, and valid json otherwise, so only
	// the size can be what is wrong with it.
	body := `{"text":"` + strings.Repeat("a", 11_000_000) + `"}`
	req, err := http.NewRequestWithContext(t.Context(), http.MethodPut,
		apiURL+"/cards/"+uuid.NewString(), strings.NewReader(body))
	require.NoError(t, err)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+idp.JWT(t))

	res, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	defer func() { _ = res.Body.Close() }()

	assert.Equal(t, http.StatusRequestEntityTooLarge, res.StatusCode)
}

func TestGetCard(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("a saved card is returned", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		gotCard := client.MustGetCard(t, id)

		helpers.AssertCardField(t, gotCard, "id", id)
		helpers.AssertCardField(t, gotCard, "text", "test shop")
		helpers.AssertCardField(t, gotCard, "type", "ean13")
	})

	t.Run("unknown card returns 404", func(t *testing.T) {
		t.Parallel()

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: uuid.New()})

		require.NoError(t, err)
		assert.IsType(t, &generated.GetCardNotFound{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("deleted card returns 404", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)
		client.MustDeleteCard(t, id)

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		require.NoError(t, err)
		assert.IsType(t, &generated.GetCardNotFound{}, res, helpers.MustMarshal(t, res))
	})
}

func TestDeleteCard(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("a deleted card stays in the change feed, without its data", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)
		saved := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, saved, 1)

		client.MustDeleteCard(t, id)

		// another device of the user learns about the deletion by asking what
		// changed, so it has to be in there.
		changes := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, changes, 1)
		assert.True(t, changes[0].Deleted)
		assert.False(t, changes[0].Data.IsSet(), "a deleted card should not carry data")
		assert.False(t, changes[0].ModifiedAt.Before(saved[0].ModifiedAt))
	})

	t.Run("deleting a card which is not there succeeds", func(t *testing.T) {
		t.Parallel()

		// a device can delete a card which it never managed to upload; the
		// other devices may still have heard of it some other way.
		id := uuid.New()
		client.MustDeleteCard(t, id)
		client.MustDeleteCard(t, id)

		changes := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, changes, 1)
		assert.True(t, changes[0].Deleted)
	})

	t.Run("saving a deleted card brings it back", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)
		client.MustDeleteCard(t, id)
		client.MustSaveCard(t, id, card)

		helpers.AssertCardField(t, client.MustGetCard(t, id), "text", "test shop")

		changes := helpers.FilterChangesByID(client.MustListChanges(t, time.Time{}).Changes, id)
		require.Len(t, changes, 1)
		assert.False(t, changes[0].Deleted)
		assert.True(t, changes[0].Data.IsSet())
	})
}

func TestListCards(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

	t.Run("changes are returned oldest first", func(t *testing.T) {
		t.Parallel()

		firstID := uuid.New()
		first, err := api.MapAnyToMapJXRaw(map[string]any{"text": "first", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, firstID, first)
		secondID := uuid.New()
		second, err := api.MapAnyToMapJXRaw(map[string]any{"text": "second", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, secondID, second)

		changes := helpers.FilterChangesByID(
			client.MustListChanges(t, time.Now().Add(-time.Minute)).Changes,
			firstID, secondID)
		require.Len(t, changes, 2)

		assert.Equal(t, firstID, changes[0].ID)
		assert.Equal(t, secondID, changes[1].ID)
		assert.False(t, changes[0].ModifiedAt.After(changes[1].ModifiedAt))
		helpers.AssertCardField(t, changes[0].Data.Value, "text", "first")
		helpers.AssertCardField(t, changes[1].Data.Value, "text", "second")
	})

	t.Run("changes from before Changes-Since are not returned", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		changes := client.MustListChanges(t, time.Now().Add(time.Minute)).Changes

		assert.Empty(t, helpers.FilterChangesByID(changes, id))
	})

	t.Run("without Changes-Since every card is returned", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		changes := client.MustListChanges(t, time.Time{}).Changes

		assert.Len(t, helpers.FilterChangesByID(changes, id), 1)
	})

	t.Run("listing from the cursor returns what changed after the previous list", func(t *testing.T) {
		t.Parallel()

		before := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "before", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, before, card)

		cursor := client.MustListChanges(t, time.Time{}).Cursor
		assert.True(t, cursor.Before(time.Now()), "the cursor should lie before the moment of listing")

		after := uuid.New()
		client.MustSaveCard(t, after, card)

		changes := client.MustListChanges(t, cursor).Changes

		assert.Len(t, helpers.FilterChangesByID(changes, after), 1,
			"a card saved after listing should be in the next list")
	})
}

// A server is shared by everyone who can sign in to it, e.g. a family: their
// cards are one collection.
func TestCardsAreSharedBetweenUsers(t *testing.T) {
	t.Parallel()

	alice := helpers.MustNewClient(t, apiURL, idp.JWT(t, func(claims map[string]any) {
		claims["sub"] = "alice-" + uuid.NewString()
	}))
	bob := helpers.MustNewClient(t, apiURL, idp.JWT(t, func(claims map[string]any) {
		claims["sub"] = "bob-" + uuid.NewString()
	}))

	t.Run("another user gets the card", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "alice's shop"})
		require.NoError(t, err)
		alice.MustSaveCard(t, id, card)

		helpers.AssertCardField(t, bob.MustGetCard(t, id), "text", "alice's shop")
	})

	t.Run("another user sees the card change", func(t *testing.T) {
		t.Parallel()

		since := time.Now().Add(-time.Second)
		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "alice's shop"})
		require.NoError(t, err)
		alice.MustSaveCard(t, id, card)

		assert.Len(t, helpers.FilterChangesByID(bob.MustListChanges(t, since).Changes, id), 1)
	})

	t.Run("another user can change and delete the card", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "alice's shop"})
		require.NoError(t, err)
		alice.MustSaveCard(t, id, card)

		changed, err := api.MapAnyToMapJXRaw(map[string]any{"text": "the shop, as bob wrote it"})
		require.NoError(t, err)
		bob.MustSaveCard(t, id, changed)
		helpers.AssertCardField(t, alice.MustGetCard(t, id), "text", "the shop, as bob wrote it")

		bob.MustDeleteCard(t, id)
		res, err := alice.GetCard(t.Context(), generated.GetCardParams{ID: id})
		require.NoError(t, err)
		assert.IsType(t, &generated.GetCardNotFound{}, res, helpers.MustMarshal(t, res))
	})
}
