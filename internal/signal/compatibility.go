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
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"runtime/debug"
	"strconv"
	"strings"
	"time"

	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

const controlProtocol = 1
const updateNoticeSeconds = 5

type Compatibility struct {
	ServerVersion     string `json:"serverVersion"`
	MinimumController string `json:"minimumController,omitempty"`
	MinimumHost       string `json:"minimumHost,omitempty"`
	ForceHostUpdate   bool   `json:"forceHostUpdate"`
}

func (c Compatibility) Validate() error {
	for _, version := range []string{c.ServerVersion, c.MinimumController, c.MinimumHost} {
		if version != "" && !validAppVersion(version) {
			return fmt.Errorf("invalid OpenRemote version %q; use MAJOR.MINOR.PATCH", version)
		}
	}
	if c.ForceHostUpdate && c.MinimumHost == "" {
		return errors.New("force-host-update requires minimum-host-version")
	}
	return nil
}

type compatibilityResponse struct {
	Compatibility
	Protocol int `json:"protocol"`
}

func (b *broker) compatibilityInfo() compatibilityResponse {
	return compatibilityResponse{b.config.Compatibility, controlProtocol}
}

func (b *broker) compatibility(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, b.compatibilityInfo())
}

func serverBuildVersion() string {
	if info, ok := debug.ReadBuildInfo(); ok {
		if version := strings.TrimPrefix(info.Main.Version, "v"); validAppVersion(version) {
			return version
		}
		for _, setting := range info.Settings {
			if setting.Key == "vcs.revision" && len(setting.Value) >= 12 {
				return setting.Value[:12]
			}
		}
	}
	return ""
}

var (
	appVersionPattern     = regexp.MustCompile("^(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})$")
	appBuildPattern       = regexp.MustCompile("^[A-Za-z0-9._-]{1,32}$")
	errControllerVersion  = errors.New("主控端版本过低，请更新后重试")
	errHostVersion        = errors.New("被控端版本过低，请更新后重试")
	errControllerProtocol = errors.New("主控端协议与服务端不兼容，请检查主控端版本")
	errHostProtocol       = errors.New("被控端协议与服务端不兼容，请检查被控端版本")
	errHostUpdating       = errors.New("被控端正在更新")
)

func validAppVersion(version string) bool { return appVersionPattern.MatchString(version) }

func compatibilityErrorCode(err error) string {
	switch err {
	case errControllerVersion:
		return "controller_version_too_low"
	case errHostVersion:
		return "host_version_too_low"
	case errHostUpdating:
		return "host_updating"
	case errControllerProtocol:
		return "controller_protocol_mismatch"
	case errHostProtocol:
		return "host_protocol_mismatch"
	default:
		return ""
	}
}

// Unknown legacy versions are not evidence of incompatibility.
func versionBelow(version, minimum string) bool {
	if !validAppVersion(version) || !validAppVersion(minimum) {
		return false
	}
	parts := strings.Split(minimum, ".")
	for i, part := range strings.Split(version, ".") {
		a, _ := strconv.Atoi(part)
		b, _ := strconv.Atoi(parts[i])
		if a != b {
			return a < b
		}
	}
	return false
}

func normalizeDeviceVersion(device Device, authenticatedReporter bool) Device {
	if !authenticatedReporter || !validAppVersion(device.AppVersion) {
		device.AppVersion = ""
	}
	if !authenticatedReporter || !appBuildPattern.MatchString(device.AppBuild) {
		device.AppBuild = ""
	}
	if !authenticatedReporter || device.Protocol < 0 || device.Protocol > 65535 {
		device.Protocol = 0
	}
	device.CanUpdate = device.CanUpdate && device.AppVersion != "" &&
		(device.Platform == "macos" || device.Platform == "windows")
	device.AutoUpdate = device.CanUpdate && device.AutoUpdate
	device.UpdateFailed = device.CanUpdate && device.UpdateFailed
	return device
}

// Call under b.mu. Assistance callers may receive compatibility errors after
// their existing authentication, but cannot trigger another account's updates.
func (b *broker) checkControlCompatibilityLocked(viewer identity, target string, mayRequest bool) error {
	policy := b.config.Compatibility
	if source := b.devices[viewer.User+"/"+viewer.Device]; source != nil && source.owner.key == viewer.key {
		if source.device.Protocol > 0 && source.device.Protocol != controlProtocol {
			return errControllerProtocol
		}
		if versionBelow(source.device.AppVersion, policy.MinimumController) {
			return errControllerVersion
		}
	}
	job := b.currentUpdateLocked(target, time.Now())
	if job != nil && (job.Phase == "restarting" || job.Forced && job.active()) {
		return errHostUpdating
	}
	host := b.devices[target]
	if host == nil {
		return nil
	}
	if host.device.Protocol > 0 && host.device.Protocol != controlProtocol {
		return errHostProtocol
	}
	if versionBelow(host.device.AppVersion, policy.MinimumHost) {
		if mayRequest && policy.ForceHostUpdate && host.device.AutoUpdate && (job == nil || job.active()) &&
			viewer.Device != "" && viewer.Device != host.device.ID {
			if _, err := b.queueDeviceUpdateLocked(viewer, target, true); err == nil {
				return errHostUpdating
			}
		}
		return errHostVersion
	}
	return nil
}

