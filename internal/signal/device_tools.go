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
	"net/http"
	"slices"
	"time"

	"github.com/pepedd864/open-remote/internal/devicetools"
)

const toolApprovalTime = 40 * time.Second
const toolTunnelTime = 30 * time.Minute

type toolJob struct {
	sender, receiver identity
	event            toolEvent
	started, ended   bool
	done             chan string
}

func validWakeInterfaces(values []devicetools.WakeInterface) []devicetools.WakeInterface {
	var valid []devicetools.WakeInterface
	for _, item := range values {
		if item.Valid() && !slices.Contains(valid, item) {
			valid = append(valid, item)
			if len(valid) == 12 {
				break
			}
		}
	}
	return valid
}

// Return the requester's own desktop as the relay where possible.
// Only a signed-in desktop that reported a matching private subnet is eligible.
func (b *broker) wakeRelayLocked(user, preferred string, target []devicetools.WakeInterface) (*liveDevice, *devicetools.WakeInterface) {
	var found *liveDevice
	var address *devicetools.WakeInterface
	for _, relay := range b.devices {
		if !relay.controllerOnly || !relay.device.Tools || relay.owner.User != user ||
			len(relay.device.WakeInterfaces) == 0 || !b.config.Accounts.alive(relay.owner) {
			continue
		}
		for _, mine := range relay.device.WakeInterfaces {
			for _, theirs := range target {
				if devicetools.OnSameNetwork(theirs, mine) {
					if relay.device.ID == preferred {
						return relay, &theirs
					}
					if found == nil || relay.device.ID < found.device.ID {
						found, address = relay, &theirs
					}
				}
			}
		}
	}
	return found, address
}

func (b *broker) toolHostLocked(owner identity) *liveDevice {
	key := owner.User + "/" + owner.Device
	entry, host := b.devices[key], b.devices[key+hostKeySuffix]
	if entry == nil || !entry.device.Tools || entry.owner.key != owner.key ||
		host == nil || host.owner.key != owner.key || !host.device.Accepts ||
		!b.config.Accounts.alive(owner) {
		return nil
	}
	return entry
}

func (b *broker) requestDeviceTool(w http.ResponseWriter, r *http.Request) {
	store := b.config.Accounts
	owner, ok := store.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	target := r.PathValue("id")
	if owner.Device == "" || target == owner.Device || !deviceRule.MatchString(target) {
		accountError(w, 400, "设备 ID 无效")
		return
	}
	if !b.admit("device_tool", owner.User) {
		accountError(w, 429, "操作过于频繁，请稍后再试")
		return
	}
	var input struct {
		Operation string `json:"operation"`
		Port      int    `json:"port,omitempty"`
	}
	if !decodeAccountJSON(w, r, &input) {
		return
	}
	switch input.Operation {
	case "map":
		if input.Port < 1 || input.Port > 65535 {
			accountError(w, 400, "请输入有效的目标端口")
			return
		}
	case "wake", "restart", "shutdown":
		if input.Port != 0 {
			accountError(w, 400, "请求格式无效")
			return
		}
	default:
		accountError(w, 400, "不支持的设备操作")
		return
	}
	from, err := store.boundDevice(owner.User, owner.Device)
	if err != nil {
		accountError(w, 403, "当前设备未绑定")
		return
	}
	known, err := store.boundDevice(owner.User, target)
	if err != nil {
		accountError(w, 404, "设备不存在")
		return
	}
	id, err := randomHex(16)
	if err != nil {
		accountError(w, 503, "无法创建设备请求")
		return
	}
	expires := time.Now().Add(toolApprovalTime)
	event := toolEvent{ID: id, Operation: input.Operation, Port: input.Port,
		From: &DeviceLabel{Name: from.Name, Platform: from.Platform}, Expires: expires.Unix()}
	key := owner.User + "/" + target
	b.mu.Lock()
	var receiver *liveDevice
	if input.Operation == "wake" {
		for _, slot := range []string{key, key + hostKeySuffix, key + filesKeySuffix} {
			if entry := b.devices[slot]; entry != nil && store.alive(entry.owner) {
				b.mu.Unlock()
				accountError(w, 409, "目标设备已经在线")
				return
			}
		}
		receiver, event.Wake = b.wakeRelayLocked(owner.User, owner.Device, known.WakeInterfaces)
	} else if entry := b.devices[key]; entry != nil {
		receiver = b.toolHostLocked(entry.owner)
	}
	if receiver == nil {
		b.mu.Unlock()
		accountError(w, 409, "当前设备没有可用的连接来完成此操作")
		return
	}
	if !store.alive(owner) || len(b.toolJobs) >= 64 {
		b.mu.Unlock()
		accountError(w, 503, "设备服务繁忙，请重试")
		return
	}
	job := &toolJob{sender: owner, receiver: receiver.owner, event: event, done: make(chan string, 1)}
	select {
	case receiver.tools <- event:
		b.toolJobs[id] = job
	default:
		b.mu.Unlock()
		accountError(w, 503, "接收设备繁忙，请重试")
		return
	}
	b.mu.Unlock()
	defer func() {
		b.mu.Lock()
		delete(b.toolJobs, id)
		b.mu.Unlock()
	}()
	ctx, cancel := context.WithDeadline(r.Context(), expires)
	defer cancel()
	select {
	case result := <-job.done:
		switch result {
		case "done":
			if input.Operation == "map" {
				b.createToolTunnel(w, job)
			} else {
				w.WriteHeader(204)
			}
		case "deny":
			accountError(w, 403, "接收设备拒绝了请求")
		case "failed":
			accountError(w, 409, "接收设备未能执行操作，请查看该设备的提示")
		}
	case <-ctx.Done():
		accountError(w, 504, "等待设备响应超时")
	}
}

func (b *broker) answerDeviceTool(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	var input struct {
		Stage string `json:"stage"`
	}
	if !decodeAccountJSON(w, r, &input) {
		return
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	job := b.toolJobs[r.PathValue("id")]
	if job == nil || job.receiver.key != owner.key || job.ended ||
		time.Now().Unix() >= job.event.Expires || !b.config.Accounts.alive(job.sender) {
		accountError(w, 410, "设备操作请求已失效")
		return
	}
	if job.event.Operation != "wake" && b.toolHostLocked(owner) == nil {
		accountError(w, 409, "接收设备已停止接受控制")
		return
	}
	switch input.Stage {
	case "allow":
		if job.started {
			accountError(w, 409, "请求已确认")
			return
		}
		job.started = true
	case "deny", "done", "failed":
		if (input.Stage == "deny") == job.started {
			accountError(w, 409, "设备操作状态无效")
			return
		}
		job.ended = true
		job.done <- input.Stage
	default:
		accountError(w, 400, "不支持的设备操作")
		return
	}
	w.WriteHeader(204)
}
