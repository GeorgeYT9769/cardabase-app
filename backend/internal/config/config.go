package config

import (
	"errors"
	"net/url"
)

type Config struct {
	DB   DbConfig   `mapstructure:"db"`
	HTTP HttpConfig `mapstructure:"http"`
	Auth AuthConfig `mapstructure:"auth"`
}

type DbConfig struct {
	// ConnectionString is used to connect to the database. It should contain the
	// host, port, user, password with which a connection can be made.
	//
	// E.g.: `user=postgres password=postgres host=localhost port=5432 dbname=postgres`
	ConnectionString string `mapstructure:"connectionString"`
}

// defaultHttpPort is the tcp-port the server listens on when the configuration
// does not specify one.
const defaultHttpPort = 5054

type HttpConfig struct {
	// Port is the tcp-port at which the server should listen. If it is not set,
	// defaultHttpPort is used.
	Port int `mapstructure:"port"`
}

// defaultSigningAlgorithms are the algorithms a JWT access token may be signed
// with when the configuration does not name any. It is deliberately a short
// list: accepting an algorithm the provider never uses only widens what an
// attacker may present.
var defaultSigningAlgorithms = []string{"RS256"}

type AuthConfig struct {
	// Disabled turns token validation off completely, which leaves the api open
	// to anyone who can reach it. It exists so the server can be run locally
	// without an identity provider, and should never be set in production.
	Disabled bool `mapstructure:"disabled"`
	// Issuer is the base url of the openid-connect provider, the one which
	// serves /.well-known/openid-configuration. Tokens from any other issuer
	// are rejected.
	//
	// E.g.: `https://my-instance.zitadel.cloud`
	Issuer string `mapstructure:"issuer"`
	// Audiences are the audiences this server accepts. A token is only valid
	// here when it was issued for at least one of them, which is what keeps a
	// token meant for another application of the same provider from opening
	// this api.
	//
	// E.g.: `["123456789@cardabase"]`
	Audiences []string `mapstructure:"audiences"`
	// SigningAlgorithms are the algorithms a JWT access token may be signed
	// with. Defaults to defaultSigningAlgorithms.
	SigningAlgorithms []string `mapstructure:"signingAlgorithms"`
	// ClientId and ClientSecret are the credentials with which this server
	// identifies itself at the introspection endpoint of the provider. They are
	// only needed to validate opaque (non-JWT) access tokens; without them such
	// tokens are rejected.
	ClientId     string `mapstructure:"clientId"`
	ClientSecret string `mapstructure:"clientSecret"`
}

const (
	envPrefix         = "CARDABASE"
	defaultConfigName = "config"
	envFileSuffix     = "_FILE"
)

var configSearchPaths = []string{".", "/etc/cardabase"}

var envKeys = map[string]string{
	"db.connectionString":    envPrefix + "_DB_CONNECTION_STRING",
	"http.port":              envPrefix + "_HTTP_PORT",
	"auth.disabled":          envPrefix + "_AUTH_DISABLED",
	"auth.issuer":            envPrefix + "_AUTH_ISSUER",
	"auth.audiences":         envPrefix + "_AUTH_AUDIENCES",
	"auth.signingAlgorithms": envPrefix + "_AUTH_SIGNING_ALGORITHMS",
	"auth.clientId":          envPrefix + "_AUTH_CLIENT_ID",
	"auth.clientSecret":      envPrefix + "_AUTH_CLIENT_SECRET",
}

// Validate checks whether the configuration is valid.
func (cfg *Config) Validate() error {
	var errs []error

	if cfg.HTTP.Port < 1 || cfg.HTTP.Port > 65535 {
		errs = append(errs, errors.New("the http port must be between 1 and 65535"))
	}

	if cfg.DB.ConnectionString == "" {
		errs = append(errs, errors.New("no db connection-string in db configuration"))
	}

	errs = append(errs, cfg.Auth.validate()...)

	if len(errs) > 0 {
		return errors.Join(errs...)
	}
	return nil
}

// Redacted creates a copy of the configuration without sensitive information.
func (cfg *Config) Redacted() Config {
	return Config{
		DB: DbConfig{},
		HTTP: HttpConfig{
			Port: cfg.HTTP.Port,
		},
		Auth: AuthConfig{
			Disabled:          cfg.Auth.Disabled,
			Issuer:            cfg.Auth.Issuer,
			Audiences:         cfg.Auth.Audiences,
			SigningAlgorithms: cfg.Auth.SigningAlgorithms,
			ClientId:          cfg.Auth.ClientId,
			// the client-secret is deliberately left out.
		},
	}
}

// validate checks whether the authentication configuration is usable and
// returns everything which is wrong with it.
func (cfg *AuthConfig) validate() []error {
	if cfg.Disabled {
		return nil
	}

	var errs []error

	if cfg.Issuer == "" {
		errs = append(errs, errors.New("no issuer in auth configuration"))
	} else if u, err := url.Parse(cfg.Issuer); err != nil || u.Scheme == "" || u.Host == "" {
		errs = append(errs, errors.New("the auth issuer must be an absolute url"))
	}

	// without an audience every token the provider ever issued, for any
	// application, would be accepted here.
	if len(cfg.Audiences) == 0 {
		errs = append(errs, errors.New("no audiences in auth configuration"))
	}

	// a secret without an id (or the other way around) cannot authenticate
	// anything, and silently ignoring it would turn into "why are my opaque
	// tokens rejected" later on.
	if (cfg.ClientId == "") != (cfg.ClientSecret == "") {
		errs = append(errs, errors.New("the auth client-id and client-secret have to be configured together"))
	}

	return errs
}
