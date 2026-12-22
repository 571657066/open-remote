// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

package signal

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func accountsForTest(t *testing.T) *AccountStore {
	t.Helper()
	store, err := OpenAccounts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return store
}

func seedAccountSession(t *testing.T, store *AccountStore, serverURL string, creds Credentials) AccountSession {
	t.Helper()
	if err := store.register(creds); err != nil {
		t.Fatal(err)
	}
	var session AccountSession
	accountRequest(t, serverURL, "POST", "/api/accounts/login", "", Credentials{User: creds.User, Password: creds.Password, Device: creds.Device}, 200, &session)
	return session
}

func accountRequest(t *testing.T, server, method, path, token string, body any, want int, result any) {
	t.Helper()
	var reader io.Reader
	if raw, ok := body.([]byte); ok {
		reader = bytes.NewReader(raw)
	} else if body != nil {
		data, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(data)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, method, server+path, reader)
	if err != nil {
		t.Fatal(err)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != want {
		t.Fatalf("%s %s: got %d, want %d", method, path, resp.StatusCode, want)
	}
	if result != nil {
		if data, ok := result.(*[]byte); ok {
			*data, err = io.ReadAll(resp.Body)
			if err != nil {
				t.Fatal(err)
			}
			return
		}
		if err := json.NewDecoder(resp.Body).Decode(result); err != nil {
			t.Fatal(err)
		}
	}
}

func TestAccountPasswordAndSessionLifetime(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	login := Credentials{User: " Test.Account@Example.COM ", Password: strings.Repeat("demo", 3)}
	registered := seedAccountSession(t, store, server.URL, login)
	if registered.User != "test.account@example.com" || !tokenRule.MatchString(registered.Token) {
		t.Fatal("invalid login response")
	}
	if err := store.register(login); err != errAccountExists {
		t.Fatalf("duplicate register: got %v, want %v", err, errAccountExists)
	}
	var current AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: login.User, Password: "wrong password"}, 401, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", login, 200, &current)
	if current.Token == registered.Token {
		t.Fatal("logins reused a session token")
	}
	accountRequest(t, server.URL, "DELETE", "/api/account/session", current.Token, nil, 204, nil)
	accountRequest(t, server.URL, "GET", "/api/account/devices", current.Token, nil, 401, nil)
	accountRequest(t, server.URL, "GET", "/api/account/devices", registered.Token, nil, 200, nil)
	if err := atomicJSON(filepath.Join(store.directory, "sessions", tokenKey(registered.Token)+".json"), identity{User: registered.User, Expires: time.Now().Add(-time.Second).Unix()}); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "GET", "/api/account/devices", registered.Token, nil, 401, nil)
}

func TestDisabledAccountCannotSignInOrUseSessions(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	creds := Credentials{User: "disabled@example.com", Password: strings.Repeat("demo", 3)}
	session := seedAccountSession(t, store, server.URL, creds)
	if err := store.setDisabled(creds.User, true); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "GET", "/api/account", session.Token, nil, 401, nil)
	var failure struct {
		Code string `json:"code"`
	}
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", creds, 403, &failure)
	if failure.Code != "account_disabled" {
		t.Fatalf("unexpected login error code %q", failure.Code)
	}
	if err := store.setDisabled(creds.User, false); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "GET", "/api/account", session.Token, nil, 200, nil)
}

func TestPasswordResetRevokesOnlyTheOwnersSessions(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	login := Credentials{User: "reset@example.com", Password: strings.Repeat("demo", 3)}
	owner := seedAccountSession(t, store, server.URL, login)
	var second AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", login, 200, &second)
	other := seedAccountSession(t, store, server.URL, Credentials{User: "other@example.com", Password: login.Password})
	check := func(token string, status int) {
		t.Helper()
		accountRequest(t, server.URL, "GET", "/api/account", token, nil, status, nil)
	}
	check(owner.Token, 200)
	check(second.Token, 200)
	replacement := strings.Repeat("new", 4)
	if err := store.resetPassword(owner.User, replacement); err != nil {
		t.Fatal(err)
	}
	check(owner.Token, 401)
	check(second.Token, 401)
	check(other.Token, 200)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", login, 401, nil)
	login.Password = replacement
	var renewed AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", login, 200, &renewed)
	check(renewed.Token, 200)
}
