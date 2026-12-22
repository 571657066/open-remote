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
	"errors"
	"image/jpeg"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

const maxWallpaper = 96 << 10

func (s *AccountStore) wallpaperPolicyPath() string {
	return filepath.Join(s.directory, "wallpaper-upload.json")
}

func (s *AccountStore) wallpaperUploadAllowed() bool {
	s.wallpaperMu.RLock()
	defer s.wallpaperMu.RUnlock()
	return s.wallpaperUploads
}

func (s *AccountStore) setWallpaperUploads(enabled bool) error {
	s.wallpaperMu.Lock()
	defer s.wallpaperMu.Unlock()
	if err := atomicJSON(s.wallpaperPolicyPath(), enabled); err != nil {
		return err
	}
	s.wallpaperUploads = enabled
	return nil
}

// Old clients retry a failed PUT every 30 seconds. Acknowledge the no-op
// without reading the image or advertising a new wallpaper version.
func skipWallpaperUpload(w http.ResponseWriter) {
	w.Header().Set("X-OpenRemote-Wallpaper-Upload", "disabled")
	w.WriteHeader(http.StatusNoContent)
}

func (s *AccountStore) wallpaperPath(user, id string) string {
	return filepath.Join(s.directory, "wallpapers", userStorageKey(user), id+".jpg")
}

func (s *AccountStore) wallpaperVersion(user, id string) string {
	if !deviceRule.MatchString(id) {
		return ""
	}
	info, err := os.Stat(s.wallpaperPath(user, id))
	if err != nil || !info.Mode().IsRegular() {
		return ""
	}
	return modifiedVersion(info.ModTime())
}

func modifiedVersion(t time.Time) string { return strconv.FormatInt(t.UnixNano(), 36) }

func (b *broker) getWallpaper(w http.ResponseWriter, r *http.Request) {
	id, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	device := r.PathValue("id")
	if !deviceRule.MatchString(device) {
		http.NotFound(w, r)
		return
	}
	file, err := os.Open(b.config.Accounts.wallpaperPath(id.User, device))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() > maxWallpaper {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("ETag", strconv.Quote(modifiedVersion(info.ModTime())))
	http.ServeContent(w, r, "wallpaper.jpg", info.ModTime(), file)
}

func (b *broker) putWallpaper(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	if !b.config.Accounts.wallpaperUploadAllowed() {
		skipWallpaperUpload(w)
		return
	}
	if !b.admit("wallpaper", owner.User) {
		accountError(w, 429, "壁纸更新过于频繁")
		return
	}
	control := http.NewResponseController(w)
	_ = control.SetReadDeadline(time.Now().Add(6 * time.Second))
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxWallpaper))
	_ = control.SetReadDeadline(time.Time{})
	if err != nil {
		accountError(w, 400, "壁纸缩略图读入失败")
		return
	}
	spec, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || spec.Width > 1280 || spec.Height > 1280 {
		accountError(w, 400, "壁纸缩略图格式无效")
		return
	}
	b.updateWallpaper(w, owner, r.PathValue("id"), data)
}

func (b *broker) deleteWallpaper(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	b.updateWallpaper(w, owner, r.PathValue("id"), nil)
}

func (b *broker) updateWallpaper(w http.ResponseWriter, owner identity, device string, image []byte) {
	if !deviceRule.MatchString(device) {
		accountError(w, 404, "设备不存在")
		return
	}
	b.mu.Lock()
	live := b.devices[owner.User+"/"+device]
	if live == nil {
		live = b.devices[owner.User+"/"+device+hostKeySuffix]
	}
	if live == nil || live.owner.key != owner.key || !b.config.Accounts.alive(owner) {
		b.mu.Unlock()
		accountError(w, 403, "壁纸只能由设备当前登录的客户端更新")
		return
	}
	path := b.config.Accounts.wallpaperPath(owner.User, device)
	var err error
	if image == nil {
		err = os.Remove(path)
		if errors.Is(err, os.ErrNotExist) {
			err = nil
		}
	} else {
		var allowed bool
		allowed, err = b.config.Accounts.saveWallpaper(path, image)
		if !allowed {
			b.mu.Unlock()
			skipWallpaperUpload(w)
			return
		}
	}
	if err == nil {
		b.devicesChangedLocked(owner.User)
	}
	b.mu.Unlock()
	if err != nil {
		accountError(w, 503, "无法保存壁纸")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// The switch can change while a PUT body is arriving. Serialize the final
// permission check and file replacement with the administrator's update.
func (s *AccountStore) saveWallpaper(path string, image []byte) (bool, error) {
	s.wallpaperMu.RLock()
	defer s.wallpaperMu.RUnlock()
	if !s.wallpaperUploads {
		return false, nil
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return true, err
	}
	return true, atomicWrite(path, func(w io.Writer) error {
		_, err := w.Write(image)
		return err
	})
}
