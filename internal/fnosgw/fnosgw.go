// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

// Package fnosgw obtains and caches fnOS unified gateway session cookies
// (fnwg_token + ost) so non-browser OpenRemote clients can traverse the fnOS
// gateway at /app/{appname} without touching system nginx configs.
package fnosgw

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/rsa"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// Entry is the locally persisted gateway session record. It is stored in the
// current OS user's private config directory (mode 0600) so both the Flutter
// UI and spawned open-remote helper processes share the same login state.
type Entry struct {
	Origin    string `json:"origin"` // fnOS root origin, e.g. https://nas.example.com
	Server    string `json:"server"` // OpenRemote base URL, e.g. https://nas.example.com/app/openremote
	Username  string `json:"username,omitempty"`
	Password  string `json:"password,omitempty"`
	Cookie    string `json:"cookie"`
	UpdatedAt int64  `json:"updatedAt"`
}

// FilePath returns the shared cache path for the current OS user.
func FilePath() string {
	if p := strings.TrimSpace(os.Getenv("OPENREMOTE_GATEWAY_FILE")); p != "" {
		return p
	}
	base, err := os.UserConfigDir()
	if err != nil || base == "" {
		if home, herr := os.UserHomeDir(); herr == nil && home != "" {
			base = filepath.Join(home, ".config")
		} else {
			return ""
		}
	}
	return filepath.Join(base, "OpenRemote", "fnos-gateway.json")
}

var cache struct {
	sync.Mutex
	path string
	mod  time.Time
	has  bool
	in   *Entry
}

// Load reads the persisted entry from disk (bypasses cache).
func Load() (*Entry, error) {
	p := FilePath()
	if p == "" {
		return nil, errors.New("无法确定本地配置目录")
	}
	b, err := os.ReadFile(p)
	if err != nil {
		return nil, err
	}
	var e Entry
	if err := json.Unmarshal(b, &e); err != nil {
		return nil, err
	}
	e.Cookie = CleanCookie(e.Cookie)
	return &e, nil
}

// Save atomically writes the entry with user-only permissions.
func Save(e *Entry) error {
	p := FilePath()
	if p == "" {
		return errors.New("无法确定本地配置目录")
	}
	if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
		return err
	}
	e.Cookie = CleanCookie(e.Cookie)
	b, err := json.MarshalIndent(e, "", "  ")
	if err != nil {
		return err
	}
	tmp := fmt.Sprintf("%s.%d.tmp", p, os.Getpid())
	if err := os.WriteFile(tmp, b, 0600); err != nil {
		return err
	}
	_ = os.Chmod(tmp, 0600)
	if err := os.Rename(tmp, p); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	cache.Lock()
	cache.has = false
	cache.Unlock()
	return nil
}

// CleanCookie keeps only the cookies accepted by the current fnOS gateway
// (fnwg_token + ost). The legacy fnos-token cookie must never accompany them.
func CleanCookie(raw string) string {
	var pairs []string
	for _, part := range strings.Split(raw, ";") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		k, _, ok := strings.Cut(part, "=")
		k = strings.TrimSpace(k)
		if !ok {
			continue
		}
		switch k {
		case "fnwg_token", "ost":
			pairs = append(pairs, part)
		}
	}
	if len(pairs) > 0 {
		return strings.Join(pairs, "; ")
	}
	// Legacy fnOS fallback: fnos-token alone.
	for _, part := range strings.Split(raw, ";") {
		part = strings.TrimSpace(part)
		if strings.HasPrefix(part, "fnos-token=") {
			return part
		}
	}
	return ""
}

func normAuthority(u *url.URL) string {
	host := strings.ToLower(u.Hostname())
	port := u.Port()
	if port == "" || (u.Scheme == "https" && port == "443") || (u.Scheme == "http" && port == "80") {
		return host
	}
	return net.JoinHostPort(host, port)
}

