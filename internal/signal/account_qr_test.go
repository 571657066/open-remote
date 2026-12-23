// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestQRLoginRequiresApprovalAndDesktopSecret(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	var desktop AccountSession
	phone := seedAccountSession(t, store, server.URL, Credentials{User: "qrtester@example.com", Password: strings.Repeat("demo", 3)})
	device := qrDevice{Name: "Test Mac", Platform: "macos"}
	var pending struct {
		qrCredentials
		Check string
	}
	accountRequest(t, server.URL, "GET", "/authorize", "", nil, 200, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/start", "", device, 201, &pending)
	var info qrInfo
	scan := qrCredentials{Code: pending.Code}
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/info", "", scan, 200, &info)
	if info.Device != device || info.Approved || pending.Check != info.Check {
		t.Fatal("unexpected confirmation details")
	}
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/claim", "", pending.qrCredentials, 202, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/approve", "", scan, 401, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/approve", phone.Token, scan, 204, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/approve", phone.Token, scan, 409, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/claim", "", scan, 410, nil)
	accountRequest(t, server.URL, "DELETE", "/api/account/session", phone.Token, nil, 204, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/claim", "", pending.qrCredentials, 200, &desktop)
	if desktop.User != phone.User || desktop.Token == phone.Token {
		t.Fatal("invalid desktop session")
	}
	accountRequest(t, server.URL, "GET", "/api/account/devices", desktop.Token, nil, 200, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/claim", "", pending.qrCredentials, 410, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/start", "", device, 201, &pending)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/cancel", "", pending.qrCredentials, 204, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/info", "", qrCredentials{Code: pending.Code}, 410, nil)
}
