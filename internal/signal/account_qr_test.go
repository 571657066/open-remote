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