type deviceUpdate struct {
	sigproto.DeviceUpdate
	expires      time.Time
	receiver     string
	previous     string
	waitForHost  bool
	previousHost *liveDevice
}

func (u *deviceUpdate) active() bool {
	return u.Phase == "requested" || u.Phase == "downloading" || u.Phase == "restarting"
}

func (b *broker) currentUpdateLocked(key string, now time.Time) *deviceUpdate {
	job := b.deviceUpdates[key]
	if job == nil {
		return nil
	}
	if now.After(job.expires) {
		if !job.active() {
			delete(b.deviceUpdates, key)
			return nil
		}
		job.Phase, job.Error, job.expires = "failed", "timeout", now.Add(10*time.Minute)
		b.devicesChangedLocked(key[:strings.LastIndexByte(key, '/')])
	}
	if job.Phase == "restarting" {
		host, presence := b.devices[key+hostKeySuffix], b.devices[key]
		if presence != nil && b.config.Accounts.alive(presence.owner) &&
			validAppVersion(presence.device.AppVersion) && !versionBelow(presence.device.AppVersion, job.Version) &&
			(!job.waitForHost || host != nil && host != job.previousHost && host.owner.key == presence.owner.key && host.device.Accepts) {
			job.Phase, job.expires = "complete", now.Add(10*time.Minute)
		}
	}
	return job
}

func (b *broker) queueDeviceUpdateLocked(owner identity, key string, forced bool) (*deviceUpdate, error) {
	active := b.devices[key]
	if active == nil || active.updates == nil || !b.config.Accounts.alive(active.owner) ||
		(forced && !active.device.AutoUpdate) {
		return nil, errors.New("被控端当前无法接收更新请求")
	}
	now := time.Now()
	if job := b.currentUpdateLocked(key, now); job != nil && job.active() {
		return job, nil
	}
	for id, job := range b.deviceUpdates {
		if now.After(job.expires.Add(10 * time.Minute)) {
			delete(b.deviceUpdates, id)
		}
	}
	if len(b.deviceUpdates) >= 1024 {
		return nil, errors.New("更新服务繁忙，请稍后重试")
	}
	requester, err := b.config.Accounts.boundDevice(owner.User, owner.Device)
	if err != nil || owner.Device == active.device.ID {
		return nil, errors.New("仅同账号已绑定的其他设备可以请求更新")
	}
	id, err := randomHex(16)
	if err != nil {
		return nil, err
	}
	host := b.devices[key+hostKeySuffix]
	job := &deviceUpdate{
		DeviceUpdate: sigproto.DeviceUpdate{
			ID:        id,
			Phase:     "requested",
			Forced:    forced,
			Requester: &DeviceLabel{Name: requester.Name, Platform: requester.Platform},
		},
		expires: now.Add(10 * time.Minute), receiver: active.owner.key, previous: active.device.AppVersion,
		waitForHost: host != nil && host.device.Accepts}
	if versionBelow(active.device.AppVersion, b.config.Compatibility.MinimumHost) {
		job.Minimum = b.config.Compatibility.MinimumHost
	}
	select {
	case active.updates <- *job:
		b.deviceUpdates[key] = job
		b.devicesChangedLocked(owner.User)
		return job, nil
	default:
		return nil, errors.New("被控端正在处理其他更新请求")
	}
}

func (b *broker) noteUpdateRollbackLocked(key, version string) {
	if job := b.deviceUpdates[key]; job != nil && job.Phase == "restarting" && versionBelow(version, job.Version) {
		job.Phase, job.Error, job.expires = "failed", "install_failed", time.Now().Add(10*time.Minute)
	}
}

func (b *broker) updateTarget(w http.ResponseWriter, r *http.Request) (identity, Device, bool) {
	if b.config.Accounts == nil {
		accountError(w, http.StatusNotFound, "服务器未启用账号功能")
		return identity{}, Device{}, false
	}
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, http.StatusUnauthorized, "请重新登录")
		return identity{}, Device{}, false
	}
	id := r.PathValue("id")
	if !deviceRule.MatchString(id) {
		accountError(w, http.StatusNotFound, "设备不存在")
		return identity{}, Device{}, false
	}
	device, err := b.config.Accounts.boundDevice(owner.User, id)
	if err != nil {
		accountError(w, http.StatusNotFound, "设备不存在")
		return identity{}, Device{}, false
	}
	return owner, device, true
}

