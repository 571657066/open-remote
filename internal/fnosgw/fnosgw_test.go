package fnosgw

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/coder/websocket"
)

func TestCleanCookie(t *testing.T) {
	got := CleanCookie("fnos-token=bad; ost=abc; fnwg_token=xyz; other=1")
	if got != "ost=abc; fnwg_token=xyz" {
		t.Fatalf("unexpected clean cookie: %q", got)
	}
	if CleanCookie("fnos-token=old; a=b") != "fnos-token=old" {
		t.Fatalf("expected legacy fallback")
	}
}

func TestLoginAndCookieFor(t *testing.T) {
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	pubDER, _ := x509.MarshalPKIXPublicKey(&priv.PublicKey)
	pubPEM := string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: pubDER}))

	mux := http.NewServeMux()
	mux.HandleFunc("GET /websocket", func(w http.ResponseWriter, r *http.Request) {
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer ws.CloseNow()
		for {
			_, data, err := ws.Read(r.Context())
			if err != nil {
				return
			}
			var m map[string]any
			_ = json.Unmarshal(data, &m)
			reqid := m["reqid"]
			switch m["req"] {
			case "util.getSI":
				_ = wsjsonWrite(ws, map[string]any{"result": "succ", "reqid": reqid, "si": "123456"})
			case "util.crypto.getRSAPub":
				_ = wsjsonWrite(ws, map[string]any{"result": "succ", "reqid": reqid, "pub": pubPEM})
			case "encrypted":
				keyEnc, _ := base64.StdEncoding.DecodeString(m["rsa"].(string))
				key, err := rsa.DecryptPKCS1v15(rand.Reader, priv, keyEnc)
				if err != nil {
					t.Errorf("rsa decrypt failed: %v", err)
					return
				}
				iv, _ := base64.StdEncoding.DecodeString(m["iv"].(string))
				ct, _ := base64.StdEncoding.DecodeString(m["aes"].(string))
				block, _ := aes.NewCipher(key)
				pt := make([]byte, len(ct))
				cipher.NewCBCDecrypter(block, iv).CryptBlocks(pt, ct)
				pad := int(pt[len(pt)-1])
				pt = pt[:len(pt)-pad]
				var inner map[string]any
				if json.Unmarshal(pt, &inner) != nil {
					t.Errorf("bad inner json: %s", string(pt))
					return
				}
				switch inner["req"] {
				case "user.login":
					if inner["user"] != "admin" || inner["password"] != "secret123" {
						_ = wsjsonWrite(ws, map[string]any{"result": "fail", "errno": 131072, "reqid": inner["reqid"]})
						continue
					}
					_ = wsjsonWrite(ws, map[string]any{"result": "succ", "reqid": inner["reqid"], "ticket": "ticket-xyz", "token": "tok"})
				default:
					t.Errorf("unexpected inner req: %v", inner["req"])
				}
			}
		}
	})
	mux.HandleFunc("POST /app/ticket", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body["ticket"] != "ticket-xyz" {
			w.WriteHeader(401)
			_, _ = w.Write([]byte("invalid ticket"))
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "fnwg_token", Value: "wg-abc"})
		http.SetCookie(w, &http.Cookie{Name: "ost", Value: "ost-def"})
		_ = json.NewEncoder(w).Encode(map[string]any{"csrfToken": "csrf"})
	})
	mux.HandleFunc("GET /app/token", func(w http.ResponseWriter, r *http.Request) {
		c, err1 := r.Cookie("fnwg_token")
		o, err2 := r.Cookie("ost")
		if err1 != nil || err2 != nil || c.Value != "wg-abc" || o.Value != "ost-def" {
			w.WriteHeader(401)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"token": "t"})
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()

	tmp := t.TempDir()
	t.Setenv("OPENREMOTE_GATEWAY_FILE", filepath.Join(tmp, "fnos-gateway.json"))
	cache.Lock()
	cache.has = false
	cache.Unlock()

	serverBase := srv.URL + "/app/openremote"
	e, err := Login(context.Background(), serverBase, "admin", "secret123", "")
	if err != nil {
		t.Fatalf("Login failed: %v", err)
	}
	if e.Cookie != "fnwg_token=wg-abc; ost=ost-def" {
		t.Fatalf("unexpected cookie: %s", e.Cookie)
	}
	if got := CookieFor(serverBase + "/api/host"); got != e.Cookie {
		t.Fatalf("CookieFor matching path returned %q", got)
	}
	if got := CookieFor(serverBase + "/api/turn-ws"); got != e.Cookie {
		t.Fatalf("CookieFor turn-ws returned %q", got)
	}
	if got := CookieFor(srv.URL + "/other-app/api"); got != "" {
		t.Fatalf("CookieFor leaked to other path: %q", got)
	}
	if _, err := Login(context.Background(), serverBase, "admin", "wrong", ""); err == nil || !strings.Contains(err.Error(), "飞牛账号或密码错误") {
		t.Fatalf("expected Chinese password error, got %v", err)
	}
}

func wsjsonWrite(ws *websocket.Conn, v any) error {
	b, _ := json.Marshal(v)
	return ws.Write(context.Background(), websocket.MessageText, b)
}
