package helpers

import (
	"context"
	"encoding/json"
	"slices"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"github.com/wim07101993/cardabase-app/backend/internal/api"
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

func (client *TestClient) MustSaveCard(t *testing.T, id uuid.UUID, fields map[string]any) {
	t.Helper()

	card, err := api.MapAnyToMapJXRaw(fields)
	require.NoError(t, err)

	res, err := client.SaveCard(t.Context(), card, generated.SaveCardParams{ID: id})
	require.NoError(t, err)
	require.IsType(t, &generated.SaveCardNoContent{}, res, MustMarshal(t, res))
}

func (client *TestClient) MustGetCard(t *testing.T, id uuid.UUID) map[string]any {
	t.Helper()

	res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})
	require.NoError(t, err)
	require.IsType(t, &generated.Card{}, res, MustMarshal(t, res))

	c, err := api.MapJXRawToMapAny(*res.(*generated.Card))
	require.NoError(t, err)
	return c
}

func (client *TestClient) MustListCards(t *testing.T, since, until time.Time) []generated.Card {
	t.Helper()

	res, err := client.ListCards(t.Context(), generated.ListCardsParams{
		ChangesSince: since,
		ChangesUntil: until,
	})
	require.NoError(t, err)
	require.IsType(t, &generated.ListCardsOKApplicationJSON{}, res, MustMarshal(t, res))

	return *res.(*generated.ListCardsOKApplicationJSON)
}

func FilterCardsByID(t *testing.T, cards []generated.Card, ids ...uuid.UUID) []generated.Card {
	var ret []generated.Card
	for _, card := range cards {
		id := MustGetCardField[uuid.UUID](t, card, "id")
		if slices.Contains(ids, id) {
			ret = append(ret, card)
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

func MustGetMapField[T any](t *testing.T, m map[string]any, name string) T {
	t.Helper()

	require.Contains(t, m, name)
	value := m[name]
	require.IsType(t, new(T), value)

	return value.(T)
}
