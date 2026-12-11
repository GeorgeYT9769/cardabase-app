package e2e

import (
	"crypto/rand"
	"crypto/rsa"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"github.com/wim07101993/cardabase-app/backend/internal/api"
	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/test/e2e/helpers"
)

func TestJWT(t *testing.T) {
	t.Parallel()

	t.Run("valid token", func(t *testing.T) {
		t.Parallel()

		client := helpers.MustNewClient(t, apiURL, idp.JWT(t))

		// a card to read, so an accepted token answers with a card instead of a
		// not-found and the two cannot be confused.
		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.Card{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("refused token", func(t *testing.T) {
		t.Parallel()

		// a card which does exist, so a refusal cannot be a not-found in disguise.
		id := uuid.New()
		client := helpers.MustNewClient(t, apiURL, idp.JWT(t))
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)
		client.MustSaveCard(t, id, card)

		tests := []struct {
			name  string
			token func(t *testing.T) string
		}{
			{
				name: "a token which expired",
				token: func(t *testing.T) string {
					return idp.JWT(t, func(claims map[string]any) {
						claims["iat"] = time.Now().Add(-time.Hour).Unix()
						claims["exp"] = time.Now().Add(-time.Minute).Unix()
					})
				},
			},
			{
				name: "a token for another application of the same provider",
				token: func(t *testing.T) string {
					return idp.JWT(t, func(claims map[string]any) {
						claims["aud"] = []string{"987654321@something-else"}
					})
				},
			},
			{
				name: "a token from another issuer",
				token: func(t *testing.T) string {
					return idp.JWT(t, func(claims map[string]any) {
						claims["iss"] = "https://not-the-provider.example.com"
					})
				},
			},
			{
				name: "a token signed by somebody else",
				token: func(t *testing.T) string {
					otherKey, err := rsa.GenerateKey(rand.Reader, 2048)
					require.NoError(t, err, "failed to generate a key")
					return helpers.SignClaims(t, otherKey, idp.KeyID, map[string]any{
						"iss": idp.URL,
						"sub": helpers.TestSubject,
						"aud": []string{helpers.TestAudience},
						"iat": time.Now().Unix(),
						"exp": time.Now().Add(time.Hour).Unix(),
					})
				},
			},
			{
				name:  "no token at all",
				token: func(t *testing.T) string { return "" },
			},
			{
				name:  "something which is not a token",
				token: func(t *testing.T) string { return "not-a-token" },
			},
		}

		for _, test := range tests {
			t.Run(test.name, func(t *testing.T) {
				t.Parallel()

				client := helpers.MustNewClient(t, apiURL, test.token(t))

				res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

				require.NoError(t, err, "the request failed")
				assert.IsType(t, &generated.GetCardUnauthorized{}, res, helpers.MustMarshal(t, res))
			})
		}
	})
}

func TestOpaqueTokens(t *testing.T) {
	t.Parallel()

	id := uuid.New()
	client := helpers.MustNewClient(t, apiURL, idp.JWT(t))
	card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
	require.NoError(t, err)
	client.MustSaveCard(t, id, card)

	t.Run("an active token", func(t *testing.T) {
		t.Parallel()

		client := helpers.MustNewClient(t, apiURL, idp.OpaqueToken(helpers.Introspection{
			Active:   true,
			Subject:  helpers.TestSubject,
			Audience: []string{helpers.TestAudience},
		}))

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.Card{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("a revoked or expired token", func(t *testing.T) {
		t.Parallel()

		client := helpers.MustNewClient(t, apiURL, idp.OpaqueToken(helpers.Introspection{Active: false}))

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.GetCardUnauthorized{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("a token for another application", func(t *testing.T) {
		t.Parallel()

		client := helpers.MustNewClient(t, apiURL, idp.OpaqueToken(helpers.Introspection{
			Active:   true,
			Subject:  helpers.TestSubject,
			Audience: []string{"987654321@something-else"},
		}))

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.GetCardUnauthorized{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("a provider which cannot be reached", func(t *testing.T) {
		t.Parallel()

		// only this token makes the provider fail, so the tests which need it
		// to answer normally can run at the same time.
		client := helpers.MustNewClient(t, apiURL, idp.OpaqueToken(helpers.Introspection{
			Active:   true,
			Subject:  helpers.TestSubject,
			Audience: []string{helpers.TestAudience},
			FailWith: http.StatusInternalServerError,
		}))

		// the token may well be fine, the server just cannot tell -- which is a
		// problem of the server, not of the client. The api does not promise a
		// 500 for this operation, so the client hands it back as an error.
		_, err := client.GetCard(t.Context(), generated.GetCardParams{ID: id})

		var problem *generated.ErrorResponseStatusCode
		require.ErrorAs(t, err, &problem, "the request should have failed while the provider is down")
		assert.Equal(t, http.StatusInternalServerError, problem.StatusCode)
	})
}

func TestEveryOperationIsAuthenticated(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, idp.JWT(t, func(claims map[string]any) {
		claims["aud"] = []string{"987654321@something-else"}
	}))

	t.Run("saveCard", func(t *testing.T) {
		t.Parallel()

		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "test shop", "type": "ean13"})
		require.NoError(t, err)

		res, err := client.SaveCard(t.Context(), card, generated.SaveCardParams{ID: uuid.New()})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.SaveCardUnauthorized{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("getCard", func(t *testing.T) {
		t.Parallel()

		res, err := client.GetCard(t.Context(), generated.GetCardParams{ID: uuid.New()})

		require.NoError(t, err)
		assert.IsType(t, &generated.GetCardUnauthorized{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("listCards", func(t *testing.T) {
		t.Parallel()

		res, err := client.ListCards(t.Context(), generated.ListCardsParams{
			ChangesSince: generated.NewOptDateTime(time.Now().Add(-time.Hour)),
		})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.ListCardsUnauthorized{}, res, helpers.MustMarshal(t, res))
	})

	t.Run("deleteCard", func(t *testing.T) {
		t.Parallel()

		res, err := client.DeleteCard(t.Context(), generated.DeleteCardParams{ID: uuid.New()})

		require.NoError(t, err, "the request failed")
		assert.IsType(t, &generated.DeleteCardUnauthorized{}, res, helpers.MustMarshal(t, res))
	})
}

// The health check is how the app tells whether a url a user typed is a
// cardabase server, before it has a token.
func TestGetHealthNeedsNoToken(t *testing.T) {
	t.Parallel()

	client := helpers.MustNewClient(t, apiURL, "")

	res, err := client.GetHealth(t.Context())

	require.NoError(t, err, "the request failed")
	assert.Equal(t, "ok", res.Status)
}