// CookieFor returns the gateway Cookie header value to send with a request
// to rawURL, or "" when the URL is not covered by the cached gateway entry.
func CookieFor(rawURL string) string {
	u, err := url.Parse(rawURL)
	if err != nil || u.Hostname() == "" {
		return ""
	}
	cache.Lock()
	defer cache.Unlock()
	e := loadCachedLocked()
	if e == nil || e.Cookie == "" {
		return ""
	}
	baseStr := e.Server
	if baseStr == "" {
		baseStr = e.Origin
	}
	bu, err := url.Parse(baseStr)
	if err != nil || bu.Hostname() == "" {
		return ""
	}
	if normAuthority(u) != normAuthority(bu) {
		return ""
	}
	prefix := strings.TrimRight(bu.Path, "/")
	if prefix != "" {
		if u.Path != prefix && !strings.HasPrefix(u.Path, prefix+"/") {
			return ""
		}
	}
	return CleanCookie(e.Cookie)
}

func loadCachedLocked() *Entry {
	p := FilePath()
	if p == "" {
		return nil
	}
	st, err := os.Stat(p)
	if err != nil {
		return nil
	}
	if cache.has && cache.path == p && st.ModTime().Equal(cache.mod) {
		return cache.in
	}
	b, err := os.ReadFile(p)
	if err != nil {
		return nil
	}
	var e Entry
	if json.Unmarshal(b, &e) != nil {
		return nil
	}
	e.Cookie = CleanCookie(e.Cookie)
	cache.path = p
	cache.mod = st.ModTime()
	cache.has = true
	cache.in = &e
	return &e
}

var refreshMu sync.Mutex
var lastRefreshAt time.Time
var lastRefreshCookie string

// RefreshForServer forces a fresh fnOS login for the cached gateway covering
// rawURL using stored credentials. Concurrent callers coalesce within 20s.
func RefreshForServer(ctx context.Context, rawURL string) (string, error) {
	e, err := Load()
	if err != nil {
		return "", err
	}
	if e.Username == "" || e.Password == "" {
		return "", errors.New("没有已保存的飞牛账号密码，请手动重新登录飞牛")
	}
	u, perr := url.Parse(rawURL)
	if perr == nil && u.Hostname() != "" {
		ou, _ := url.Parse(e.Origin)
		if ou != nil && !strings.EqualFold(u.Hostname(), ou.Hostname()) {
			return e.Cookie, errors.New("请求地址与缓存的飞牛网关不是同一台")
		}
	}
	target := e.Server
	if target == "" {
		target = e.Origin
	}
	refreshMu.Lock()
	defer refreshMu.Unlock()
	if time.Since(lastRefreshAt) < 20*time.Second && lastRefreshCookie != "" {
		return lastRefreshCookie, nil
	}
	updated, err := Login(ctx, target, e.Username, e.Password, "")
	if err != nil {
		return "", err
	}
	lastRefreshAt = time.Now()
	lastRefreshCookie = updated.Cookie
	return updated.Cookie, nil
}

func normalizeServerURL(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", errors.New("服务器地址不能为空")
	}
	if !strings.Contains(raw, "://") {
		raw = "https://" + raw
	}
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" {
		return "", errors.New("服务器地址格式不正确")
	}
	if u.Scheme != "https" && u.Scheme != "http" {
		return "", errors.New("服务器地址仅支持 http 或 https")
	}
	u.RawQuery = ""
	u.Fragment = ""
	u.User = nil
	u.Path = strings.TrimRight(u.Path, "/")
	return u.String(), nil
}

type wsSession struct {
	ws  *websocket.Conn
	key []byte
	iv  []byte
	rsa []byte // RSA-encrypted AES key (base64)
	si  any
}

func randHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func aesCBC(data, key, iv []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	pad := aes.BlockSize - len(data)%aes.BlockSize
	padded := make([]byte, 0, len(data)+pad)
	padded = append(padded, data...)
	padded = append(padded, bytes.Repeat([]byte{byte(pad)}, pad)...)
	out := make([]byte, len(padded))
	cipher.NewCBCEncrypter(block, iv).CryptBlocks(out, padded)
	return out, nil
}

