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
	"context"
	"crypto/rand"
	"time"
)

// A ticket is scoped to one approved pair. Only its loop may replace the
// controller socket. The original consent, expiry and revocation checks stay
// in force, including during a brief loss of both networks.
type mobilePair struct {
	owner        identity
	target, mode string
	attach       chan attachment
	done         <-chan struct{}
}

type attachment struct {
	viewer     *peer
	generation uint64
}

func (b *broker) enableHandoff(req joinRequest, approved Message) (string, <-chan attachment, func()) {
	if !approved.ICERestart || !req.handoff || !req.account || req.viewerIdentity.Device == "" ||
		req.source != req.viewerIdentity.Device || req.onPaired == nil {
		return "", nil, func() {}
	}
	ticket := rand.Text()
	pair := &mobilePair{req.viewerIdentity, req.hostDeviceID, approved.Mode, make(chan attachment), req.done}
	b.mu.Lock()
	if b.mobile == nil {
		b.mobile = make(map[string]*mobilePair)
	}
	b.mobile[ticket] = pair
	b.mu.Unlock()
	return ticket, pair.attach, func() { b.mu.Lock(); delete(b.mobile, ticket); b.mu.Unlock() }
}

func (b *broker) resumeMobile(ctx context.Context, p *peer, id identity, m Message) {
	b.mu.Lock()
	pair := b.mobile[m.ResumeID]
	b.mu.Unlock()
	if pair == nil || pair.owner.key != id.key || pair.owner.User != id.User ||
		pair.owner.Device != id.Device || m.Source != id.Device || m.Target != pair.target || m.Mode != pair.mode {
		return
	}
	select {
	case pair.attach <- attachment{p, m.Generation}:
	case <-pair.done:
		return
	case <-ctx.Done():
		return
	case <-p.done:
		return
	case <-time.After(2 * time.Second):
		return
	}
	select {
	case <-pair.done:
		select {
		case <-p.done:
		case <-time.After(250 * time.Millisecond):
		}
	case <-p.done:
	case <-ctx.Done():
	}
}

func pingMobile(ctx context.Context, p *peer) {
	if ping(ctx, p) != nil {
		p.ws.CloseNow()
	}
}