func (b *broker) deviceUpdateStatus(w http.ResponseWriter, r *http.Request) {
	owner, device, ok := b.updateTarget(w, r)
	if !ok {
		return
	}
	key := owner.User + "/" + device.ID
	b.mu.Lock()
	job := b.currentUpdateLocked(key, time.Now())
	status := struct {
		Policy    compatibilityResponse `json:"policy"`
		Version   string                `json:"version,omitempty"`
		Build     string                `json:"build,omitempty"`
		Protocol  int                   `json:"protocol,omitempty"`
		Online    bool                  `json:"online"`
		CanUpdate bool                  `json:"canUpdate"`
		Automatic bool                  `json:"automatic"`
		Job       *deviceUpdate         `json:"job,omitempty"`
	}{Policy: b.compatibilityInfo(), Version: device.AppVersion, Build: device.AppBuild, Protocol: device.Protocol}
	if job != nil {
		copy := *job
		status.Job = &copy
	}
	if live := b.devices[key]; live != nil && b.config.Accounts.alive(live.owner) {
		status.Version, status.Build, status.Protocol = live.device.AppVersion, live.device.AppBuild, live.device.Protocol
		status.Online, status.CanUpdate, status.Automatic = true, live.device.CanUpdate, live.device.AutoUpdate
	}
	b.mu.Unlock()
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, status)
}

func (b *broker) requestDeviceUpdate(w http.ResponseWriter, r *http.Request) {
	owner, device, ok := b.updateTarget(w, r)
	if !ok {
		return
	}
	if owner.Device == "" || owner.Device == device.ID {
		accountError(w, http.StatusForbidden, "仅同账号已绑定的其他设备可以请求更新")
		return
	}
	key := owner.User + "/" + device.ID
	b.mu.Lock()
	presence := b.devices[key]
	forced := presence != nil && b.config.Compatibility.ForceHostUpdate && presence.device.AutoUpdate &&
		versionBelow(presence.device.AppVersion, b.config.Compatibility.MinimumHost)
	job, err := b.queueDeviceUpdateLocked(owner, key, forced)
	var response deviceUpdate
	if job != nil {
		response = *job
	}
	b.mu.Unlock()
	if err != nil {
		accountError(w, http.StatusConflict, err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, response)
}

func (b *broker) reportDeviceUpdate(w http.ResponseWriter, r *http.Request) {
	if b.config.Accounts == nil {
		accountError(w, http.StatusNotFound, "服务器未启用账号功能")
		return
	}
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok || owner.Device == "" {
		accountError(w, http.StatusUnauthorized, "请重新登录")
		return
	}
	var report deviceUpdate
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&report) != nil {
		accountError(w, http.StatusBadRequest, "更新状态无效")
		return
	}
	key := owner.User + "/" + owner.Device
	now := time.Now()
	b.mu.Lock()
	job := b.currentUpdateLocked(key, now)
	if job == nil || job.ID != report.ID || job.receiver != owner.key || !job.active() {
		b.mu.Unlock()
		accountError(w, http.StatusGone, "更新请求已结束")
		return
	}
	valid := false
	switch report.Phase {
	case "downloading":
		valid = (job.Phase == "requested" || job.Phase == "downloading") &&
			(report.Progress == nil || (*report.Progress >= 0 && *report.Progress <= 100))
		if valid {
			job.Progress = report.Progress
		}
	case "restarting":
		valid = job.Phase == "downloading" && validAppVersion(report.Version) &&
			versionBelow(job.previous, report.Version) && !versionBelow(report.Version, job.Minimum)
		if valid {
			job.Version, job.RestartAt = report.Version, now.Add(updateNoticeSeconds*time.Second).Unix()
			job.expires = now.Add(2 * time.Minute)
			job.previousHost = b.devices[key+hostKeySuffix]
			job.waitForHost = job.waitForHost || job.previousHost != nil && job.previousHost.device.Accepts
		}
	case "failed":
		switch report.Error {
		case "denied", "unavailable", "download_failed", "install_failed", "canceled":
			valid = true
			job.Error, job.expires = report.Error, now.Add(10*time.Minute)
		}
	}
	if !valid {
		b.mu.Unlock()
		accountError(w, http.StatusConflict, "更新状态无效")
		return
	}
	job.Phase = report.Phase
	reply := *job
	b.devicesChangedLocked(owner.User)
	b.mu.Unlock()
	writeJSON(w, http.StatusOK, reply)
}