func dialFnOSWS(ctx context.Context, rootOrigin string, existingCookie string) (*wsSession, error) {
	u, err := url.Parse(rootOrigin)
	if err != nil || u.Hostname() == "" {
		return nil, errors.New("飞牛根地址无效")
	}
	scheme := "wss"
	if u.Scheme == "http" {
		scheme = "ws"
	}
	wsURL := (&url.URL{Scheme: scheme, Host: u.Host, Path: "/websocket", RawQuery: "type=main"}).String()
	tr := http.DefaultTransport.(*http.Transport).Clone()
	// fnOS on LAN or self-signed certificates may use private CAs; gateway cookies
	// still go only to the exact host/port specified by the user.
	tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // #nosec G402 -- user-specified self-hosted NAS endpoint
	client := &http.Client{Transport: tr}
	hdr := make(http.Header)
	if existingCookie != "" {
		hdr.Set("Cookie", existingCookie)
	}
	ws, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr, HTTPClient: client})
	if err != nil {
		return nil, fmt.Errorf("无法连接飞牛登录通道 %s：%w", wsURL, err)
	}
	ws.SetReadLimit(4 << 20)

	c := &wsSession{ws: ws}
	// 1) si
	siResp, err := c.call(ctx, map[string]any{"req": "util.getSI", "reqid": randHex(8)})
	if err != nil {
		ws.CloseNow()
		return nil, err
	}
	si, ok := siResp["si"]
	if !ok {
		ws.CloseNow()
		return nil, errors.New("飞牛未返回会话标识 si")
	}
	c.si = si

	// 2) RSA public key
	pubResp, err := c.call(ctx, map[string]any{"req": "util.crypto.getRSAPub", "reqid": randHex(8)})
	if err != nil {
		ws.CloseNow()
		return nil, err
	}
	pubStr, _ := pubResp["pub"].(string)
	block, _ := pem.Decode([]byte(pubStr))
	if block == nil {
		ws.CloseNow()
		return nil, errors.New("飞牛 RSA 公钥格式无效")
	}
	var rsaPub *rsa.PublicKey
	if k, err := x509.ParsePKIXPublicKey(block.Bytes); err == nil {
		rsaPub, _ = k.(*rsa.PublicKey)
	} else if k1, err1 := x509.ParsePKCS1PublicKey(block.Bytes); err1 == nil {
		rsaPub = k1
	}
	if rsaPub == nil {
		ws.CloseNow()
		return nil, errors.New("无法解析飞牛 RSA 公钥")
	}

	// AES-256 key is a 32-char ASCII alphanumeric string (matches web client).
	const alphabet = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
	rawKey := make([]byte, 32)
	rnd := make([]byte, 32)
	_, _ = rand.Read(rnd)
	for i := range rawKey {
		rawKey[i] = alphabet[int(rnd[i])%len(alphabet)]
	}
	iv := make([]byte, 16)
	_, _ = rand.Read(iv)
	encKey, err := rsa.EncryptPKCS1v15(rand.Reader, rsaPub, rawKey)
	if err != nil {
		ws.CloseNow()
		return nil, err
	}
	c.key = rawKey
	c.iv = iv
	c.rsa = encKey
	return c, nil
}

func (c *wsSession) close() {
	if c != nil && c.ws != nil {
		_ = c.ws.CloseNow()
	}
}

