package auth

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	slogctx "github.com/veqryn/slog-context"
)

// TokenVerifier validates the bearer tokens of incoming requests against an
// openid-connect provider.
//
// Two kinds of access token exist in the wild, and which one a provider hands
// out is a per-application setting rather than something a client controls:
//
//   - a JWT, which carries its own claims and signature. It is verified
//     locally against the public keys of the provider, so no network call is
//     needed per request.
//   - an opaque token, which is just a reference. Only the provider can say
//     what it means, so it has to be introspected (RFC 7662) on every request.
//
// Both are accepted. Which path a token takes is decided by the shape of the
// token itself, see looksLikeJwt.
type TokenVerifier struct {
	// jwt verifies the signature, issuer and expiry of JWT access tokens.
	jwt *oidc.IDTokenVerifier
	// introspectionEndpoint is the url at which opaque tokens are introspected.
	// It is empty when the provider does not advertise one or no client
	// credentials were configured, which makes opaque tokens unusable.
	introspectionEndpoint string
	clientID              string
	clientSecret          string
	httpClient            *http.Client
	// audiences are the audiences this server accepts. A token is only valid
	// here if it was issued for at least one of them.
	audiences []string
}

// NewTokenVerifier builds a TokenVerifier for the given configuration.
//
// The openid-connect discovery document of the provider is fetched here, at
// startup, so that a misconfigured issuer is a startup failure instead of a
// surprise on the first request. It also means the provider has to be reachable
// when the server boots; docker restarts the container until it is.
func NewTokenVerifier(
	ctx context.Context,
	issuer string,
	clientID string,
	clientSecret string,
	audiences []string,
	signingAlgorithms []string,
) (*TokenVerifier, error) {
	httpClient := &http.Client{Timeout: 10 * time.Second}

	// go-oidc uses the http client from the context for the discovery document
	// and for fetching (and later refreshing) the public keys.
	provider, err := oidc.NewProvider(oidc.ClientContext(ctx, httpClient), issuer)
	if err != nil {
		return nil, fmt.Errorf("failed to discover openid-connect provider %q: %w", issuer, err)
	}

	// the client-id check of go-oidc only supports a single audience, so it is
	// skipped here and the audience is checked against the configured list in
	// checkAudience instead.
	verifier := provider.Verifier(&oidc.Config{
		SkipClientIDCheck:    true,
		SupportedSigningAlgs: signingAlgorithms,
	})

	// the introspection endpoint is not part of the struct go-oidc exposes, so
	// it is read straight from the discovery document.
	var discovery struct {
		IntrospectionEndpoint string `json:"introspection_endpoint"`
	}
	if err := provider.Claims(&discovery); err != nil {
		return nil, fmt.Errorf("failed to read the discovery document of %q: %w", issuer, err)
	}

	// introspecting requires the server to identify itself, so without
	// credentials opaque tokens simply cannot be validated.
	introspectionEndpoint := discovery.IntrospectionEndpoint
	switch {
	case introspectionEndpoint == "":
		slogctx.Warn(ctx, "the provider does not advertise an introspection endpoint, only JWT access tokens will be accepted",
			slog.String("issuer", issuer))
	case clientID == "":
		slogctx.Warn(ctx, "no client credentials configured, only JWT access tokens will be accepted",
			slog.String("issuer", issuer))
		introspectionEndpoint = ""
	default:
		slogctx.Info(ctx, "opaque access tokens will be introspected",
			slog.String("introspectionEndpoint", introspectionEndpoint))
	}

	return &TokenVerifier{
		jwt:                   verifier,
		introspectionEndpoint: introspectionEndpoint,
		clientID:              clientID,
		clientSecret:          clientSecret,
		httpClient:            httpClient,
		audiences:             audiences,
	}, nil
}

// Verify validates a raw access token and returns what it says about its owner.
func (v *TokenVerifier) Verify(ctx context.Context, rawToken string) (*Token, error) {
	// the shape of the token decides how it is validated. Note that a token
	// which looks like a JWT but fails verification is rejected outright:
	// falling back to introspection would let a client pick the cheaper check
	// for the server to run by dressing its token up.
	var (
		token *Token
		err   error
	)
	if looksLikeJwt(rawToken) {
		token, err = v.verifyJwt(ctx, rawToken)
	} else {
		token, err = v.introspect(ctx, rawToken)
	}
	if err != nil {
		return nil, err
	}

	// a token from the right issuer is not automatically a token for this
	// server. Without this check any token the provider handed out for any
	// other application would open this api.
	if err := v.checkAudience(token.Audience); err != nil {
		return nil, err
	}

	return token, nil
}

