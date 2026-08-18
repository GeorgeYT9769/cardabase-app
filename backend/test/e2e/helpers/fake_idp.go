package helpers

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sync"
	"testing"
	"time"

	jose "github.com/go-jose/go-jose/v4"
	"github.com/stretchr/testify/require"
)

const (
	TestAudience     = "123456789@cardabase"
	TestSubject      = "user-1"
	TestClientID     = "123456789@cardabase"
	TestClientSecret = "s3cr3t/with+padding"
)

type FakeIDP struct {
	*httptest.Server

	signingKey *rsa.PrivateKey
	KeyID      string

	mu           sync.Mutex
	opaqueTokens map[string]Introspection
}

type Introspection struct {
	Active   bool     `json:"active"`
	Subject  string   `json:"sub,omitempty"`
	Audience []string `json:"aud,omitempty"`

	// FailWith, when set, makes the provider answer with that status instead of
	// answering the question, which is how a test asks what an unreachable
	// provider does to the api. It hangs off the token rather than off the
	// provider so tests which do this can run next to the ones which do not.
	FailWith int `json:"-"`
}

func NewFakeIDP() (*FakeIDP, error) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return nil, fmt.Errorf("failed to generate a signing key: %w", err)
	}

	provider := &FakeIDP{
		signingKey:   key,
		KeyID:        "test-key",
		opaqueTokens: map[string]Introspection{},
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /.well-known/openid-configuration", provider.handleDiscovery)
	mux.HandleFunc("GET /keys", provider.handleKeys)
	mux.HandleFunc("POST /introspect", provider.handleIntrospect)

	provider.Server = httptest.NewServer(mux)
	return provider, nil
}

func (p *FakeIDP) handleDiscovery(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"issuer":                                p.URL,
		"authorization_endpoint":                p.URL + "/authorize",
		"token_endpoint":                        p.URL + "/token",
		"jwks_uri":                              p.URL + "/keys",
		"introspection_endpoint":                p.URL + "/introspect",
		"id_token_signing_alg_values_supported": []string{"RS256"},
	})
}

func (p *FakeIDP) handleKeys(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, jose.JSONWebKeySet{
		Keys: []jose.JSONWebKey{{
			Key:       p.signingKey.Public(),
			KeyID:     p.KeyID,
			Algorithm: string(jose.RS256),
			Use:       "sig",
		}},
	})
}

func (p *FakeIDP) handleIntrospect(w http.ResponseWriter, r *http.Request) {
	clientID, clientSecret, ok := r.BasicAuth()
	if !ok {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	// the credentials travel form-urlencoded inside the basic-auth header, so
	// they have to be decoded before they mean anything.
	clientID, _ = url.QueryUnescape(clientID)
	clientSecret, _ = url.QueryUnescape(clientSecret)
	if clientID != TestClientID || clientSecret != TestClientSecret {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}

	if err := r.ParseForm(); err != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}

	p.mu.Lock()
	answer, known := p.opaqueTokens[r.PostForm.Get("token")]
	p.mu.Unlock()
	if !known {
		// a token this provider never handed out is simply not active.
		answer = Introspection{Active: false}
	}

	if answer.FailWith != 0 {
		w.WriteHeader(answer.FailWith)
		return
	}

	writeJSON(w, http.StatusOK, answer)
}

// JWT mints a JWT which passes every check, unless a mutator takes
// something away from it.
func (p *FakeIDP) JWT(t *testing.T, mutators ...func(claims map[string]any)) string {
	t.Helper()

	now := time.Now()
	claims := map[string]any{
		"iss": p.URL,
		"sub": TestSubject,
		"aud": []string{TestAudience},
		"iat": now.Unix(),
		"exp": now.Add(time.Hour).Unix(),
	}
	for _, mutate := range mutators {
		mutate(claims)
	}

	return SignClaims(t, p.signingKey, p.KeyID, claims)
}

func SignClaims(t *testing.T, key *rsa.PrivateKey, keyID string, claims map[string]any) string {
	t.Helper()

	signer, err := jose.NewSigner(
		jose.SigningKey{Algorithm: jose.RS256, Key: jose.JSONWebKey{Key: key, KeyID: keyID}},
		(&jose.SignerOptions{}).WithType("JWT"))
	require.NoError(t, err, "failed to create a signer")

	signed, err := signer.Sign([]byte(MustMarshal(t, claims)))
	require.NoError(t, err, "failed to sign the token")

	token, err := signed.CompactSerialize()
	require.NoError(t, err, "failed to serialize the token")

	return token
}

// OpaqueToken hands out a token which says nothing by itself: only the provider
// knows what it means, so the server has to introspect it.
func (p *FakeIDP) OpaqueToken(answer Introspection) string {
	p.mu.Lock()
	defer p.mu.Unlock()

	token := fmt.Sprintf("opaque-token-%d", len(p.opaqueTokens)+1)
	p.opaqueTokens[token] = answer
	return token
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	encoded, err := json.Marshal(body)
	if err != nil {
		w.WriteHeader(http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(encoded)
}