func (c *wsSession) call(ctx context.Context, payload map[string]any) (map[string]any, error) {
	wantID, _ := payload["reqid"].(string)
	if wantID == "" {
		wantID = randHex(8)
		payload["reqid"] = wantID
	}
	var toSend map[string]any
	if c.key != nil {
		if _, hasSi := payload["si"]; !hasSi && c.si != nil {
			payload["si"] = c.si
		}
		plain, err := json.Marshal(payload)
		if err != nil {
			return nil, err
		}
		enc, err := aesCBC(plain, c.key, c.iv)
		if err != nil {
			return nil, err
		}
		toSend = map[string]any{
			"req": "encrypted",
			"iv":  base64.StdEncoding.EncodeToString(c.iv),
			"rsa": base64.StdEncoding.EncodeToString(c.rsa),
			"aes": base64.StdEncoding.EncodeToString(enc),
		}
	} else {
		toSend = payload
	}
	b, err := json.Marshal(toSend)
	if err != nil {
		return nil, err
	}
	callCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	if err := c.ws.Write(callCtx, websocket.MessageText, b); err != nil {
		return nil, fmt.Errorf("发送飞牛登录请求失败：%w", err)
	}
	for {
		typ, data, err := c.ws.Read(callCtx)
		if err != nil {
			return nil, fmt.Errorf("读取飞牛登录响应超时或断开：%w", err)
		}
		if typ != websocket.MessageText {
			continue
		}
		var m map[string]any
		if json.Unmarshal(data, &m) != nil {
			continue
		}
		gotID, _ := m["reqid"].(string)
		if wantID != "" && gotID != "" && gotID != wantID {
			continue
		}
		return m, nil
	}
}

func loginErrFromResponse(m map[string]any) error {
	errno := 0
	switch v := m["errno"].(type) {
	case float64:
		errno = int(v)
	case string:
		n, _ := strconv.Atoi(v)
		errno = n
	}
	msg, _ := m["errmsg"].(string)
	if errno != 0 || m["result"] == "fail" {
		switch errno {
		case 131072:
			return errors.New("飞牛账号或密码错误")
		case 135168:
			return errors.New("飞牛登录凭证无效，请重试")
		case 131089:
			return errors.New("当前 IP 因连续登录失败被飞牛临时封禁，请稍后再试")
		case 135040, 135041:
			return fmt.Errorf("飞牛二步验证码错误或已过期：%s", msg)
		default:
			if msg != "" {
				return fmt.Errorf("飞牛登录失败（错误码 %d）：%s", errno, msg)
			}
			return fmt.Errorf("飞牛登录失败（错误码 %d）", errno)
		}
	}
	return nil
}

