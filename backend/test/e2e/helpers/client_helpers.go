package helpers

import (
	"context"
	"encoding/json"
	"slices"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
)

type TestClient struct {
	generated.Client
}

func MustNewClient(t *testing.T, apiURL string, token string) *TestClient {
	t.Helper()

	client, err := generated.NewClient(apiURL, bearerToken(token))
	require.NoError(t, err, "failed to create the api client")

	return &TestClient{*client}
}

// bearerToken is a security source which hands the same token to every
// operation, which is what a client with a session does.
type bearerToken string

func (t bearerToken) OAuth2(_ context.Context, _ generated.OperationName) (generated.OAuth2, error) {
	return generated.OAuth2{Token: string(t)}, nil
}

func (client *TestClient) MustSaveCard(t *testing.T, id uuid.UUID, card generated.Card) {
	t.Helper()

	res, err := client.SaveCard(t.Context(), card, generated.SaveCardParams{ID: id})
	require.NoError(t, err)
	require.IsType(t, &generated.SaveCardNoContent{}, res, MustMarshal(t, res))
}

func (client *TestClient) MustGetCard(t *testing.T, id uuid.UUID) generated.Card {
	t.Helper()

	res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})
	require.NoError(t, err)
	require.IsType(t, &generated.Card{}, res, MustMarshal(t, res))

	return *res.(*generated.Card)
}

// MustListChanges lists the changes since the given moment; a zero since lists
// every change.
func (client *TestClient) MustListChanges(t *testing.T, since time.Time) generated.CardChanges {
	t.Helper()

	params := generated.ListCardsParams{}
	if !since.IsZero() {
		params.ChangesSince = generated.NewOptDateTime(since)
	}

	res, err := client.ListCards(t.Context(), params)
	require.NoError(t, err)
	require.IsType(t, &generated.CardChanges{}, res, MustMarshal(t, res))

	return *res.(*generated.CardChanges)
}

func (client *TestClient) MustDeleteCard(t *testing.T, id uuid.UUID) {
	t.Helper()

	res, err := client.DeleteCard(t.Context(), generated.DeleteCardParams{ID: id})
	require.NoError(t, err)
	require.IsType(t, &generated.DeleteCardNoContent{}, res, MustMarshal(t, res))
}

// FilterChangesByID keeps the changes to the given cards. The tests share one
// server, so a list holds the changes of every test that runs next to it.
func FilterChangesByID(changes []generated.CardChange, ids ...uuid.UUID) []generated.CardChange {
	var ret []generated.CardChange
	for _, change := range changes {
		if slices.Contains(ids, change.ID) {
			ret = append(ret, change)
		}
	}
	return ret
}

func MustGetCardField[T any](t *testing.T, card generated.Card, name string) T {
	t.Helper()

	require.Contains(t, card, name)
	raw := card[name]

	var value T
	require.NoError(t, json.Unmarshal(raw, &value))

	return value
}

func AssertCardField[T any](t *testing.T, card generated.Card, key string, want T) bool {
	t.Helper()

	if !assert.Contains(t, card, key) {
		return false
	}

	var got T
	if !assert.NoError(t, json.Unmarshal(card[key], &got)) {
		return false
	}

	return assert.Equal(t, want, got)
}
