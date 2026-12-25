package config

import (
	"encoding/hex"
	"encoding/json"
	"os"
	"os/user"
	"path/filepath"
	"strings"
	"unicode/utf16"
)

const (
	SharedConfigDir  = "/Users/Shared/PrintToCloud"
	SharedConfigFile = "/Users/Shared/PrintToCloud/config.json"
	DefaultPort      = 12600
	DefaultServerIP  = "127.0.0.1"
)

type Config struct {
	ServerIP   string `json:"server_ip"`
	ServerPort int    `json:"server_port"`
	Username   string `json:"username"`
	Password   string `json:"password,omitempty"`
	AutoLogin  bool   `json:"auto_login"`
	LoggedIn   bool   `json:"logged_in"`
	OSUser     string `json:"os_user"`
}

func DefaultConfig() *Config {
	osUser := "macos"
	if u, err := user.Current(); err == nil && u.Username != "" {
		osUser = u.Username
	}
	return &Config{
		ServerIP:   DefaultServerIP,
		ServerPort: DefaultPort,
		AutoLogin:  true,
		OSUser:     osUser,
	}
}

func Load() (*Config, error) {
	cfg := DefaultConfig()
	data, err := os.ReadFile(SharedConfigFile)
	if err != nil {
		if os.IsNotExist(err) {
			// Try importing from Windows rsprinter.ini if located nearby
			importWindowsINI(cfg)
			return cfg, nil
		}
		return cfg, err
	}
	if err := json.Unmarshal(data, cfg); err != nil {
		return cfg, err
	}
	if cfg.ServerPort == 0 {
		cfg.ServerPort = DefaultPort
	}
	if cfg.OSUser == "" {
		if u, err := user.Current(); err == nil && u.Username != "" {
			cfg.OSUser = u.Username
		}
	}
	return cfg, nil
}

func Save(cfg *Config) error {
	if cfg.ServerPort == 0 {
		cfg.ServerPort = DefaultPort
	}
	if err := os.MkdirAll(SharedConfigDir, 0777); err != nil {
		return err
	}
	_ = os.Chmod(SharedConfigDir, 0777)
	data, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(SharedConfigFile, data, 0644); err != nil {
		return err
	}
	_ = os.Chmod(SharedConfigFile, 0644)
	return nil
}

func importWindowsINI(cfg *Config) {
	var candidates []string
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		candidates = append(candidates,
			filepath.Join(dir, "rsprinter.ini"),
			filepath.Join(dir, "..", "rsprinter.ini"),
			filepath.Join(dir, "..", "..", "rsprinter.ini"),
		)
	}
	for _, p := range candidates {
		data, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		for _, line := range strings.Split(string(data), "\n") {
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "ServerIP=") {
				ip := strings.TrimSpace(strings.TrimPrefix(line, "ServerIP="))
				if ip != "" {
					cfg.ServerIP = ip
				}
			} else if strings.HasPrefix(line, "user=") {
				hexUser := strings.TrimSpace(strings.TrimPrefix(line, "user="))
				if decoded := decodeHexUTF16LE(hexUser); decoded != "" {
					cfg.Username = decoded
				}
			}
		}
		return
	}
}

func decodeHexUTF16LE(s string) string {
	b, err := hex.DecodeString(s)
	if err != nil || len(b)%2 != 0 {
		return ""
	}
	u16 := make([]uint16, len(b)/2)
	for i := 0; i < len(u16); i++ {
		u16[i] = uint16(b[2*i]) | uint16(b[2*i+1])<<8
	}
	return string(utf16.Decode(u16))
}