func verifyGatewayCookie(ctx context.Context, rootOrigin, cookie string) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rootOrigin+"/app/token", nil)
	if err != nil {
		return err
	}
	req.Header.Set("Cookie", cookie)
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // #nosec G402
	client := &http.Client{Transport: tr, Timeout: 15 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("验证飞牛通行证失败：%w", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if resp.StatusCode != http.StatusOK || strings.TrimSpace(string(body)) == "invalid token" {
		return fmt.Errorf("飞牛通行证验证未通过（HTTP %d）", resp.StatusCode)
	}
	return nil
}

// Login performs fnOS user.login (and optional 2FA loginVerify when otpCode is
// given) over WebSocket, exchanges the ticket via POST /app/ticket, validates
// the resulting cookie pair and saves it to the shared user cache file.
// serverOrOrigin may be either the fnOS root origin or the OpenRemote gateway
// base URL (e.g. https://enheng.shenzhuo.vip/app/openremote).
func Login(ctx context.Context, serverOrOrigin, username, password, otpCode string) (*Entry, error) {
	serverNorm, err := normalizeServerURL(serverOrOrigin)
	if err != nil {
		return nil, err
	}
	su, _ := url.Parse(serverNorm)
	rootOrigin := (&url.URL{Scheme: su.Scheme, Host: su.Host}).String()
	if strings.TrimSpace(username) == "" || password == "" {
		return nil, errors.New("飞牛账号和密码不能为空")
	}
	username = strings.TrimSpace(username)

	oldCookie := ""
	if old, err := Load(); err == nil {
		oldCookie = old.Cookie
	}
	ws, err := dialFnOSWS(ctx, rootOrigin, oldCookie)
	if err != nil {
		return nil, err
	}
	defer ws.close()

	did := randHex(16)
	resp, err := ws.call(ctx, map[string]any{
		"req":        "user.login",
		"user":       username,
		"password":   password,
		"deviceName": "OpenRemote",
		"deviceType": "Browser",
		"stay":       true,
		"did":        did,
		"ver":        2,
	})
	if err != nil {
		return nil, err
	}

	// Handle two-factor authentication when required by fnOS.
	needTFA := (resp["isTwofaEnforced"] == true || resp["isBindTwofaSecret"] == true) && resp["accessToken"] != nil
	if needTFA {
		if resp["ticket"] != nil && resp["ticket"] != "" {
			// Some configurations still issue ticket directly when trusted.
		} else {
			if strings.TrimSpace(otpCode) == "" {
				return nil, errors.New("该飞牛账号开启了二次验证，请在登录时填写验证码")
			}
			accessToken, _ := resp["accessToken"].(string)
			resp, err = ws.call(ctx, map[string]any{
				"req":             "user.2fa.loginVerify",
				"accessToken":     accessToken,
				"code":            strings.TrimSpace(otpCode),
				"isTrustedDevice": false,
				"stay":            true,
				"deviceName":      "OpenRemote",
				"deviceType":      "Browser",
				"did":             did,
				"ver":             2,
			})
			if err != nil {
				return nil, err
			}
		}
	}
	if err := loginErrFromResponse(resp); err != nil {
		return nil, err
	}
	ticket, _ := resp["ticket"].(string)
	if ticket == "" {
		// Surface errno-bearing fail responses not caught above.
		if err := loginErrFromResponse(resp); err != nil {
			return nil, err
		}
		return nil, errors.New("飞牛登录响应中未包含 ticket 票据")
	}

	// Exchange ticket for gateway cookies via POST <root>/app/ticket.
	jar, _ := cookiejar.New(nil)
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // #nosec G402
	client := &http.Client{Transport: tr, Timeout: 15 * time.Second, Jar: jar}
	bodyBytes, _ := json.Marshal(map[string]string{"ticket": ticket})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, rootOrigin+"/app/ticket", bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	tresp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("请求 /app/ticket 换取网关 Cookie 失败：%w", err)
	}
	defer tresp.Body.Close()
	rbody, _ := io.ReadAll(io.LimitReader(tresp.Body, 64<<10))
	if tresp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("飞牛 /app/ticket 换票失败（HTTP %d）：%s", tresp.StatusCode, strings.TrimSpace(string(rbody)))
	}

	cookieParts := make([]string, 0, 4)
	seen := map[string]bool{}
	collect := func(cookies []*http.Cookie) {
		for _, ck := range cookies {
			if ck.Name == "fnwg_token" || ck.Name == "ost" || ck.Name == "fnos-token" {
				if !seen[ck.Name] {
					seen[ck.Name] = true
					cookieParts = append(cookieParts, ck.Name+"="+ck.Value)
				}
			}
		}
	}
	collect(tresp.Cookies())
	if rootURL, perr := url.Parse(rootOrigin); perr == nil {
		collect(jar.Cookies(rootURL))
	}
	cookie := CleanCookie(strings.Join(cookieParts, "; "))
	if cookie == "" {
		return nil, errors.New("飞牛 /app/ticket 响应未下发网关 Cookie（fnwg_token/ost）")
	}

	vctx, vcancel := context.WithTimeout(ctx, 15*time.Second)
	err = verifyGatewayCookie(vctx, rootOrigin, cookie)
	vcancel()
	if err != nil {
		return nil, err
	}

	entry := &Entry{
		Origin:    rootOrigin,
		Server:    serverNorm,
		Username:  username,
		Password:  password,
		Cookie:    cookie,
		UpdatedAt: time.Now().Unix(),
	}
	if err := Save(entry); err != nil {
		return nil, fmt.Errorf("保存飞牛通行证缓存失败：%w", err)
	}
	return entry, nil
}
