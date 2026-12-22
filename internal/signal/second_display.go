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
	"encoding/hex"
	"errors"
	"net/http"
	"time"
)

const displayKeySuffix = "#display"

func mobileDisplayPlatform(platform string) bool {
	return platform == "android" || platform == "ios"
}

func (b *broker) accountDisplayHost(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok || owner.Device == "" {
		accountError(w, 401, "请在本机登录后使用无线副屏")
		return
	}
	p, closeConn := b.upgrade(w, r)
	if p == nil {
		return
	}
	defer closeConn()
	ctx, stop := context.WithCancel(r.Context())
	defer stop()
	wait, cancel := context.WithTimeout(ctx, 8*time.Second)
	registration, err := expect(wait, p, nil, "register")
	cancel()
	_, profileOK := VideoProfile(registration.Profile)
	if err != nil || registration.Device == nil || registration.Device.ID != owner.Device ||
		!deviceRule.MatchString(registration.Target) || registration.Target == owner.Device || !profileOK {
		p.send(ctx, Message{Kind: "error", Error: "无线副屏登记信息无效"})
		return
	}

	key := owner.User + "/" + owner.Device
	targetKey := owner.User + "/" + registration.Target
	expires := time.Now().Add(consentTTL)
	var nonce [16]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		return
	}
	entry := &liveDevice{owner: owner, requests: make(chan joinRequest, 1), stopPresence: stop}
	b.mu.Lock()
	desktop, mobile := b.devices[key], b.devices[targetKey]
	switch {
	case desktop == nil || desktop.owner.key != owner.key || !b.config.Accounts.alive(owner) ||
		(desktop.device.Platform != "macos" && desktop.device.Platform != "windows"):
		err = errors.New("请在电脑上的 OpenRemote 登录后重试")
	case mobile == nil || mobile.owner.Device != registration.Target || !mobile.displayReady ||
		!b.config.Accounts.alive(mobile.owner):
		err = errors.New("请在手机或平板上打开 OpenRemote 后重试")
	case desktop.lanBusy || mobile.displayHost != nil || b.devices[key+displayKeySuffix] != nil ||
		b.devices[key+hostKeySuffix] != nil && b.devices[key+hostKeySuffix].busy:
		err = errors.New("设备已有会话，请结束后重试")
	default:
		entry.displayTarget = mobile
		entry.invite = DisplayInvitation{ID: hex.EncodeToString(nonce[:]), Host: owner.Device, Name: desktop.device.Name,
			Profile: registration.Profile, Expires: expires.Unix()}
		mobile.displayHost = entry
		b.devices[key+displayKeySuffix] = entry
		b.devicesChangedLocked(owner.User)
	}
	b.mu.Unlock()
	if err != nil {
		p.send(ctx, Message{Kind: "error", Error: err.Error()})
		return
	}
	defer func() {
		b.mu.Lock()
		delete(b.devices, key+displayKeySuffix)
		mobile.displayHost = nil
		b.devicesChangedLocked(owner.User)
		b.mu.Unlock()
		select {
		case abandoned := <-entry.requests:
			close(abandoned.done)
		default:
		}
	}()
	if p.send(ctx, Message{Kind: "ready", Account: true, Expires: expires.Unix()}) != nil {
		return
	}
	select {
	case mobile.displayInvites <- entry.invite:
	case <-ctx.Done():
		return
	default:
		p.send(ctx, Message{Kind: "error", Error: "手机或平板繁忙，请重试"})
		return
	}
	timer := time.NewTimer(time.Until(expires))
	defer timer.Stop()
	select {
	case request := <-entry.requests:
		defer close(request.done)
		request.valid = func() bool { return b.config.Accounts.alive(owner) && b.config.Accounts.alive(mobile.owner) }
		b.pair(ctx, p, request)
	case <-timer.C:
		p.send(ctx, Message{Kind: "error", Error: "无线副屏连接超时"})
	case <-p.done:
	case <-ctx.Done():
	}
}

func (b *broker) selectDisplay(id identity, msg Message, request joinRequest) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	key := id.User + "/"
	host := b.devices[key+msg.Target+displayKeySuffix]
	if !deviceRule.MatchString(msg.Target) || id.Device == "" || msg.Source != id.Device ||
		host == nil || host.busy || host.invite.ID != msg.DisplayID || msg.Profile != host.invite.Profile ||
		time.Now().Unix() >= host.invite.Expires || !b.config.Accounts.alive(host.owner) {
		return errors.New("无线副屏邀请已失效")
	}
	mobile := b.devices[key+id.Device]
	if mobile == nil || mobile != host.displayTarget || mobile.owner.key != id.key || !mobile.displayReady {
		return errors.New("无线副屏邀请不适用于这台设备")
	}
	host.busy = true
	request.account, request.viewerIdentity = true, id
	request.requester = &DeviceLabel{Name: mobile.device.Name, Platform: mobile.device.Platform}
	host.requests <- request
	return nil
}
