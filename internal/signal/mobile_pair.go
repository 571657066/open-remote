// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
