// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package linuxhost

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/hostinfo"
	sigclient "github.com/pepedd864/open-remote/internal/signal/client"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

// Config holds the saved Linux host credentials and device identity.
// Never logged or printed with Token intact.
type Config struct {
	Server        string `json:"server"`
	User          string `json:"user"`
	Token         string `json:"token"`
	DeviceID      string `json:"deviceId"`
	DeviceName    string `json:"deviceName"`
	Accepts       bool   `json:"accepts"`
	FileDirectory string `json:"fileDirectory,omitempty"`
}

func ConfigPath() (string, error) {
	if p := strings.TrimSpace(os.Getenv("OPENREMOTE_HOST_CONFIG")); p != "" {
		return p, nil
	}
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "open-remote", "host.json"), nil
}

func NewDeviceID() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(raw[:]), nil
}

func DefaultDeviceName() string {
	return hostinfo.DeviceNameWithFallback("Linux Host")
}

func DefaultFileDirectory() string {
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return "/tmp"
	}
	downloads := filepath.Join(home, "Downloads")
	if info, err := os.Stat(downloads); err == nil && info.IsDir() {
		return downloads
	}
	return home
}

func LoadConfig(path string) (Config, error) {
	if path == "" {
		var err error
		path, err = ConfigPath()
		if err != nil {
			return Config{}, err
		}
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return Config{}, err
	}
	var cfg Config
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return Config{}, fmt.Errorf("invalid host config %s: %w", path, err)
	}
	if cfg.DeviceName == "" {
		cfg.DeviceName = DefaultDeviceName()
	}
	if cfg.FileDirectory == "" {
		cfg.FileDirectory = DefaultFileDirectory()
	}
	return cfg, nil
}

func SaveConfig(path string, cfg Config) error {
	if path == "" {
		var err error
		path, err = ConfigPath()
		if err != nil {
			return err
		}
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	_ = os.Chmod(dir, 0o700)
	data, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(dir, ".host-*.json")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

func NormalizeServer(origin string) (string, error) {
	origin = strings.TrimRight(strings.TrimSpace(origin), "/")
	if _, err := sigclient.Endpoint(origin, "account/host"); err != nil {
		return "", err
	}
	return origin, nil
}

func IsLocalOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil {
		return false
	}
	h := u.Hostname()
	if strings.EqualFold(h, "localhost") {
		return true
	}
	ip := net.ParseIP(h)
	return ip != nil && ip.IsLoopback()
}

func httpClient() *http.Client {
	return &http.Client{Timeout: 15 * time.Second}
}

// Login authenticates with the Open Remote signaling server, binds a "linux"
// device to the account, and returns the resulting host Config.
func Login(ctx context.Context, origin, user, password, deviceName, existingID, twoFactorCode string) (Config, error) {
	server, err := NormalizeServer(origin)
	if err != nil {
		return Config{}, err
	}
	user = strings.TrimSpace(user)
	if user == "" || password == "" {
		return Config{}, errors.New("email and password are required")
	}
	deviceID := existingID
	if len(deviceID) != 32 {
		deviceID, err = NewDeviceID()
		if err != nil {
			return Config{}, err
		}
	}
	if strings.TrimSpace(deviceName) == "" {
		deviceName = DefaultDeviceName()
	}

	payload := sigproto.Credentials{
		User:     user,
		Password: password,
		Device: &sigproto.LoginDevice{
			ID:       deviceID,
			Name:     strings.TrimSpace(deviceName),
			Platform: "linux",
		},
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return Config{}, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, server+"/api/accounts/login", bytes.NewReader(body))
	if err != nil {
		return Config{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := httpClient().Do(req)
	if err != nil {
		return Config{}, fmt.Errorf("login request failed: %w", err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 32<<10))
	if resp.StatusCode != http.StatusOK {
		return Config{}, decodeAPIError(resp.StatusCode, raw)
	}

	var reply struct {
		User              string `json:"user"`
		Token             string `json:"token"`
		TwoFactorRequired bool   `json:"twoFactorRequired"`
		Ticket            string `json:"ticket"`
	}
	if err := json.Unmarshal(raw, &reply); err != nil {
		return Config{}, fmt.Errorf("invalid login response: %w", err)
	}
	if reply.TwoFactorRequired {
		if strings.TrimSpace(twoFactorCode) == "" {
			return Config{}, errors.New("two-factor code required (pass -code)")
		}
		sess, err := completeTwoFactor(ctx, server, reply.Ticket, strings.TrimSpace(twoFactorCode))
		if err != nil {
			return Config{}, err
		}
		reply.User = sess.User
		reply.Token = sess.Token
	}
	if reply.Token == "" {
		return Config{}, errors.New("server returned empty session token")
	}
	return Config{
		Server:        server,
		User:          reply.User,
		Token:         reply.Token,
		DeviceID:      deviceID,
		DeviceName:    strings.TrimSpace(deviceName),
		Accepts:       true,
		FileDirectory: DefaultFileDirectory(),
	}, nil
}

func completeTwoFactor(ctx context.Context, server, ticket, code string) (sigproto.AccountSession, error) {
	body, _ := json.Marshal(map[string]string{"ticket": ticket, "code": code})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, server+"/api/accounts/login/2fa", bytes.NewReader(body))
	if err != nil {
		return sigproto.AccountSession{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := httpClient().Do(req)
	if err != nil {
		return sigproto.AccountSession{}, err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 32<<10))
	if resp.StatusCode != http.StatusOK {
		return sigproto.AccountSession{}, decodeAPIError(resp.StatusCode, raw)
	}
	var sess sigproto.AccountSession
	if err := json.Unmarshal(raw, &sess); err != nil {
		return sigproto.AccountSession{}, err
	}
	return sess, nil
}

func Logout(ctx context.Context, cfg Config) error {
	if cfg.Server == "" || cfg.Token == "" {
		return nil
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodDelete, strings.TrimRight(cfg.Server, "/")+"/api/account/session", nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+cfg.Token)
	resp, err := httpClient().Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	return nil
}

func decodeAPIError(status int, raw []byte) error {
	var e struct {
		Error string `json:"error"`
	}
	if json.Unmarshal(raw, &e) == nil && e.Error != "" {
		return fmt.Errorf("HTTP %d: %s", status, e.Error)
	}
	return fmt.Errorf("HTTP %d: %s", status, strings.TrimSpace(string(raw)))
}