// verifyJwt validates a JWT access token locally: its signature against the
// public keys of the provider, and its issuer and expiry against the claims.
func (v *TokenVerifier) verifyJwt(ctx context.Context, rawToken string) (*Token, error) {
	idToken, err := v.jwt.Verify(ctx, rawToken)
	if err != nil {
		return nil, ErrInvalidToken
	}

	return &Token{
		Subject:  idToken.Subject,
		Audience: idToken.Audience,
		Format:   "jwt",
	}, nil
}

// introspect asks the provider what an opaque token means (RFC 7662).
func (v *TokenVerifier) introspect(ctx context.Context, rawToken string) (*Token, error) {
	if v.introspectionEndpoint == "" {
		return nil, fmt.Errorf("%w: the token is not a JWT and introspection is not configured", ErrInvalidToken)
	}

	form := url.Values{
		"token":           {rawToken},
		"token_type_hint": {"access_token"},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		v.introspectionEndpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, fmt.Errorf("failed to build the introspection request: %w", err)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")
	// client_secret_basic, where both halves are form-urlencoded before they
	// are base64 encoded (RFC 6749 section 2.3.1). http.Request.SetBasicAuth
	// does not do that encoding, so the header is built by hand.
	req.Header.Set("Authorization", "Basic "+base64.StdEncoding.EncodeToString([]byte(
		url.QueryEscape(v.clientID)+":"+url.QueryEscape(v.clientSecret))))

	res, err := v.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("failed to introspect the token: %w", err)
	}
	defer func() {
		_, _ = io.Copy(io.Discard, res.Body)
		_ = res.Body.Close()
	}()

	if res.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("introspection failed with status %d", res.StatusCode)
	}

	var introspection struct {
		Active   bool           `json:"active"`
		Subject  string         `json:"sub"`
		Audience spaceSeparated `json:"aud"`
	}
	if err := json.NewDecoder(res.Body).Decode(&introspection); err != nil {
		return nil, fmt.Errorf("failed to read the introspection response: %w", err)
	}

	// `active` is the whole answer: it is false for a token which never
	// existed, was revoked, or has expired.
	if !introspection.Active {
		return nil, fmt.Errorf("%w: the provider reports the token as inactive", ErrInvalidToken)
	}

	return &Token{
		Subject:  introspection.Subject,
		Audience: introspection.Audience,
		Format:   "opaque",
	}, nil
}

// checkAudience verifies the token was issued for this server.
func (v *TokenVerifier) checkAudience(audience []string) error {
	for _, want := range v.audiences {
		if slices.Contains(audience, want) {
			return nil
		}
	}
	return fmt.Errorf("%w: the token was not issued for this server", ErrInvalidToken)
}

// looksLikeJwt reports whether a token is shaped like a JWT.
//
// The check is on the header rather than on the number of dots alone, so that
// an opaque token which happens to contain two dots is not mistaken for a JWT
// and rejected instead of introspected.
func looksLikeJwt(rawToken string) bool {
	parts := strings.Split(rawToken, ".")
	if len(parts) != 3 {
		return false
	}

	// a JWT header is base64url encoded without padding.
	rawHeader, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return false
	}

	var header struct {
		Alg string `json:"alg"`
	}
	if err := json.Unmarshal(rawHeader, &header); err != nil {
		return false
	}
	return header.Alg != ""
}

// spaceSeparated is a list of strings which accepts both of the shapes such a
// list has in openid-connect: a json array, and a single space-separated
// string. The `aud` and `scope` claims are written both ways in practice.
type spaceSeparated []string

func (s *spaceSeparated) UnmarshalJSON(bs []byte) error {
	var single string
	if err := json.Unmarshal(bs, &single); err == nil {
		*s = strings.Fields(single)
		return nil
	}

	var many []string
	if err := json.Unmarshal(bs, &many); err != nil {
		return err
	}
	*s = many
	return nil
}
