package config

import (
	"errors"
	"os"
	"strings"

	errorspkg "github.com/pkg/errors"
	"github.com/spf13/viper"
)

func applyEnvFiles(v *viper.Viper) error {
	for key, env := range envKeys {
		env += envFileSuffix

		path, ok := os.LookupEnv(env)
		if !ok || path == "" {
			continue
		}

		content, err := os.ReadFile(path)
		if err != nil {
			return errorspkg.Wrapf(err, "failed to read the file %s points at", env)
		}

		value := strings.TrimSpace(string(content))
		if value == "" {
			return errorspkg.Errorf("%s points at an empty file (%s)", env, path)
		}

		v.Set(key, value)
	}

	return nil
}

// New creates the viper instance this server configures itself with: the
// defaults, the environment bindings and the places a config file is searched
// for.
func New() *viper.Viper {
	v := viper.New()

	v.SetDefault("http.port", defaultHttpPort)
	v.SetDefault("auth.signingAlgorithms", defaultSigningAlgorithms)

	// values which are not bound explicitly below (none at the moment, but a
	// new key is easily forgotten) are still readable as CARDABASE_SECTION_KEY.
	v.SetEnvPrefix(envPrefix)
	v.SetEnvKeyReplacer(strings.NewReplacer(".", "_"))
	v.AutomaticEnv()

	for key, env := range envKeys {
		// the error is only returned for an empty key, which cannot happen for
		// the constants above.
		_ = v.BindEnv(key, env)
	}

	v.SetConfigName(defaultConfigName)
	for _, path := range configSearchPaths {
		v.AddConfigPath(path)
	}

	return v
}

// Load reads the configuration. Values are taken from, in decreasing order of
// precedence: `<VARIABLE>_FILE` environment variables, environment variables,
// the configuration file, and the defaults in this file.
func Load(configPath string) (*Config, error) {
	return LoadWith(New(), configPath)
}

// LoadWith is Load on an existing viper instance, for callers which bound
// command-line flags or extra sources to it first.
func LoadWith(v *viper.Viper, configPath string) (*Config, error) {
	if configPath != "" {
		v.SetConfigFile(configPath)
	}

	if err := v.ReadInConfig(); err != nil {
		var notFound viper.ConfigFileNotFoundError
		if configPath != "" || !errors.As(err, &notFound) {
			return nil, errorspkg.Wrap(err, "failed to read config file")
		}
	}

	if err := applyEnvFiles(v); err != nil {
		return nil, err
	}

	cfg := &Config{}
	if err := v.Unmarshal(cfg); err != nil {
		return nil, errorspkg.Wrap(err, "failed to parse config")
	}

	// a key which is present but empty (`"port": 0`) gets past the defaults
	// above, so the fallbacks are repeated here.
	if cfg.HTTP.Port == 0 {
		cfg.HTTP.Port = defaultHttpPort
	}
	if len(cfg.Auth.SigningAlgorithms) == 0 {
		cfg.Auth.SigningAlgorithms = defaultSigningAlgorithms
	}

	return cfg, nil
}
